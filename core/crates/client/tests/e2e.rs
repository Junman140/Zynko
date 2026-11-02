use std::net::SocketAddr;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use serde_json::{Value, json};
use tokio::net::TcpListener;
use tokio::sync::oneshot;
use tokio::task::JoinHandle;
use zynko_client::{ClientError, ControlClient, LinkEvent};
use zynko_pairing::CameraIdentity;
use zynko_proto::{ErrorCode, LinkConfig, ProtocolError};
use zynko_server::{CameraService, EventBus, TokenValidator, serve, tls::server_config};

struct TestState {
    iso: u32,
}

struct TestService {
    state: Mutex<TestState>,
    applies: Mutex<Vec<Value>>,
}

impl CameraService for TestService {
    fn handle_command(&self, name: &str, payload: Option<Value>) -> Result<Value, ProtocolError> {
        match name {
            "caps.get" => Ok(json!({ "iso": [50, 3200] })),
            "state.get" => {
                let state = self.state.lock().unwrap();
                Ok(json!({ "iso": state.iso }))
            }
            "camera.set" => {
                let payload = payload.unwrap_or(Value::Null);
                self.applies.lock().unwrap().push(payload.clone());
                if let Some(iso) = payload.get("iso").and_then(Value::as_u64) {
                    self.state.lock().unwrap().iso = iso as u32;
                }
                let state = self.state.lock().unwrap();
                Ok(json!({ "iso": state.iso }))
            }
            "format.set" => Err(ProtocolError::new(ErrorCode::Busy)),
            _ => Err(ProtocolError::new(ErrorCode::Unsupported)),
        }
    }
}

struct FixedToken(&'static str);

impl TokenValidator for FixedToken {
    fn validate(&self, token: &str) -> bool {
        token == self.0
    }
}

struct Harness {
    addr: SocketAddr,
    service: Arc<TestService>,
    shutdown: oneshot::Sender<()>,
    handle: JoinHandle<std::io::Result<()>>,
}

const TOKEN: &str = "e2e-token";

async fn start_server_on(
    listener: TcpListener,
    config: LinkConfig,
    tls: Option<Arc<rustls::ServerConfig>>,
) -> Harness {
    let addr = listener.local_addr().unwrap();
    let (events, _keepalive) = EventBus::new();
    let service = Arc::new(TestService {
        state: Mutex::new(TestState { iso: 400 }),
        applies: Mutex::new(Vec::new()),
    });
    let (shutdown_tx, shutdown_rx) = oneshot::channel::<()>();
    let handle = tokio::spawn(serve(
        listener,
        service.clone(),
        Arc::new(FixedToken(TOKEN)),
        events.clone(),
        config,
        tls,
        None,
        async {
            let _ = shutdown_rx.await;
        },
    ));
    Harness {
        addr,
        service,
        shutdown: shutdown_tx,
        handle,
    }
}

async fn start_server(config: LinkConfig) -> Harness {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    start_server_on(listener, config, None).await
}

impl Harness {
    fn url(&self) -> String {
        format!("ws://{}/v1", self.addr)
    }

    fn wss_url(&self) -> String {
        format!("wss://{}/v1", self.addr)
    }

    async fn stop(self) {
        let _ = self.shutdown.send(());
        let _ = self.handle.await;
    }
}

fn relaxed_config() -> LinkConfig {
    LinkConfig {
        heartbeat_interval: Duration::from_millis(100),
        offline_timeout: Duration::from_millis(400),
        slider_window: Duration::from_millis(100),
        request_timeout: Duration::from_secs(2),
    }
}

async fn wait_for_event(
    client: &ControlClient,
    predicate: impl Fn(&LinkEvent) -> bool,
) -> LinkEvent {
    let mut events = client.subscribe();
    let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
    loop {
        let event = tokio::time::timeout_at(deadline, events.recv())
            .await
            .expect("timed out waiting for link event")
            .expect("link event channel closed");
        if predicate(&event) {
            return event;
        }
    }
}

#[tokio::test]
async fn connects_authenticates_and_resyncs_initial_state() {
    let harness = start_server(relaxed_config()).await;
    let client = ControlClient::connect(harness.url(), TOKEN, None, relaxed_config())
        .await
        .expect("connect");

    match wait_for_event(&client, |e| matches!(e, LinkEvent::Resync { .. })).await {
        LinkEvent::Resync { state } => assert_eq!(state["iso"], json!(400)),
        other => panic!("expected resync, got {other:?}"),
    }

    harness.stop().await;
}

#[tokio::test]
async fn request_response_round_trip_and_rejections() {
    let harness = start_server(relaxed_config()).await;
    let client = ControlClient::connect(harness.url(), TOKEN, None, relaxed_config())
        .await
        .expect("connect");
    let _ = wait_for_event(&client, |e| matches!(e, LinkEvent::Resync { .. })).await;

    let caps = client.request("caps.get", json!({})).await.unwrap();
    assert_eq!(caps["iso"], json!([50, 3200]));

    let applied = client
        .request("camera.set", json!({ "iso": 500 }))
        .await
        .unwrap();
    assert_eq!(applied["iso"], json!(500));
    assert_eq!(harness.service.state.lock().unwrap().iso, 500);

    let error = client
        .request("format.set", json!({ "w": 1920 }))
        .await
        .unwrap_err();
    assert!(
        matches!(error, ClientError::Rejected(ref e) if e.code == ErrorCode::Busy),
        "expected busy rejection, got {error:?}"
    );

    harness.stop().await;
}

#[tokio::test]
async fn bad_tokens_fail_during_handshake() {
    let harness = start_server(relaxed_config()).await;
    let error = match ControlClient::connect(harness.url(), "wrong", None, relaxed_config()).await {
        Err(error) => error,
        Ok(_) => panic!("bad token must not connect"),
    };
    assert!(
        matches!(error, ClientError::Auth(ref e) if e.code == ErrorCode::Unauthorized),
        "expected unauthorized, got {error:?}"
    );
    harness.stop().await;
}

#[tokio::test]
async fn slider_bursts_coalesce_to_the_newest_value() {
    let harness = start_server(relaxed_config()).await;
    let client = ControlClient::connect(harness.url(), TOKEN, None, relaxed_config())
        .await
        .expect("connect");
    let _ = wait_for_event(&client, |e| matches!(e, LinkEvent::Resync { .. })).await;

    for iso in 100..150u32 {
        client.send_slider("camera.set", json!({ "iso": iso }));
    }

    tokio::time::sleep(Duration::from_millis(600)).await;

    let applies = harness.service.applies.lock().unwrap().len();
    assert!(
        applies < 10,
        "50 slider updates must coalesce far below 30/s, saw {applies} applies"
    );
    assert_eq!(
        harness.service.state.lock().unwrap().iso,
        149,
        "newest slider value must win"
    );

    harness.stop().await;
}

#[tokio::test]
async fn reconnects_with_backoff_and_resynchronizes() {
    let harness = start_server(relaxed_config()).await;
    let addr = harness.addr;
    let client = ControlClient::connect(harness.url(), TOKEN, None, relaxed_config())
        .await
        .expect("connect");
    let _ = wait_for_event(&client, |e| matches!(e, LinkEvent::Resync { .. })).await;

    harness.stop().await;
    wait_for_event(&client, |e| matches!(e, LinkEvent::Disconnected { .. })).await;

    let listener = {
        let mut attempt = 0;
        loop {
            match TcpListener::bind(addr).await {
                Ok(listener) => break listener,
                Err(_) if attempt < 40 => {
                    attempt += 1;
                    tokio::time::sleep(Duration::from_millis(50)).await;
                }
                Err(error) => panic!("could not rebind {addr}: {error}"),
            }
        }
    };
    let restarted = start_server_on(listener, relaxed_config(), None).await;

    wait_for_event(&client, |e| matches!(e, LinkEvent::Connected)).await;
    match wait_for_event(&client, |e| matches!(e, LinkEvent::Resync { .. })).await {
        LinkEvent::Resync { state } => assert_eq!(state["iso"], json!(400)),
        other => panic!("expected resync after reconnect, got {other:?}"),
    }

    let caps = client.request("caps.get", json!({})).await.unwrap();
    assert_eq!(caps["iso"], json!([50, 3200]));

    restarted.stop().await;
}

#[tokio::test]
async fn tls_connections_verify_the_pinned_certificate_fingerprint() {
    let identity = CameraIdentity::generate("zynko-test-camera").unwrap();
    let tls = server_config(&identity).expect("tls config");
    let harness = start_server_on(
        TcpListener::bind("127.0.0.1:0").await.unwrap(),
        relaxed_config(),
        Some(tls),
    )
    .await;

    let client = ControlClient::connect(
        harness.wss_url(),
        TOKEN,
        Some(identity.pinned()),
        relaxed_config(),
    )
    .await
    .expect("wss connect with correct pin");

    match wait_for_event(&client, |e| matches!(e, LinkEvent::Resync { .. })).await {
        LinkEvent::Resync { state } => assert_eq!(state["iso"], json!(400)),
        other => panic!("expected resync, got {other:?}"),
    }

    harness.stop().await;
}

#[tokio::test]
async fn tls_rejects_a_mismatched_certificate_fingerprint() {
    let identity = CameraIdentity::generate("zynko-test-camera").unwrap();
    let impostor = CameraIdentity::generate("zynko-impostor").unwrap();
    let tls = server_config(&identity).expect("tls config");
    let harness = start_server_on(
        TcpListener::bind("127.0.0.1:0").await.unwrap(),
        relaxed_config(),
        Some(tls),
    )
    .await;

    let result = ControlClient::connect(
        harness.wss_url(),
        TOKEN,
        Some(impostor.pinned()),
        relaxed_config(),
    )
    .await;

    assert!(
        result.is_err(),
        "wrong fingerprint must not establish a wss session"
    );
    harness.stop().await;
}
