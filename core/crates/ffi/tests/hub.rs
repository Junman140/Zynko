//! Integration tests for the hub-facing FFI surface added in H01: discovery
//! fallbacks, network pairing, and a control client driven against a live fake
//! camera.

use std::sync::Arc;
use std::time::Duration;

use tokio::time::timeout;
use zynko_client::{ControlClient, LinkEvent};
use zynko_ffi::api::client::connect_camera;
use zynko_ffi::api::discovery::{endpoint_qr_uri, manual_endpoint, parse_qr_endpoint};
use zynko_ffi::api::hub::{hub_protocol_version, parse_hub_txt};
use zynko_pairing::Pin;
use zynko_proto::LinkConfig;
use zynko_tools::{FakeCamera, FakeCameraConfig, FakeCameraHandle, TestPattern};

async fn start_camera(id: &str, token: &str) -> FakeCameraHandle {
    let config = FakeCameraConfig::basic(id, &format!("Camera {id}"), 0, token)
        .with_pattern(TestPattern::SweepBars);
    let camera = Arc::new(FakeCamera::build(config));
    camera
        .start()
        .await
        .expect("fake camera should bind a port and advertise")
}

#[tokio::test]
async fn control_client_connects_and_requests_against_fake_camera() {
    let handle = start_camera("h01-cam-a", "h01-token-a").await;
    let mut client = ControlClient::connect(
        handle.url(),
        "h01-token-a",
        None,
        LinkConfig {
            request_timeout: Duration::from_secs(3),
            ..LinkConfig::default()
        },
    )
    .await
    .expect("hub should connect and authenticate");

    // Drain the initial Connected + Resync the client emits on connect.
    loop {
        let event = timeout(Duration::from_secs(3), client.events().recv())
            .await
            .expect("timed out waiting for a link event")
            .expect("link event channel should not be closed");
        if matches!(event, LinkEvent::Resync { .. }) {
            break;
        }
    }

    let state = client
        .request("state.get", serde_json::json!({}))
        .await
        .expect("state.get should succeed");
    assert_eq!(state["lens"].as_str(), Some("back-wide"));
}

#[tokio::test]
async fn ffi_connect_camera_registers_a_working_handle() {
    let handle = start_camera("h01-cam-b", "h01-token-b").await;
    let camera_id = connect_camera(handle.url(), "h01-token-b".to_string(), None)
        .await
        .expect("ffi connect_camera should succeed");

    // The handle is registered and usable for a follow-up request.
    let reply = zynko_ffi::api::client::camera_request(
        camera_id,
        "state.get".to_string(),
        "{}".to_string(),
    )
    .await
    .expect("camera_request over the registered handle should succeed");
    assert!(
        reply.contains("back-wide"),
        "unexpected state reply: {reply}"
    );

    zynko_ffi::api::client::disconnect_camera(camera_id)
        .await
        .expect("disconnect should succeed");
}

#[tokio::test]
async fn hub_and_camera_pair_over_websocket_and_issue_a_working_token() {
    let pin = Pin::parse("123456").expect("pin should parse");
    let camera = Arc::new(FakeCamera::build(
        FakeCameraConfig::basic("h01-pair-cam", "Pair Cam", 0, "pre-paired-token")
            .with_pin(pin.clone()),
    ));
    let handle = camera
        .clone()
        .start()
        .await
        .expect("fake camera should bind a port and advertise");

    let result = zynko_ffi::api::pairing::pair_camera(
        handle.url(),
        "h01-hub".to_string(),
        pin.to_string(),
        None,
    )
    .await
    .expect("the hub should complete PAKE over /v1/pair");
    assert_eq!(result.fingerprint.len(), 64);
    assert_ne!(result.token, "pre-paired-token");
    assert!(
        camera
            .tokens
            .lock()
            .expect("token ledger lock")
            .is_valid(&result.token)
    );

    let mut client = ControlClient::connect(
        handle.url(),
        result.token,
        None,
        LinkConfig {
            request_timeout: Duration::from_secs(3),
            ..LinkConfig::default()
        },
    )
    .await
    .expect("paired token should authenticate a control link");

    loop {
        let event = timeout(Duration::from_secs(3), client.events().recv())
            .await
            .expect("timed out waiting for a link event")
            .expect("link event channel should not be closed");
        if matches!(event, LinkEvent::Resync { .. }) {
            break;
        }
    }

    let state = client
        .request("state.get", serde_json::json!({}))
        .await
        .expect("the newly issued token should authorize the control link");
    assert_eq!(state["lens"].as_str(), Some("back-wide"));
}

#[tokio::test]
async fn wrong_pin_does_not_mint_tokens_and_lockout_survives_new_sessions() {
    let camera = Arc::new(FakeCamera::build(
        FakeCameraConfig::basic("h01-lockout-cam", "Lockout Cam", 0, "seed-token")
            .with_pin(Pin::parse("123456").expect("pin should parse")),
    ));
    let handle = camera
        .clone()
        .start()
        .await
        .expect("fake camera should bind a port and advertise");

    for attempt in 0..5 {
        let error = zynko_client::pair_camera(
            &handle.url(),
            "h01-hub",
            &Pin::parse("999999").expect("pin should parse"),
            None,
            &LinkConfig::default(),
        )
        .await
        .expect_err("incorrect PIN must fail");
        assert_eq!(
            error,
            zynko_client::PairingClientError::WrongPin,
            "attempt {attempt}"
        );
    }

    let error = zynko_client::pair_camera(
        &handle.url(),
        "h01-hub",
        &Pin::parse("123456").expect("pin should parse"),
        None,
        &LinkConfig::default(),
    )
    .await
    .expect_err("the camera should retain lockout across pairing connections");
    assert!(matches!(
        error,
        zynko_client::PairingClientError::Locked { .. }
    ));
    assert_eq!(
        camera
            .tokens
            .lock()
            .expect("token ledger lock")
            .issued_count(),
        1,
        "failed attempts must not leave unused issued tokens"
    );
}

#[test]
fn manual_endpoint_and_qr_round_trip() {
    let manual = manual_endpoint("192.168.1.50".to_string(), 9000).expect("manual endpoint");
    assert_eq!(manual.host, "192.168.1.50");
    assert_eq!(manual.port, 9000);
    assert_eq!(manual.source, "manual");

    let uri = endpoint_qr_uri("192.168.1.50".to_string(), 9000);
    let parsed = parse_qr_endpoint(uri).expect("qr uri should parse back");
    assert_eq!(parsed.host, "192.168.1.50");
    assert_eq!(parsed.port, 9000);
    assert_eq!(parsed.source, "qr");

    assert!(parse_qr_endpoint("zynko:cam?h=192.168.1.50".to_string()).is_err());
}

#[test]
fn hub_protocol_version_and_txt_round_trip() {
    assert_eq!(hub_protocol_version(), zynko_proto::PROTOCOL_VERSION);

    let txt = zynko_ffi::api::hub::hub_txt("hub-1".to_string(), "Studio Hub".to_string());
    let (id, name, proto) = parse_hub_txt(txt).expect("hub txt should parse");
    assert_eq!(id, "hub-1");
    assert_eq!(name, "Studio Hub");
    assert_eq!(proto, zynko_proto::PROTOCOL_VERSION);
}
