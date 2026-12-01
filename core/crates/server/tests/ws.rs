use std::sync::{Arc, Mutex};
use std::time::Duration;

use futures_util::{SinkExt, StreamExt};
use serde_json::{Value, json};
use tokio::net::TcpListener;
use tokio::sync::oneshot;
use tokio_tungstenite::tungstenite::Message as WsMessage;
use zynko_proto::{
    ErrorCode, LinkConfig, Message, MessageType, PROTOCOL_VERSION, ProtocolError, unix_time_ms,
};
use zynko_server::{CameraService, EventBus, serve};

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
            "caps.get" => Ok(json!({ "iso": [50, 3200], "manual_focus": true })),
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

    fn handle_binary(&self, data: Vec<u8>) -> Result<Value, ProtocolError> {
        Ok(json!({ "bytes": data.len() }))
    }
}

struct Harness {
    addr: std::net::SocketAddr,
    token: String,
    service: Arc<TestService>,
    events: EventBus,
    shutdown: oneshot::Sender<()>,
}

async fn start_server(config: LinkConfig) -> Harness {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let (events, _keepalive) = EventBus::new();
    let token = "test-token".to_string();
    let expected = token.clone();
    let service = Arc::new(TestService {
        state: Mutex::new(TestState { iso: 400 }),
        applies: Mutex::new(Vec::new()),
    });
    let validator = Arc::new(move |candidate: &str| candidate == expected);
    let (shutdown_tx, shutdown_rx) = oneshot::channel::<()>();
    tokio::spawn(serve(
        listener,
        service.clone(),
        validator,
        events.clone(),
        config,
        None,
        None,
        async {
            let _ = shutdown_rx.await;
        },
    ));
    Harness {
        addr,
        token,
        service,
        events,
        shutdown: shutdown_tx,
    }
}

async fn try_connect_raw(
    addr: std::net::SocketAddr,
    path: &str,
) -> Result<
    tokio_tungstenite::WebSocketStream<tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>>,
    tokio_tungstenite::tungstenite::Error,
> {
    let url = format!("ws://{addr}{path}");
    Ok(tokio_tungstenite::connect_async(url).await?.0)
}

async fn connect_raw(
    addr: std::net::SocketAddr,
    path: &str,
) -> tokio_tungstenite::WebSocketStream<tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>> {
    try_connect_raw(addr, path).await.unwrap()
}

async fn auth(
    ws: &mut tokio_tungstenite::WebSocketStream<
        tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>,
    >,
    token: &str,
) -> Message {
    auth_with_version(ws, token, PROTOCOL_VERSION).await
}

async fn auth_with_version(
    ws: &mut tokio_tungstenite::WebSocketStream<
        tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>,
    >,
    token: &str,
    version: u16,
) -> Message {
    let mut auth = Message::command("auth-1", "auth", unix_time_ms(), json!({ "token": token }));
    auth.v = version;
    ws.send(WsMessage::Text(auth.to_string().into()))
        .await
        .unwrap();
    loop {
        let frame = ws.next().await.unwrap().unwrap();
        if let WsMessage::Text(text) = frame {
            let message: Message = serde_json::from_str(&text).unwrap();
            if message.kind == MessageType::Res && message.id == "auth-1" {
                return message;
            }
        }
    }
}

async fn send_cmd(
    ws: &mut tokio_tungstenite::WebSocketStream<
        tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>,
    >,
    id: &str,
    name: &str,
    payload: Value,
) {
    let cmd = Message::command(id, name, unix_time_ms(), payload);
    ws.send(WsMessage::Text(cmd.to_string().into()))
        .await
        .unwrap();
}

async fn recv_res(
    ws: &mut tokio_tungstenite::WebSocketStream<
        tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>,
    >,
) -> Message {
    loop {
        let frame = tokio::time::timeout(Duration::from_secs(2), ws.next())
            .await
            .expect("timed out waiting for reply")
            .expect("stream ended")
            .expect("frame error");
        if let WsMessage::Text(text) = frame {
            let message: Message = serde_json::from_str(&text).unwrap();
            if message.kind == MessageType::Res {
                return message;
            }
        }
    }
}

fn fast_config() -> LinkConfig {
    LinkConfig {
        heartbeat_interval: Duration::from_millis(50),
        offline_timeout: Duration::from_millis(150),
        slider_window: Duration::from_millis(50),
        request_timeout: Duration::from_secs(2),
    }
}

#[tokio::test]
async fn rejects_bad_tokens_with_unauthorized() {
    let harness = start_server(fast_config()).await;
    let mut ws = connect_raw(harness.addr, "/v1").await;
    let reply = auth(&mut ws, "wrong-token").await;
    assert_eq!(reply.ok, Some(false));
    assert_eq!(reply.error.unwrap().code, ErrorCode::Unauthorized);
    let _ = harness.shutdown.send(());
}

#[tokio::test]
async fn serves_commands_after_authentication() {
    let harness = start_server(fast_config()).await;
    let mut ws = connect_raw(harness.addr, "/v1").await;
    let reply = auth(&mut ws, &harness.token).await;
    assert_eq!(reply.ok, Some(true));

    send_cmd(&mut ws, "c1", "state.get", json!({})).await;
    let state = recv_res(&mut ws).await;
    assert_eq!(state.payload.unwrap()["iso"], json!(400));

    send_cmd(&mut ws, "c2", "camera.set", json!({ "iso": 800 })).await;
    let applied = recv_res(&mut ws).await;
    assert_eq!(applied.ok, Some(true));
    assert_eq!(applied.payload.unwrap()["iso"], json!(800));

    send_cmd(&mut ws, "c3", "state.get", json!({})).await;
    assert_eq!(recv_res(&mut ws).await.payload.unwrap()["iso"], json!(800));

    send_cmd(&mut ws, "c4", "format.set", json!({ "w": 1920 })).await;
    let rejected = recv_res(&mut ws).await;
    assert_eq!(rejected.ok, Some(false));
    assert_eq!(rejected.error.unwrap().code, ErrorCode::Busy);
    let _ = harness.shutdown.send(());
}

#[tokio::test]
async fn rejects_other_http_paths() {
    let harness = start_server(fast_config()).await;
    let result = try_connect_raw(harness.addr, "/other").await;
    assert!(result.is_err(), "non-/v1 paths must fail the handshake");
    let _ = harness.shutdown.send(());
}

#[tokio::test]
async fn rejects_unsupported_protocol_versions() {
    let harness = start_server(fast_config()).await;
    let mut ws = connect_raw(harness.addr, "/v1").await;
    auth(&mut ws, &harness.token).await;

    let mut cmd = Message::command("v9", "state.get", unix_time_ms(), json!({}));
    cmd.v = PROTOCOL_VERSION + 1;
    ws.send(WsMessage::Text(cmd.to_string().into()))
        .await
        .unwrap();
    let reply = recv_res(&mut ws).await;
    assert_eq!(reply.error.unwrap().code, ErrorCode::UnsupportedVersion);
    let _ = harness.shutdown.send(());
}

#[tokio::test]
async fn current_server_interoperates_with_previous_protocol_version() {
    let harness = start_server(fast_config()).await;
    let mut ws = connect_raw(harness.addr, "/v1").await;
    let authenticated = auth_with_version(
        &mut ws,
        &harness.token,
        zynko_proto::MIN_SUPPORTED_PROTOCOL_VERSION,
    )
    .await;
    assert_eq!(authenticated.ok, Some(true));
    assert_eq!(authenticated.v, zynko_proto::MIN_SUPPORTED_PROTOCOL_VERSION);

    let mut command = Message::command("old-v1", "state.get", unix_time_ms(), json!({}));
    command.v = zynko_proto::MIN_SUPPORTED_PROTOCOL_VERSION;
    ws.send(WsMessage::Text(command.to_string().into()))
        .await
        .unwrap();
    let reply = recv_res(&mut ws).await;
    assert_eq!(reply.ok, Some(true));
    assert_eq!(reply.v, zynko_proto::MIN_SUPPORTED_PROTOCOL_VERSION);
    let _ = harness.shutdown.send(());
}

#[tokio::test]
async fn coalesces_camera_set_bursts_but_replies_to_every_request() {
    let harness = start_server(fast_config()).await;
    let mut ws = connect_raw(harness.addr, "/v1").await;
    auth(&mut ws, &harness.token).await;

    for iso in 100..120u32 {
        send_cmd(
            &mut ws,
            &format!("iso-{iso}"),
            "camera.set",
            json!({ "iso": iso }),
        )
        .await;
    }

    let mut replies = 0;
    while replies < 20 {
        let reply = recv_res(&mut ws).await;
        assert_eq!(reply.ok, Some(true));
        replies += 1;
    }

    let applies = harness.service.applies.lock().unwrap().len();
    assert!(
        applies < 20,
        "receiver must coalesce the burst, saw {applies} applies"
    );
    assert_eq!(harness.service.state.lock().unwrap().iso, 119);

    send_cmd(&mut ws, "final", "state.get", json!({})).await;
    assert_eq!(recv_res(&mut ws).await.payload.unwrap()["iso"], json!(119));
    let _ = harness.shutdown.send(());
}

#[tokio::test]
async fn closes_connections_that_go_silent_past_the_offline_timeout() {
    let harness = start_server(fast_config()).await;
    let mut ws = connect_raw(harness.addr, "/v1").await;
    auth(&mut ws, &harness.token).await;

    let deadline = tokio::time::Instant::now() + Duration::from_secs(2);
    loop {
        let frame = tokio::time::timeout_at(deadline, ws.next())
            .await
            .expect("server never closed the silent connection");
        match frame {
            Some(Ok(WsMessage::Close(_))) | Some(Err(_)) | None => break,
            Some(Ok(_)) => continue,
        }
    }
    let _ = harness.shutdown.send(());
}

#[tokio::test]
async fn forwards_events_and_binary_frames() {
    let harness = start_server(fast_config()).await;
    let mut ws = connect_raw(harness.addr, "/v1").await;
    auth(&mut ws, &harness.token).await;

    harness.events.emit(
        "state.changed",
        json!({ "writer": "hub", "changed": { "iso": 640 } }),
    );

    let deadline = tokio::time::Instant::now() + Duration::from_secs(2);
    loop {
        let frame = tokio::time::timeout_at(deadline, ws.next())
            .await
            .unwrap()
            .unwrap()
            .unwrap();
        if let WsMessage::Text(text) = frame {
            let message: Message = serde_json::from_str(&text).unwrap();
            if message.kind == MessageType::Evt {
                assert_eq!(message.name, "state.changed");
                assert_eq!(message.payload.unwrap()["writer"], json!("hub"));
                break;
            }
        }
    }

    ws.send(WsMessage::Binary(vec![7u8; 128].into()))
        .await
        .unwrap();
    let reply = recv_res(&mut ws).await;
    assert_eq!(reply.payload.unwrap()["bytes"], json!(128));
    let _ = harness.shutdown.send(());
}
