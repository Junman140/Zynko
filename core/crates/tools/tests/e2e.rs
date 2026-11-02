//! Integration tests: the fake camera + protocol test client exercise the
//! full discover -> pair -> control -> disconnect/reconnect -> unsupported-
//! control flow without any phones, per roadmap slice C07's acceptance.

use std::sync::Arc;
use std::time::Duration;

use serde_json::json;
use tokio::time::timeout;
use zynko_client::{ControlClient, LinkEvent};
use zynko_pairing::{CameraPairing, HubPairing, Pin, TokenLedger};
use zynko_proto::LinkConfig;
use zynko_tools::{
    FakeCamera, FakeCameraConfig, FakeCameraHandle, ScenarioEvent, ScenarioScript, TestPattern,
};

async fn start_camera(id: &str, token: &str) -> FakeCameraHandle {
    let config = FakeCameraConfig::basic(id, &format!("Camera {id}"), 0, token)
        .with_pattern(TestPattern::SweepBars);
    let camera = Arc::new(FakeCamera::build(config));
    camera
        .start()
        .await
        .expect("fake camera should bind a port and advertise")
}

async fn connect(handle: &FakeCameraHandle, token: &str) -> ControlClient {
    let mut client = ControlClient::connect(
        handle.url(),
        token,
        None,
        LinkConfig {
            // Keep request timeouts short so a failing assertion fails fast.
            request_timeout: Duration::from_secs(3),
            ..LinkConfig::default()
        },
    )
    .await
    .expect("hub should connect and authenticate");
    // Wait for the initial state.get resync the client sends on connect. The
    // client's own receiver also sees the earlier Connected event.
    loop {
        let event = next_event(&mut client).await;
        if matches!(event, LinkEvent::Resync { .. }) {
            break;
        }
    }
    client
}

/// Drain the client's own event receiver. Unlike `subscribe()`, this receiver
/// is created at connect time, so it sees the Connected + initial Resync.
async fn next_event(client: &mut ControlClient) -> LinkEvent {
    timeout(Duration::from_secs(3), client.events().recv())
        .await
        .expect("timed out waiting for a link event")
        .expect("link event channel should not be closed")
}

/// Drain the client's event receiver until an event matching `f` arrives. The
/// receiver is shared across a whole test, so earlier events (e.g. the
/// state.changed from a prior camera.set) must be skipped, not assumed away.
async fn next_event_matching(
    client: &mut ControlClient,
    f: impl Fn(&LinkEvent) -> bool,
) -> LinkEvent {
    let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
    loop {
        let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
        let event = timeout(remaining, client.events().recv())
            .await
            .expect("timed out waiting for a matching link event")
            .expect("link event channel should not be closed");
        if f(&event) {
            return event;
        }
    }
}

#[tokio::test]
async fn hub_connects_gets_state_and_controls_the_camera() {
    let token = "tok-control-0001";
    let handle = start_camera("cam-ctl", token).await;
    let client = connect(&handle, token).await;

    // state.get over the wire.
    let state = client
        .request("state.get", json!({}))
        .await
        .expect("state.get should succeed");
    assert_eq!(state["lens"], json!("back-wide"));
    assert_eq!(state["iso"], json!(50.0));

    // camera.set moves state; the backend rounds ISO to a hardware step.
    let changed = client
        .request("camera.set", json!({ "iso": 350.0, "wb_kelvin": 4800.0 }))
        .await
        .expect("camera.set should succeed");
    assert_eq!(changed["iso"], json!(400.0));
    assert_eq!(changed["wb_kelvin"], json!(4800.0));

    // state.get reflects the change.
    let state = client.request("state.get", json!({})).await.unwrap();
    assert_eq!(state["iso"], json!(400.0));
    assert_eq!(state["wb_mode"], json!("manual"));

    // caps.get returns the configured capability document.
    let caps = client.request("caps.get", json!({})).await.unwrap();
    assert_eq!(caps["iso"], json!([50.0, 3200.0]));

    let clock = client
        .request("time.sync", json!({"client_send_ms": 1_234_567}))
        .await
        .expect("time.sync should return the camera timestamps");
    assert_eq!(clock["client_send_ms"], json!(1_234_567));
    assert!(
        clock["server_send_ms"].as_u64().unwrap() >= clock["server_receive_ms"].as_u64().unwrap()
    );
}

#[tokio::test]
async fn two_fake_cameras_serve_independent_state() {
    let handle_a = start_camera("cam-a", "tok-a").await;
    let handle_b = start_camera("cam-b", "tok-b").await;

    let client_a = connect(&handle_a, "tok-a").await;
    let client_b = connect(&handle_b, "tok-b").await;

    // Drive camera A only; camera B must stay untouched.
    client_a
        .request("camera.set", json!({ "iso": 800.0 }))
        .await
        .unwrap();

    let state_a = client_a.request("state.get", json!({})).await.unwrap();
    let state_b = client_b.request("state.get", json!({})).await.unwrap();
    assert_eq!(state_a["iso"], json!(800.0));
    assert_eq!(state_b["iso"], json!(50.0), "cameras must not share state");
}

#[tokio::test]
async fn out_of_range_control_is_rejected_with_field_and_bounds() {
    let token = "tok-range-0001";
    let handle = start_camera("cam-range", token).await;
    let client = connect(&handle, token).await;

    let error = client
        .request("camera.set", json!({ "iso": 99999.0 }))
        .await
        .expect_err("ISO outside the capability range must be rejected");
    let rejected = match error {
        zynko_client::ClientError::Rejected(error) => error,
        other => panic!("expected a rejected reply, got {other}"),
    };
    assert_eq!(rejected.code, zynko_proto::ErrorCode::OutOfRange);
    assert_eq!(rejected.field.as_deref(), Some("iso"));
    assert_eq!(rejected.min, Some(50.0));
    assert_eq!(rejected.max, Some(3200.0));
}

#[tokio::test]
async fn unsupported_command_reports_unsupported() {
    let token = "tok-unsup-0001";
    let handle = start_camera("cam-unsup", token).await;
    let client = connect(&handle, token).await;

    let error = client
        .request("camera.set", json!({ "lens": "front" }))
        .await
        .expect_err("unknown lens must be unsupported");
    let rejected = match error {
        zynko_client::ClientError::Rejected(error) => error,
        other => panic!("expected a rejected reply, got {other}"),
    };
    assert_eq!(rejected.code, zynko_proto::ErrorCode::Unsupported);
    assert_eq!(rejected.field.as_deref(), Some("lens"));

    // A wholly unknown command name is also Unsupported.
    let error = client
        .request("camera.nonexistent", json!({}))
        .await
        .expect_err("unknown command must be unsupported");
    let rejected = match error {
        zynko_client::ClientError::Rejected(error) => error,
        other => panic!("expected a rejected reply, got {other}"),
    };
    assert_eq!(rejected.code, zynko_proto::ErrorCode::Unsupported);
}

#[tokio::test]
async fn restart_preserves_state_and_client_reconnects() {
    let token = "tok-recon-0001";
    let config = FakeCameraConfig::basic("cam-recon", "Recon", 0, token);
    let camera = Arc::new(FakeCamera::build(config));
    let handle = camera.clone().start().await.unwrap();
    let port = handle.port;
    let mut client = connect(&handle, token).await;

    // Persist some state first.
    client
        .request("camera.set", json!({ "iso": 400.0 }))
        .await
        .unwrap();
    assert_eq!(
        client.request("state.get", json!({})).await.unwrap()["iso"],
        json!(400.0)
    );

    // Simulate a network drop by stopping the listener; the camera app (and
    // its model) keeps running, exactly like a real phone whose socket drops.
    handle.stop();
    let event =
        next_event_matching(&mut client, |e| matches!(e, LinkEvent::Disconnected { .. })).await;
    assert!(
        matches!(event, LinkEvent::Disconnected { .. }),
        "expected a disconnect event, got {event:?}"
    );

    // Bring the listener back on the same port with the same shared model, so
    // the client's automatic reconnect finds its state intact.
    let _handle2 = camera.start_on(port).await.unwrap();
    let event = next_event_matching(&mut client, |e| matches!(e, LinkEvent::Connected)).await;
    assert!(
        matches!(event, LinkEvent::Connected),
        "expected the client to reconnect, got {event:?}"
    );
    let event = next_event_matching(&mut client, |e| matches!(e, LinkEvent::Resync { .. })).await;
    assert!(
        matches!(event, LinkEvent::Resync { .. }),
        "expected a state resync after reconnect, got {event:?}"
    );

    let state = client.request("state.get", json!({})).await.unwrap();
    assert_eq!(
        state["iso"],
        json!(400.0),
        "state must survive a listener restart"
    );
}

#[tokio::test]
async fn pairing_flow_issues_a_working_token() {
    let pin = Pin::parse("004213").unwrap();
    let config = FakeCameraConfig::basic("cam-pair", "Pair", 0, "seed").with_pin(pin.clone());
    let camera = Arc::new(FakeCamera::build(config));
    let handle = camera.clone().start().await.unwrap();

    // Drive the pairing handshake in-process (the wire transport for the
    // handshake itself is exercised in zynko-pairing's unit tests; here we
    // prove the fake camera's token ledger is wired to a live session).
    let mut cam_pairing = CameraPairing::new(pin.clone(), "cam-pair");
    let (mut hub, hello) = HubPairing::new("hub-test");
    let now = std::time::Instant::now();
    let welcome = cam_pairing.on_hello(hello, now).unwrap();
    let (share, hub_confirm) = hub.on_welcome(welcome, &pin).unwrap();
    cam_pairing.on_share(share).unwrap();

    // The camera issues a fresh token and records it in the shared ledger.
    let token = camera.issue_token();
    let secrets = zynko_pairing::PairingSecrets {
        token: token.clone(),
        fingerprint: "f".repeat(64),
    };
    let (cam_confirm, finish) = cam_pairing.on_confirm(&hub_confirm, &secrets, now).unwrap();
    let received = hub.on_confirm_and_finish(&cam_confirm, &finish).unwrap();
    assert_eq!(received.token, token);

    // The newly issued token authenticates over the live WebSocket.
    let client = connect(&handle, &token).await;
    let state = client.request("state.get", json!({})).await.unwrap();
    assert_eq!(state["lens"], json!("back-wide"));
}

#[tokio::test]
async fn revoke_invalidates_a_previously_working_token() {
    let token = "tok-revoke-0001";
    let handle = start_camera("cam-revoke", token).await;
    let client = connect(&handle, token).await;

    // camera.unpair revokes every issued token on the camera.
    client.request("camera.unpair", json!({})).await.unwrap();

    // A brand-new connection with the old token must now fail to authenticate.
    let result = ControlClient::connect(
        handle.url(),
        token,
        None,
        LinkConfig {
            request_timeout: Duration::from_secs(2),
            ..LinkConfig::default()
        },
    )
    .await;
    assert!(
        matches!(result, Err(zynko_client::ClientError::Auth(_))),
        "revoked token must be rejected"
    );
}

#[tokio::test]
async fn scripted_unsupported_field_rejects_once_then_recovers() {
    let token = "tok-script-0001";
    let config = FakeCameraConfig::basic("cam-script", "Script", 0, token).with_scenario(
        ScenarioScript::new(vec![ScenarioEvent::RejectNext {
            field: "iso".to_string(),
        }]),
    );
    let camera = Arc::new(FakeCamera::build(config));
    let handle = camera.clone().start().await.unwrap();
    let client = connect(&handle, token).await;

    // The first camera.set drains the RejectNext event and fails.
    let error = client
        .request("camera.set", json!({ "iso": 400.0 }))
        .await
        .expect_err("scripted rejection should fail the first command");
    let rejected = match error {
        zynko_client::ClientError::Rejected(error) => error,
        other => panic!("expected a rejected reply, got {other}"),
    };
    assert_eq!(rejected.code, zynko_proto::ErrorCode::Unsupported);
    assert_eq!(rejected.field.as_deref(), Some("iso"));

    // The second camera.set succeeds because the script was one-shot.
    let changed = client
        .request("camera.set", json!({ "iso": 400.0 }))
        .await
        .expect("second attempt should succeed");
    assert_eq!(changed["iso"], json!(400.0));
}

#[tokio::test]
async fn binary_frame_round_trips_a_test_pattern() {
    let token = "tok-pattern-0001";
    let handle = start_camera("cam-pattern", token).await;
    let mut client = connect(&handle, token).await;

    client.send_binary(b"pattern-please".to_vec()).unwrap();
    // The server answers binary frames with a JSON reply whose name is "bin".
    let event = next_event_matching(
        &mut client,
        |e| matches!(e, LinkEvent::Server(message) if message.name == "bin"),
    )
    .await;
    // The reply is a Res (not a Thumbnail event), carrying the frame payload.
    match event {
        LinkEvent::Server(message) => {
            assert_eq!(message.kind, zynko_proto::MessageType::Res);
            let payload = message.payload.expect("binary reply has a payload");
            assert!(payload.get("index").is_some());
            assert!(payload.get("rgb").is_some());
        }
        other => panic!("expected a server reply, got {other:?}"),
    }
}

#[tokio::test]
async fn health_and_output_commands_drive_the_simulated_states() {
    let token = "tok-health-0001";
    let handle = start_camera("cam-health", token).await;
    let client = connect(&handle, token).await;

    // Drive health.
    client
        .request(
            "health.set",
            json!({ "battery_percent": 42.0, "thermal": "serious", "recording": true }),
        )
        .await
        .unwrap();
    let health = client.request("health.get", json!({})).await.unwrap();
    assert_eq!(health["battery"]["percent"], json!(42.0));
    assert_eq!(health["thermal"], json!("serious"));
    assert_eq!(health["recording"], json!(true));

    // Drive output through Starting -> On.
    client
        .request("output.set", json!({ "ndi": "starting" }))
        .await
        .unwrap();
    let output = client.request("output.get", json!({})).await.unwrap();
    assert_eq!(output["ndi"], json!("starting"));
    client
        .request("output.set", json!({ "ndi": "on" }))
        .await
        .unwrap();
    let output = client.request("output.get", json!({})).await.unwrap();
    assert_eq!(output["ndi"], json!("on"));
}

#[tokio::test]
async fn token_ledger_seeds_from_config_and_issues_new_tokens() {
    let mut ledger = TokenLedger::new();
    ledger.seed("pre-shared");
    assert!(ledger.is_valid("pre-shared"));
    let fresh = ledger.issue();
    assert!(ledger.is_valid(&fresh));
    assert!(ledger.revoke("pre-shared"));
    assert!(!ledger.is_valid("pre-shared"));
    assert!(ledger.is_valid(&fresh));
}
