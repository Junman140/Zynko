use std::collections::HashMap;
use std::sync::{Arc, OnceLock};

use crate::frb_generated::StreamSink;

use zynko_client::{ControlClient, LinkEvent};
use zynko_pairing::PinnedIdentity;
use zynko_proto::LinkConfig;

/// A single event the control link surfaces to the hub UI.
#[derive(Debug, Clone)]
pub enum HubEvent {
    Connected,
    Disconnected {
        reason: String,
    },
    /// Full camera state after a (re)connect — the UI resyncs from this.
    StateSync {
        state_json: String,
    },
    /// A protocol `evt` (or unmatched `res`) forwarded as raw JSON.
    Message {
        json: String,
    },
    Thumbnail {
        data: Vec<u8>,
    },
}

fn clients() -> &'static tokio::sync::Mutex<HashMap<u64, Arc<ControlClient>>> {
    static CLIENTS: OnceLock<tokio::sync::Mutex<HashMap<u64, Arc<ControlClient>>>> =
        OnceLock::new();
    CLIENTS.get_or_init(|| tokio::sync::Mutex::new(HashMap::new()))
}

fn next_handle() -> u64 {
    static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1);
    NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
}

/// Connect to a camera's control link over `/v1` and register it under a handle.
///
/// `pinned_fingerprint` is required for `wss://` and ignored for `ws://`. The
/// link spawns a background task that auto-resyncs via `state.get` on every
/// reconnect, so the UI only needs to wait for the first `StateSync`.
pub async fn connect_camera(
    url: String,
    token: String,
    pinned_fingerprint: Option<String>,
) -> Result<u64, String> {
    let pinned = pinned_fingerprint.map(PinnedIdentity::from_fingerprint);
    let client = ControlClient::connect(url, token, pinned, LinkConfig::default())
        .await
        .map_err(|error| error.to_string())?;
    let handle = next_handle();
    clients().lock().await.insert(handle, Arc::new(client));
    Ok(handle)
}

/// Subscribe to a live camera's events as a Dart `Stream`.
///
/// The receiver only sees events from subscribe-time onward; the connect-time
/// `StateSync` is delivered once here and again on every reconnect.
pub async fn subscribe_camera_events(
    handle: u64,
    sink: StreamSink<HubEvent>,
) -> Result<(), String> {
    let mut rx = {
        let map = clients().lock().await;
        match map.get(&handle) {
            Some(client) => client.subscribe(),
            None => return Err("unknown camera handle".to_string()),
        }
    };
    tokio::spawn(async move {
        loop {
            match rx.recv().await {
                Ok(event) => {
                    if sink.add(HubEvent::from(event)).is_err() {
                        break;
                    }
                }
                Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => continue,
                Err(tokio::sync::broadcast::error::RecvError::Closed) => break,
            }
        }
    });
    Ok(())
}

/// Send a request/response command on the live link and wait for the reply.
pub async fn camera_request(
    handle: u64,
    name: String,
    payload_json: String,
) -> Result<String, String> {
    let payload =
        serde_json::from_str(&payload_json).map_err(|error| format!("bad payload: {error}"))?;
    let client = {
        let map = clients().lock().await;
        map.get(&handle).cloned()
    }
    .ok_or("unknown camera handle")?;
    let reply = client
        .request(&name, payload)
        .await
        .map_err(|error| error.to_string())?;
    serde_json::to_string(&reply).map_err(|error| error.to_string())
}

/// Send an authenticated binary frame to a camera (for hash-addressed LUT upload).
pub async fn send_camera_binary(handle: u64, data: Vec<u8>) -> Result<(), String> {
    let client = {
        let map = clients().lock().await;
        map.get(&handle).cloned()
    }
    .ok_or("unknown camera handle")?;
    client.send_binary(data).map_err(|error| error.to_string())
}

/// Drop a live link, ending its background task.
pub async fn disconnect_camera(handle: u64) -> Result<(), String> {
    clients().lock().await.remove(&handle);
    Ok(())
}

impl From<LinkEvent> for HubEvent {
    fn from(event: LinkEvent) -> Self {
        match event {
            LinkEvent::Connected => Self::Connected,
            LinkEvent::Disconnected { reason } => Self::Disconnected { reason },
            LinkEvent::Resync { state } => Self::StateSync {
                state_json: state.to_string(),
            },
            LinkEvent::Server(message) => Self::Message {
                json: message.to_string(),
            },
            LinkEvent::Thumbnail(data) => Self::Thumbnail { data },
        }
    }
}
