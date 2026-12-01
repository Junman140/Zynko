use std::fmt;

use futures_util::{SinkExt, StreamExt};
use rand::RngCore;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use tokio::net::TcpStream;
use tokio_tungstenite::tungstenite::Message as WsMessage;
use tokio_tungstenite::{
    Connector, MaybeTlsStream, WebSocketStream, connect_async, connect_async_tls_with_config,
};
use zynko_pairing::{
    HubPairing, PairingConfirm, PairingError, PairingFinish, PairingSecrets, PairingShare,
    PairingWelcome, Pin, PinnedIdentity,
};
use zynko_proto::{
    ErrorCode, LinkConfig, MIN_SUPPORTED_PROTOCOL_VERSION, Message, MessageType, PROTOCOL_VERSION,
    ProtocolError, unix_time_ms,
};

use crate::error::ClientError;
use crate::tls::pinned_client_config;

/// Errors surfaced while pairing a hub with a camera over the network.
#[derive(Debug, PartialEq)]
pub enum PairingClientError {
    Connect(String),
    Tls(String),
    Timeout,
    /// The camera is in PIN lockout; try again after `retry_after_seconds`.
    Locked {
        retry_after_seconds: u64,
    },
    /// The camera rejected the derived confirmation (wrong PIN).
    WrongPin,
    /// The camera rejected the exchange for another reason.
    Rejected(ProtocolError),
    /// Local protocol/crypto failure while driving the exchange.
    Protocol(String),
}

impl fmt::Display for PairingClientError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Connect(message) => write!(formatter, "pairing connect failed: {message}"),
            Self::Tls(message) => write!(formatter, "pairing TLS error: {message}"),
            Self::Timeout => formatter.write_str("pairing timed out"),
            Self::Locked {
                retry_after_seconds,
            } => write!(
                formatter,
                "camera pairing locked, retry after {retry_after_seconds}s"
            ),
            Self::WrongPin => formatter.write_str("wrong PIN"),
            Self::Rejected(error) => write!(formatter, "pairing rejected: {:?}", error.code),
            Self::Protocol(message) => write!(formatter, "pairing protocol error: {message}"),
        }
    }
}

impl std::error::Error for PairingClientError {}

impl From<ClientError> for PairingClientError {
    fn from(error: ClientError) -> Self {
        match error {
            ClientError::Connect(message) => Self::Connect(message),
            ClientError::Tls(message) => Self::Tls(message),
            ClientError::Timeout | ClientError::Offline => Self::Timeout,
            ClientError::Auth(error) | ClientError::Rejected(error) => Self::Rejected(error),
        }
    }
}

/// Pair with a camera at `control_url` (e.g. `ws://host:port/v1`) using `pin`.
///
/// The camera must expose the `/v1/pair` PAKE endpoint. On success the returned
/// secrets carry the issued token and the fingerprint to pin on the control link.
pub async fn pair_camera(
    control_url: &str,
    hub_id: &str,
    pin: &Pin,
    pinned: Option<&PinnedIdentity>,
    config: &LinkConfig,
) -> Result<PairingSecrets, PairingClientError> {
    let mut last_version_error = None;
    for version in (MIN_SUPPORTED_PROTOCOL_VERSION..=PROTOCOL_VERSION).rev() {
        match pair_camera_at_version(control_url, hub_id, pin, pinned, config, version).await {
            Ok(secrets) => return Ok(secrets),
            Err(PairingClientError::Rejected(error))
                if error.code == ErrorCode::UnsupportedVersion
                    && version > MIN_SUPPORTED_PROTOCOL_VERSION =>
            {
                last_version_error = Some(PairingClientError::Rejected(error));
            }
            Err(error) => return Err(error),
        }
    }
    Err(last_version_error.unwrap_or_else(|| {
        PairingClientError::Rejected(ProtocolError::new(ErrorCode::UnsupportedVersion))
    }))
}

async fn pair_camera_at_version(
    control_url: &str,
    hub_id: &str,
    pin: &Pin,
    pinned: Option<&PinnedIdentity>,
    config: &LinkConfig,
    protocol_version: u16,
) -> Result<PairingSecrets, PairingClientError> {
    let pair_url = format!("{}/pair", control_url.trim_end_matches('/'));
    let socket = open_socket(&pair_url, pinned).await?;
    let (mut tx, mut rx) = socket.split();

    let (mut hub, hello) = HubPairing::new(hub_id);
    let welcome: PairingWelcome = round_trip(
        &mut tx,
        &mut rx,
        "pairing.hello",
        &hello,
        config,
        protocol_version,
    )
    .await?;

    let (share, confirm) = hub.on_welcome(welcome, pin).map_err(map_pairing_error)?;
    let payload = ShareWithConfirm { share, confirm };
    let reply: FinishReply = match round_trip(
        &mut tx,
        &mut rx,
        "pairing.share",
        &payload,
        config,
        protocol_version,
    )
    .await
    {
        Ok(reply) => reply,
        Err(PairingClientError::Rejected(error)) if error.code == ErrorCode::Unauthorized => {
            return Err(PairingClientError::WrongPin);
        }
        Err(error) => return Err(error),
    };

    let _ = tx.send(WsMessage::Close(None)).await;
    hub.on_confirm_and_finish(&reply.confirm, &reply.finish)
        .map_err(map_pairing_error)
}

#[derive(Serialize)]
struct ShareWithConfirm {
    share: PairingShare,
    confirm: PairingConfirm,
}

#[derive(Deserialize)]
struct FinishReply {
    confirm: PairingConfirm,
    finish: PairingFinish,
}

async fn open_socket(
    url: &str,
    pinned: Option<&PinnedIdentity>,
) -> Result<WebSocketStream<MaybeTlsStream<TcpStream>>, PairingClientError> {
    if url.starts_with("wss://") {
        let pinned = pinned.ok_or_else(|| {
            PairingClientError::Tls("wss:// requires a pinned certificate fingerprint".to_string())
        })?;
        let tls_config = pinned_client_config(pinned)?;
        let connector = Connector::Rustls(tls_config);
        connect_async_tls_with_config(url, None, false, Some(connector))
            .await
            .map(|(socket, _)| socket)
            .map_err(|error| PairingClientError::Connect(error.to_string()))
    } else {
        connect_async(url)
            .await
            .map(|(socket, _)| socket)
            .map_err(|error| PairingClientError::Connect(error.to_string()))
    }
}

async fn round_trip<T, Out, Sink, Stream>(
    tx: &mut Sink,
    rx: &mut Stream,
    name: &str,
    payload: &T,
    config: &LinkConfig,
    protocol_version: u16,
) -> Result<Out, PairingClientError>
where
    T: serde::Serialize,
    Out: for<'de> Deserialize<'de>,
    Sink: SinkExt<WsMessage> + Unpin,
    Sink::Error: std::fmt::Debug,
    Stream: StreamExt<Item = Result<WsMessage, tokio_tungstenite::tungstenite::Error>> + Unpin,
{
    let id = random_id();
    let value = serde_json::to_value(payload)
        .map_err(|error| PairingClientError::Protocol(error.to_string()))?;
    let mut command = Message::command(&id, name, unix_time_ms(), value);
    command.v = protocol_version;
    tx.send(WsMessage::Text(command.to_string().into()))
        .await
        .map_err(|error| PairingClientError::Connect(format!("{error:?}")))?;

    let deadline = tokio::time::Instant::now() + config.request_timeout;
    loop {
        let frame = match tokio::time::timeout_at(deadline, rx.next()).await {
            Ok(Some(frame)) => frame,
            Ok(None) => {
                return Err(PairingClientError::Connect(
                    "camera closed during pairing".to_string(),
                ));
            }
            Err(_) => return Err(PairingClientError::Timeout),
        };
        let frame = frame.map_err(|error| PairingClientError::Connect(error.to_string()))?;
        match frame {
            WsMessage::Text(text) => {
                let reply: Message = serde_json::from_str(&text)
                    .map_err(|error| PairingClientError::Protocol(error.to_string()))?;
                if reply.kind != MessageType::Res || reply.id != id {
                    continue;
                }
                if reply.v != protocol_version
                    && !reply
                        .error
                        .as_ref()
                        .is_some_and(|error| error.code == ErrorCode::UnsupportedVersion)
                {
                    return Err(PairingClientError::Protocol(format!(
                        "peer protocol mismatch: expected {protocol_version}, received {}",
                        reply.v
                    )));
                }
                if reply.ok == Some(true) {
                    let value: Value = reply.payload.unwrap_or(Value::Null);
                    return serde_json::from_value(value)
                        .map_err(|error| PairingClientError::Protocol(error.to_string()));
                }
                if let Some(seconds) = reply
                    .payload
                    .as_ref()
                    .and_then(|payload| payload.get("retry_after_seconds"))
                    .and_then(Value::as_u64)
                {
                    return Err(PairingClientError::Locked {
                        retry_after_seconds: seconds,
                    });
                }
                return Err(PairingClientError::Rejected(
                    reply
                        .error
                        .unwrap_or_else(|| ProtocolError::new(ErrorCode::Unauthorized)),
                ));
            }
            WsMessage::Ping(payload) => {
                let _ = tx.send(WsMessage::Pong(payload)).await;
            }
            WsMessage::Close(_) => {
                return Err(PairingClientError::Connect(
                    "camera closed during pairing".to_string(),
                ));
            }
            _ => {}
        }
    }
}

fn random_id() -> String {
    let mut id = [0u8; 8];
    rand::rngs::OsRng.fill_bytes(&mut id);
    id.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn map_pairing_error(error: PairingError) -> PairingClientError {
    match error {
        PairingError::WrongConfirm => PairingClientError::WrongPin,
        PairingError::Locked { retry_after } => PairingClientError::Locked {
            retry_after_seconds: retry_after.as_secs(),
        },
        PairingError::Protocol(message) => PairingClientError::Protocol(message.to_string()),
        PairingError::Crypto(message) => PairingClientError::Protocol(message),
    }
}
