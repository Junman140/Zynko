use std::sync::Arc;
use std::time::Instant;

use futures_util::{SinkExt, StreamExt};
use serde::Deserialize;
use serde_json::json;
use tokio_tungstenite::tungstenite::Message as WsMessage;
use zynko_pairing::{
    CameraPairing, PairingConfirm, PairingError, PairingHello, PairingSecrets, PairingShare,
};
use zynko_proto::{ErrorCode, Message, ProtocolError, unix_time_ms};

/// Camera-side hooks the pairing endpoint needs: a fresh single-use PAKE
/// session and the secrets (token + fingerprint) to hand back on success.
pub trait PairingService: Send + Sync + 'static {
    fn new_session(&self) -> CameraPairing;
    fn issue_secrets(&self) -> Result<PairingSecrets, String>;
    fn revoke_token(&self, token: &str) -> Result<(), String>;
}

/// Drives the four-message PAKE exchange over an already-accepted WebSocket.
///
/// Wire flow (payloads are the `zynko-pairing` structs):
/// 1. hub  -> `pairing.hello` `PairingHello`
/// 2. cam  -> `pairing.welcome` `PairingWelcome`
/// 3. hub  -> `pairing.share` `{ share, confirm }`
/// 4. cam  -> `pairing.finish` `{ confirm, finish }`
pub async fn serve_pairing<S, R>(
    mut tx: S,
    mut rx: R,
    pairing: Arc<dyn PairingService>,
) -> Result<(), ()>
where
    S: SinkExt<WsMessage> + Unpin,
    R: StreamExt<Item = Result<WsMessage, tokio_tungstenite::tungstenite::Error>> + Unpin,
{
    let mut session: Option<CameraPairing> = None;
    let mut negotiated_version = None;
    while let Some(frame) = rx.next().await {
        let Ok(WsMessage::Text(text)) = frame else {
            continue;
        };
        let Ok(msg) = serde_json::from_str::<Message>(&text) else {
            continue;
        };
        let now = unix_time_ms();
        if msg.validate_version().is_err() {
            let reply =
                Message::error_for(&msg, now, ProtocolError::new(ErrorCode::UnsupportedVersion));
            if tx
                .send(WsMessage::Text(reply.to_string().into()))
                .await
                .is_err()
            {
                return Err(());
            }
            continue;
        }
        match negotiated_version {
            Some(version) if msg.v != version => {
                let reply = Message::error_for(
                    &msg,
                    now,
                    ProtocolError::new(ErrorCode::UnsupportedVersion),
                );
                if tx
                    .send(WsMessage::Text(reply.to_string().into()))
                    .await
                    .is_err()
                {
                    return Err(());
                }
                continue;
            }
            None if msg.name == "pairing.hello" => negotiated_version = Some(msg.v),
            _ => {}
        }
        if msg.kind != zynko_proto::MessageType::Cmd {
            let reply = bad_state(&msg, now);
            if tx
                .send(WsMessage::Text(reply.to_string().into()))
                .await
                .is_err()
            {
                return Err(());
            }
            continue;
        }
        let reply = match msg.name.as_str() {
            "pairing.hello" => match decode::<PairingHello>(&msg) {
                Ok(hello) => {
                    let mut fresh = pairing.new_session();
                    match fresh.on_hello(hello, Instant::now()) {
                        Ok(welcome) => {
                            session = Some(fresh);
                            Message::reply_for(&msg, now, json!(welcome))
                        }
                        Err(error) => pairing_error(&msg, now, error),
                    }
                }
                Err(()) => invalid_payload(&msg, now),
            },
            "pairing.share" => match session.take() {
                Some(mut active) => match decode::<ShareWithConfirm>(&msg) {
                    Ok(payload) => match active.on_share(payload.share) {
                        Ok(()) => match pairing.issue_secrets() {
                            Ok(secrets) => {
                                match active.on_confirm(&payload.confirm, &secrets, Instant::now())
                                {
                                    Ok((confirm, finish)) => Message::reply_for(
                                        &msg,
                                        now,
                                        json!({ "confirm": confirm, "finish": finish }),
                                    ),
                                    Err(error) => {
                                        if pairing.revoke_token(&secrets.token).is_ok() {
                                            pairing_error(&msg, now, error)
                                        } else {
                                            bad_state(&msg, now)
                                        }
                                    }
                                }
                            }
                            Err(_) => bad_state(&msg, now),
                        },
                        Err(error) => pairing_error(&msg, now, error),
                    },
                    Err(()) => invalid_payload(&msg, now),
                },
                None => bad_state(&msg, now),
            },
            _ => bad_state(&msg, now),
        };
        if tx
            .send(WsMessage::Text(reply.to_string().into()))
            .await
            .is_err()
        {
            return Err(());
        }
    }
    Ok(())
}

#[derive(Deserialize)]
struct ShareWithConfirm {
    share: PairingShare,
    confirm: PairingConfirm,
}

fn decode<T: for<'de> Deserialize<'de>>(msg: &Message) -> Result<T, ()> {
    let payload = msg.payload.clone().unwrap_or(serde_json::Value::Null);
    serde_json::from_value(payload).map_err(|_| ())
}

fn invalid_payload(msg: &Message, now: u64) -> Message {
    Message::error_for(msg, now, ProtocolError::new(ErrorCode::Unsupported))
}

fn bad_state(msg: &Message, now: u64) -> Message {
    Message::error_for(msg, now, ProtocolError::new(ErrorCode::BadState))
}

fn pairing_error(msg: &Message, now: u64, error: PairingError) -> Message {
    match error {
        PairingError::Locked { retry_after } => Message {
            v: msg.v,
            id: msg.id.clone(),
            kind: zynko_proto::MessageType::Res,
            name: msg.name.clone(),
            ts: now,
            payload: Some(json!({ "retry_after_seconds": retry_after.as_secs() })),
            ok: Some(false),
            error: Some(ProtocolError::new(ErrorCode::Busy)),
        },
        PairingError::WrongConfirm => {
            Message::error_for(msg, now, ProtocolError::new(ErrorCode::Unauthorized))
        }
        PairingError::Protocol(_) => bad_state(msg, now),
        PairingError::Crypto(_) => {
            Message::error_for(msg, now, ProtocolError::new(ErrorCode::Unsupported))
        }
    }
}
