use std::sync::Arc;
use std::time::Instant;

use futures_util::{SinkExt, StreamExt};
use serde_json::json;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::time::MissedTickBehavior;
use tokio_tungstenite::tungstenite::Message as WsMessage;
use tokio_tungstenite::tungstenite::handshake::server::{ErrorResponse, Request, Response};
use zynko_proto::{ErrorCode, LinkConfig, Message, MessageType, ProtocolError, unix_time_ms};

use crate::auth::TokenValidator;
use crate::pairing::{PairingService, serve_pairing};
use crate::service::{CameraService, EventBus};

pub async fn serve_connection<S, V, T>(
    stream: T,
    service: Arc<S>,
    validator: Arc<V>,
    events: EventBus,
    config: LinkConfig,
    pairing: Option<Arc<dyn PairingService>>,
) where
    S: CameraService,
    V: TokenValidator,
    T: AsyncRead + AsyncWrite + Unpin + Send + 'static,
{
    let path_slot = Arc::new(std::sync::Mutex::new(String::new()));
    let slot = path_slot.clone();
    let allow_pairing = pairing.is_some();
    #[allow(clippy::result_large_err)] // ErrorResponse size is fixed by tungstenite's API
    let callback = move |request: &Request, response: Response| {
        let path = request.uri().path().to_string();
        if path == "/v1" || (path == "/v1/pair" && allow_pairing) {
            *slot.lock().expect("path slot") = path;
            Ok(response)
        } else {
            Err(ErrorResponse::new(Some("not found".into())))
        }
    };
    let ws = match tokio_tungstenite::accept_hdr_async(stream, callback).await {
        Ok(ws) => ws,
        Err(_) => return,
    };
    let (mut ws_tx, mut ws_rx) = ws.split();

    let path = path_slot.lock().expect("path slot").clone();
    if path == "/v1/pair" {
        if let Some(pairing) = pairing {
            let _ = serve_pairing(&mut ws_tx, &mut ws_rx, pairing).await;
        }
        let _ = ws_tx.send(WsMessage::Close(None)).await;
        return;
    }

    let auth = match authenticate(&mut ws_rx, &validator, &config).await {
        Ok(auth) => auth,
        Err(reply) => {
            if let Some(reply) = reply {
                let _ = ws_tx.send(WsMessage::Text(reply.to_string().into())).await;
            }
            let _ = ws_tx.send(WsMessage::Close(None)).await;
            return;
        }
    };
    let authenticated_token = auth
        .payload
        .as_ref()
        .and_then(|payload| payload.get("token"))
        .and_then(serde_json::Value::as_str)
        .unwrap_or_default()
        .to_string();
    let negotiated_version = auth.v;
    let mut ok = Message::reply(
        &auth.id,
        "auth",
        unix_time_ms(),
        json!({ "authorized": true }),
    );
    ok.v = negotiated_version;
    if ws_tx
        .send(WsMessage::Text(ok.to_string().into()))
        .await
        .is_err()
    {
        return;
    }

    let mut last_recv = Instant::now();
    let mut heartbeat = tokio::time::interval(config.heartbeat_interval);
    heartbeat.set_missed_tick_behavior(MissedTickBehavior::Delay);
    let mut slider_tick = tokio::time::interval(config.slider_window);
    slider_tick.set_missed_tick_behavior(MissedTickBehavior::Delay);
    let mut events_rx = events.subscribe();
    let mut binary_events_rx = events.subscribe_binary();
    let mut slider = SliderBatch::default();

    loop {
        tokio::select! {
            frame = ws_rx.next() => {
                let Some(frame) = frame else { break };
                match frame {
                    Ok(WsMessage::Text(text)) => {
                        last_recv = Instant::now();
                        let Ok(msg) = serde_json::from_str::<Message>(&text) else {
                            continue;
                        };
                        if msg.validate_version().is_err() || msg.v != negotiated_version {
                            let reply = Message::error_for(
                                &msg,
                                unix_time_ms(),
                                ProtocolError::new(ErrorCode::UnsupportedVersion),
                            );
                            if !send_text(&mut ws_tx, &reply).await { break; }
                            continue;
                        }
                        match msg.kind {
                            MessageType::Cmd => {
                                if msg.name == "camera.set" {
                                    slider.push(msg);
                                } else {
                                    let reply = dispatch(&service, &msg, &authenticated_token);
                                    if !send_text(&mut ws_tx, &reply).await { break; }
                                }
                            }
                            MessageType::Ping => {
                                let pong = Message {
                                    v: negotiated_version,
                                    id: msg.id,
                                    kind: MessageType::Pong,
                                    name: msg.name,
                                    ts: unix_time_ms(),
                                    payload: None,
                                    ok: None,
                                    error: None,
                                };
                                if !send_text(&mut ws_tx, &pong).await { break; }
                            }
                            _ => {}
                        }
                    }
                    Ok(WsMessage::Binary(data)) => {
                        last_recv = Instant::now();
                        let now = unix_time_ms();
                        let reply = match service.handle_binary(data.to_vec()) {
                            Ok(payload) => {
                                let mut reply = Message::reply(random_id(), "bin", now, payload);
                                reply.v = negotiated_version;
                                reply
                            }
                            Err(error) => {
                                let mut reply = Message::error(random_id(), "bin", now, error);
                                reply.v = negotiated_version;
                                reply
                            }
                        };
                        if !send_text(&mut ws_tx, &reply).await { break; }
                    }
                    Ok(WsMessage::Ping(_)) | Ok(WsMessage::Pong(_)) | Ok(WsMessage::Frame(_)) => {
                        last_recv = Instant::now();
                    }
                    Ok(WsMessage::Close(_)) | Err(_) => break,
                }
            }
            _ = heartbeat.tick() => {
                if last_recv.elapsed() > config.offline_timeout {
                    break;
                }
                let ping = Message {
                    v: negotiated_version,
                    id: random_id(),
                    kind: MessageType::Ping,
                    name: "heartbeat".to_string(),
                    ts: unix_time_ms(),
                    payload: None,
                    ok: None,
                    error: None,
                };
                if !send_text(&mut ws_tx, &ping).await { break; }
            }
            _ = slider_tick.tick() => {
                if let Some((requests, latest)) = slider.take() {
                    let now = unix_time_ms();
                    let outcome = service.handle_command(&latest.name, latest.payload.clone());
                    let mut send_failed = false;
                    for request in requests {
                        let reply = match &outcome {
                            Ok(payload) => Message::reply_for(&request, now, payload.clone()),
                            Err(error) => Message::error_for(&request, now, error.clone()),
                        };
                        if !send_text(&mut ws_tx, &reply).await {
                            send_failed = true;
                            break;
                        }
                    }
                    if send_failed {
                        break;
                    }
                }
            }
            event = events_rx.recv() => {
                match event {
                    Ok(message) => {
                        let mut message = message;
                        message.v = negotiated_version;
                        if !send_text(&mut ws_tx, &message).await { break; }
                    }
                    Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => continue,
                    Err(tokio::sync::broadcast::error::RecvError::Closed) => break,
                }
            }
            binary = binary_events_rx.recv() => {
                match binary {
                    Ok(event) if event.target_token.as_deref() == Some(authenticated_token.as_str()) => {
                        if ws_tx.send(WsMessage::Binary(event.data.into())).await.is_err() { break; }
                    }
                    Ok(_) => {}
                    Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => continue,
                    Err(tokio::sync::broadcast::error::RecvError::Closed) => break,
                }
            }
        }
    }
    let _ = ws_tx.send(WsMessage::Close(None)).await;
}

async fn authenticate<V>(
    ws_rx: &mut (
             impl StreamExt<Item = Result<WsMessage, tokio_tungstenite::tungstenite::Error>> + Unpin
         ),
    validator: &Arc<V>,
    config: &LinkConfig,
) -> Result<Message, Option<Message>>
where
    V: TokenValidator,
{
    let deadline = tokio::time::Instant::now() + config.request_timeout;
    loop {
        let frame = match tokio::time::timeout_at(deadline, ws_rx.next()).await {
            Ok(Some(frame)) => frame,
            Ok(None) | Err(_) => return Err(None),
        };
        let frame = match frame {
            Ok(frame) => frame,
            Err(_) => return Err(None),
        };
        match frame {
            WsMessage::Text(text) => {
                let Ok(msg) = serde_json::from_str::<Message>(&text) else {
                    return Err(Some(protocol_unauthorized()));
                };
                if msg.validate_version().is_err() {
                    return Err(Some(Message::error_for(
                        &msg,
                        unix_time_ms(),
                        ProtocolError::new(ErrorCode::UnsupportedVersion),
                    )));
                }
                if msg.kind != MessageType::Cmd || msg.name != "auth" {
                    return Err(Some(Message::error_for(
                        &msg,
                        unix_time_ms(),
                        ProtocolError::new(ErrorCode::Unauthorized),
                    )));
                }
                let token = msg
                    .payload
                    .as_ref()
                    .and_then(|payload| payload.get("token"))
                    .and_then(|token| token.as_str());
                match token {
                    Some(token) if validator.validate(token) => return Ok(msg),
                    _ => {
                        return Err(Some(Message::error_for(
                            &msg,
                            unix_time_ms(),
                            ProtocolError::new(ErrorCode::Unauthorized),
                        )));
                    }
                }
            }
            WsMessage::Ping(_) | WsMessage::Pong(_) => continue,
            _ => return Err(Some(protocol_unauthorized())),
        }
    }
}

fn protocol_unauthorized() -> Message {
    Message::error(
        random_id(),
        "auth",
        unix_time_ms(),
        ProtocolError::new(ErrorCode::Unauthorized),
    )
}

fn dispatch<S: CameraService>(service: &Arc<S>, msg: &Message, token: &str) -> Message {
    let now = unix_time_ms();
    match service.handle_authenticated_command(token, &msg.name, msg.payload.clone()) {
        Ok(payload) => Message::reply_for(msg, now, payload),
        Err(error) => Message::error_for(msg, now, error),
    }
}

#[derive(Default)]
struct SliderBatch {
    requests: Vec<Message>,
    latest: Option<Message>,
}

impl SliderBatch {
    fn push(&mut self, message: Message) {
        self.requests.push(message.clone());
        self.latest = Some(message);
    }

    fn take(&mut self) -> Option<(Vec<Message>, Message)> {
        if self.requests.is_empty() {
            return None;
        }
        let requests = std::mem::take(&mut self.requests);
        let latest = self.latest.take()?;
        Some((requests, latest))
    }
}

async fn send_text<S>(sink: &mut S, message: &Message) -> bool
where
    S: futures_util::Sink<WsMessage> + Unpin,
{
    let text = match serde_json::to_string(message) {
        Ok(text) => text,
        Err(_) => return false,
    };
    sink.send(WsMessage::Text(text.into())).await.is_ok()
}

fn random_id() -> String {
    use rand::RngCore;
    let mut bytes = [0u8; 8];
    rand::rngs::OsRng.fill_bytes(&mut bytes);
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}
