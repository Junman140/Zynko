use std::collections::HashMap;
use std::sync::atomic::{AtomicU16, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Instant;

use futures_util::{SinkExt, StreamExt};
use serde_json::{Value, json};
use tokio::net::TcpStream;
use tokio::sync::{broadcast, mpsc, oneshot};
use tokio::time::{MissedTickBehavior, interval};
use tokio_tungstenite::tungstenite::Message as WsMessage;
use tokio_tungstenite::{
    Connector, MaybeTlsStream, WebSocketStream, connect_async, connect_async_tls_with_config,
};
use zynko_pairing::PinnedIdentity;
use zynko_proto::{
    ErrorCode, LinkConfig, MIN_SUPPORTED_PROTOCOL_VERSION, Message, MessageType, PROTOCOL_VERSION,
    ProtocolError, unix_time_ms,
};

use crate::backoff::ExponentialBackoff;
use crate::error::ClientError;
use crate::throttle::SliderThrottle;
use crate::tls::pinned_client_config;

#[derive(Debug, Clone)]
pub enum LinkEvent {
    Connected,
    Disconnected { reason: String },
    Resync { state: Value },
    Server(Message),
    Thumbnail(Vec<u8>),
}

enum Outbound {
    Text(Message),
    Binary(Vec<u8>),
}

type SharedSocket = WebSocketStream<MaybeTlsStream<TcpStream>>;

pub struct ControlClient {
    tx: mpsc::UnboundedSender<Outbound>,
    events_tx: broadcast::Sender<LinkEvent>,
    events_rx: broadcast::Receiver<LinkEvent>,
    pending: Arc<Mutex<HashMap<String, oneshot::Sender<Message>>>>,
    slider: Arc<Mutex<SliderThrottle>>,
    config: LinkConfig,
    protocol_version: Arc<AtomicU16>,
}

impl ControlClient {
    pub async fn connect(
        url: impl Into<String>,
        token: impl Into<String>,
        pinned: Option<PinnedIdentity>,
        config: LinkConfig,
    ) -> Result<Self, ClientError> {
        let url = url.into();
        let token = token.into();
        let (socket, protocol_version) = handshake(&url, &token, pinned.as_ref(), &config).await?;
        let protocol_version = Arc::new(AtomicU16::new(protocol_version));

        let (events_tx, events_rx) = broadcast::channel(256);
        let (tx, rx) = mpsc::unbounded_channel();
        let pending: Arc<Mutex<HashMap<String, oneshot::Sender<Message>>>> =
            Arc::new(Mutex::new(HashMap::new()));
        let slider = Arc::new(Mutex::new(SliderThrottle::new(config.slider_window)));
        let negotiated_version = protocol_version.clone();
        let _ = events_tx.send(LinkEvent::Connected);

        let client = Self {
            tx,
            events_tx: events_tx.clone(),
            events_rx,
            pending: pending.clone(),
            slider: slider.clone(),
            config: config.clone(),
            protocol_version,
        };

        tokio::spawn(async move {
            let mut rx = rx;
            let mut backoff = ExponentialBackoff::new();
            let mut socket = Some(socket);
            loop {
                if let Some(connected) = socket.take() {
                    let reason = session_loop(
                        connected,
                        negotiated_version.load(Ordering::Relaxed),
                        &mut rx,
                        &events_tx,
                        &pending,
                        &slider,
                        &config,
                    )
                    .await;
                    pending.lock().expect("pending lock").clear();
                    if reason == "client dropped" {
                        return;
                    }
                    let _ = events_tx.send(LinkEvent::Disconnected { reason });
                }
                loop {
                    let delay = backoff.next_delay();
                    tokio::time::sleep(delay).await;
                    match handshake(&url, &token, pinned.as_ref(), &config).await {
                        Ok((reconnected, version)) => {
                            backoff.reset();
                            negotiated_version.store(version, Ordering::Relaxed);
                            let _ = events_tx.send(LinkEvent::Connected);
                            socket = Some(reconnected);
                            break;
                        }
                        Err(_) => continue,
                    }
                }
            }
        });

        Ok(client)
    }

    pub fn subscribe(&self) -> broadcast::Receiver<LinkEvent> {
        self.events_tx.subscribe()
    }

    pub fn events(&mut self) -> &mut broadcast::Receiver<LinkEvent> {
        &mut self.events_rx
    }

    pub async fn request(&self, name: &str, payload: Value) -> Result<Value, ClientError> {
        let id = random_id();
        let mut message = Message::command(&id, name, unix_time_ms(), payload);
        message.v = self.protocol_version.load(Ordering::Relaxed);
        let (tx, rx) = oneshot::channel();
        self.pending
            .lock()
            .expect("pending lock")
            .insert(id.clone(), tx);
        self.tx
            .send(Outbound::Text(message))
            .map_err(|_| ClientError::Offline)?;
        match tokio::time::timeout(self.config.request_timeout, rx).await {
            Ok(Ok(reply)) => {
                if reply.ok == Some(false) {
                    Err(ClientError::Rejected(
                        reply
                            .error
                            .unwrap_or_else(|| ProtocolError::new(ErrorCode::Busy)),
                    ))
                } else {
                    Ok(reply.payload.unwrap_or(Value::Null))
                }
            }
            Ok(Err(_)) => {
                self.pending.lock().expect("pending lock").remove(&id);
                Err(ClientError::Offline)
            }
            Err(_) => {
                self.pending.lock().expect("pending lock").remove(&id);
                Err(ClientError::Timeout)
            }
        }
    }

    /// Throttled slider-class update: at most one message per window, newest wins.
    pub fn send_slider(&self, name: &str, payload: Value) {
        let mut message = Message::command(random_id(), name, unix_time_ms(), payload);
        message.v = self.protocol_version.load(Ordering::Relaxed);
        if let Some(message) = self
            .slider
            .lock()
            .expect("slider lock")
            .submit(Instant::now(), message)
        {
            let _ = self.tx.send(Outbound::Text(message));
        }
    }

    pub fn send_binary(&self, data: Vec<u8>) -> Result<(), ClientError> {
        self.tx
            .send(Outbound::Binary(data))
            .map_err(|_| ClientError::Offline)
    }
}

async fn handshake(
    url: &str,
    token: &str,
    pinned: Option<&PinnedIdentity>,
    config: &LinkConfig,
) -> Result<(SharedSocket, u16), ClientError> {
    let mut last_version_error = None;
    for version in (MIN_SUPPORTED_PROTOCOL_VERSION..=PROTOCOL_VERSION).rev() {
        match handshake_at_version(url, token, pinned, config, version).await {
            Ok(socket) => return Ok((socket, version)),
            Err(error)
                if is_version_rejection(&error) && version > MIN_SUPPORTED_PROTOCOL_VERSION =>
            {
                last_version_error = Some(error);
            }
            Err(error) => return Err(error),
        }
    }
    Err(last_version_error.unwrap_or_else(|| {
        ClientError::Rejected(ProtocolError::new(ErrorCode::UnsupportedVersion))
    }))
}

fn is_version_rejection(error: &ClientError) -> bool {
    matches!(
        error,
        ClientError::Auth(protocol_error) | ClientError::Rejected(protocol_error)
            if protocol_error.code == ErrorCode::UnsupportedVersion
    )
}

async fn handshake_at_version(
    url: &str,
    token: &str,
    pinned: Option<&PinnedIdentity>,
    config: &LinkConfig,
    protocol_version: u16,
) -> Result<SharedSocket, ClientError> {
    let socket = if url.starts_with("wss://") {
        let pinned = pinned.ok_or_else(|| {
            ClientError::Tls("wss:// requires a pinned certificate fingerprint".to_string())
        })?;
        let tls_config = pinned_client_config(pinned)?;
        let connector = Connector::Rustls(tls_config);
        connect_async_tls_with_config(url, None, false, Some(connector))
            .await
            .map_err(|error| ClientError::Connect(error.to_string()))?
            .0
    } else {
        connect_async(url)
            .await
            .map_err(|error| ClientError::Connect(error.to_string()))?
            .0
    };

    let (mut tx, mut rx) = socket.split();
    let id = random_id();
    let mut auth = Message::command(&id, "auth", unix_time_ms(), json!({ "token": token }));
    auth.v = protocol_version;
    tx.send(WsMessage::Text(auth.to_string().into()))
        .await
        .map_err(|error| ClientError::Connect(error.to_string()))?;

    let deadline = tokio::time::Instant::now() + config.request_timeout;
    loop {
        let frame = match tokio::time::timeout_at(deadline, rx.next()).await {
            Ok(Some(frame)) => frame,
            Ok(None) => return Err(ClientError::Connect("closed during auth".to_string())),
            Err(_) => return Err(ClientError::Timeout),
        };
        let frame = frame.map_err(|error| ClientError::Connect(error.to_string()))?;
        match frame {
            WsMessage::Text(text) => {
                let message: Message = serde_json::from_str(&text)
                    .map_err(|error| ClientError::Connect(format!("bad auth reply: {error}")))?;
                if message.kind == MessageType::Res && message.id == id {
                    return if message.ok == Some(true) && message.v == protocol_version {
                        tx.reunite(rx)
                            .map_err(|error| ClientError::Connect(error.to_string()))
                    } else if message
                        .error
                        .as_ref()
                        .is_some_and(|error| error.code == ErrorCode::UnsupportedVersion)
                    {
                        Err(ClientError::Auth(message.error.unwrap_or_else(|| {
                            ProtocolError::new(ErrorCode::UnsupportedVersion)
                        })))
                    } else {
                        Err(ClientError::Auth(message.error.unwrap_or_else(|| {
                            ProtocolError::new(ErrorCode::Unauthorized)
                        })))
                    };
                }
            }
            WsMessage::Ping(payload) => {
                let _ = tx.send(WsMessage::Pong(payload)).await;
            }
            WsMessage::Pong(_) => {}
            _ => {
                return Err(ClientError::Connect(
                    "unexpected frame during auth".to_string(),
                ));
            }
        }
    }
}

async fn session_loop(
    socket: SharedSocket,
    protocol_version: u16,
    rx: &mut mpsc::UnboundedReceiver<Outbound>,
    events_tx: &broadcast::Sender<LinkEvent>,
    pending: &Arc<Mutex<HashMap<String, oneshot::Sender<Message>>>>,
    slider: &Arc<Mutex<SliderThrottle>>,
    config: &LinkConfig,
) -> String {
    let (mut ws_tx, mut ws_rx) = socket.split();

    let resync_id = random_id();
    let mut get = Message::command(&resync_id, "state.get", unix_time_ms(), json!({}));
    get.v = protocol_version;
    if ws_tx
        .send(WsMessage::Text(get.to_string().into()))
        .await
        .is_err()
    {
        return "failed to send state.get".to_string();
    }

    loop {
        let frame = match tokio::time::timeout(config.request_timeout, ws_rx.next()).await {
            Ok(Some(Ok(frame))) => frame,
            Ok(Some(Err(error))) => return format!("read error: {error}"),
            Ok(None) => return "closed during resync".to_string(),
            Err(_) => return "resync timeout".to_string(),
        };
        match frame {
            WsMessage::Text(text) => {
                let Ok(message) = serde_json::from_str::<Message>(&text) else {
                    continue;
                };
                if message.v != protocol_version {
                    return format!(
                        "peer protocol mismatch: expected {protocol_version}, received {}",
                        message.v
                    );
                }
                match message.kind {
                    MessageType::Res if message.id == resync_id => {
                        let state = message.payload.unwrap_or(Value::Null);
                        let _ = events_tx.send(LinkEvent::Resync { state });
                        break;
                    }
                    MessageType::Ping => {
                        let pong = Message {
                            v: protocol_version,
                            id: message.id,
                            kind: MessageType::Pong,
                            name: message.name,
                            ts: unix_time_ms(),
                            payload: None,
                            ok: None,
                            error: None,
                        };
                        if ws_tx
                            .send(WsMessage::Text(pong.to_string().into()))
                            .await
                            .is_err()
                        {
                            return "write failed".to_string();
                        }
                    }
                    MessageType::Evt => {
                        let _ = events_tx.send(LinkEvent::Server(message));
                    }
                    _ => {}
                }
            }
            WsMessage::Ping(payload) => {
                if ws_tx.send(WsMessage::Pong(payload)).await.is_err() {
                    return "write failed".to_string();
                }
            }
            WsMessage::Close(_) => return "closed during resync".to_string(),
            _ => {}
        }
    }

    let mut last_recv = Instant::now();
    let mut heartbeat = interval(config.heartbeat_interval);
    heartbeat.set_missed_tick_behavior(MissedTickBehavior::Delay);
    let mut slider_flush = interval(config.slider_window);
    slider_flush.set_missed_tick_behavior(MissedTickBehavior::Delay);

    loop {
        tokio::select! {
            outbound = rx.recv() => {
                let Some(outbound) = outbound else {
                    return "client dropped".to_string();
                };
                let result = match outbound {
                    Outbound::Text(message) => {
                        ws_tx.send(WsMessage::Text(message.to_string().into())).await
                    }
                    Outbound::Binary(data) => ws_tx.send(WsMessage::Binary(data.into())).await,
                };
                if result.is_err() {
                    return "write failed".to_string();
                }
            }
            frame = ws_rx.next() => {
                let Some(frame) = frame else {
                    return "closed by peer".to_string();
                };
                match frame {
                    Ok(WsMessage::Text(text)) => {
                        last_recv = Instant::now();
                let Ok(message) = serde_json::from_str::<Message>(&text) else {
                    continue;
                };
                if message.v != protocol_version {
                    return format!(
                        "peer protocol mismatch: expected {protocol_version}, received {}",
                        message.v
                    );
                }
                match message.kind {
                            MessageType::Res => {
                                if let Some(waiter) =
                                    pending.lock().expect("pending lock").remove(&message.id)
                                {
                                    let _ = waiter.send(message);
                                } else {
                                    // Replies with no pending waiter (e.g. the
                                    // server's response to a binary frame) still
                                    // deserve to reach the caller as an event.
                                    let _ = events_tx.send(LinkEvent::Server(message));
                                }
                            }
                            MessageType::Evt => {
                                let _ = events_tx.send(LinkEvent::Server(message));
                            }
                            MessageType::Ping => {
                                let pong = Message {
                                    v: protocol_version,
                                    id: message.id,
                                    kind: MessageType::Pong,
                                    name: message.name,
                                    ts: unix_time_ms(),
                                    payload: None,
                                    ok: None,
                                    error: None,
                                };
                                if ws_tx
                                    .send(WsMessage::Text(pong.to_string().into()))
                                    .await
                                    .is_err()
                                {
                                    return "write failed".to_string();
                                }
                            }
                            _ => {}
                        }
                    }
                    Ok(WsMessage::Binary(data)) => {
                        last_recv = Instant::now();
                        let _ = events_tx.send(LinkEvent::Thumbnail(data.to_vec()));
                    }
                    Ok(WsMessage::Ping(payload)) => {
                        last_recv = Instant::now();
                        if ws_tx.send(WsMessage::Pong(payload)).await.is_err() {
                            return "write failed".to_string();
                        }
                    }
                    Ok(WsMessage::Pong(_)) | Ok(WsMessage::Frame(_)) => {
                        last_recv = Instant::now();
                    }
                    Ok(WsMessage::Close(_)) => return "closed by peer".to_string(),
                    Err(error) => return format!("read error: {error}"),
                }
            }
            _ = heartbeat.tick() => {
                if last_recv.elapsed() > config.offline_timeout {
                    return "offline: no traffic".to_string();
                }
                let ping = Message {
                    v: protocol_version,
                    id: random_id(),
                    kind: MessageType::Ping,
                    name: "heartbeat".to_string(),
                    ts: unix_time_ms(),
                    payload: None,
                    ok: None,
                    error: None,
                };
                if ws_tx
                    .send(WsMessage::Text(ping.to_string().into()))
                    .await
                    .is_err()
                {
                    return "write failed".to_string();
                }
            }
            _ = slider_flush.tick() => {
                let flushed = slider.lock().expect("slider lock").flush(Instant::now());
                if let Some(message) = flushed
                    && ws_tx
                        .send(WsMessage::Text(message.to_string().into()))
                        .await
                        .is_err()
                {
                    return "write failed".to_string();
                }
            }
        }
    }
}

fn random_id() -> String {
    use rand::RngCore;
    let mut bytes = [0u8; 8];
    rand::rngs::OsRng.fill_bytes(&mut bytes);
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}
