use std::time::Duration;

use futures_util::{SinkExt, StreamExt};
use serde_json::json;
use tokio::net::TcpListener;
use tokio::time::timeout;
use tokio_tungstenite::accept_async;
use tokio_tungstenite::tungstenite::Message as WsMessage;
use zynko_client::{ControlClient, LinkEvent, pair_camera};
use zynko_pairing::{CameraIdentity, CameraPairing, PairingLock, PairingSecrets, Pin, TokenLedger};
use zynko_proto::{
    ErrorCode, LinkConfig, MIN_SUPPORTED_PROTOCOL_VERSION, Message, PROTOCOL_VERSION,
    ProtocolError, unix_time_ms,
};
use zynko_server::PairingService;

struct LegacyPairingService {
    pin: Pin,
    tokens: std::sync::Arc<std::sync::Mutex<TokenLedger>>,
    fingerprint: String,
}

impl PairingService for LegacyPairingService {
    fn new_session(&self) -> CameraPairing {
        CameraPairing::with_lock(
            self.pin.clone(),
            "legacy-camera".to_string(),
            PairingLock::default(),
        )
    }

    fn issue_secrets(&self) -> Result<PairingSecrets, String> {
        let token = self.tokens.lock().unwrap().issue();
        Ok(PairingSecrets {
            token,
            fingerprint: self.fingerprint.clone(),
        })
    }

    fn revoke_token(&self, token: &str) -> Result<(), String> {
        self.tokens.lock().unwrap().revoke(token);
        Ok(())
    }
}

#[tokio::test]
async fn current_client_falls_back_to_previous_protocol_peer() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    let legacy_peer = tokio::spawn(async move {
        let mut attempted_versions = Vec::new();
        for connection_index in 0..2 {
            let (stream, _) = listener.accept().await.unwrap();
            let mut socket = accept_async(stream).await.unwrap();
            let auth: Message = match socket.next().await.unwrap().unwrap() {
                WsMessage::Text(text) => serde_json::from_str(&text).unwrap(),
                frame => panic!("expected auth text frame, got {frame:?}"),
            };
            attempted_versions.push(auth.v);
            assert_eq!(auth.name, "auth");

            if connection_index == 0 {
                assert_eq!(auth.v, PROTOCOL_VERSION);
                let mut rejection = Message::error_for(
                    &auth,
                    unix_time_ms(),
                    ProtocolError::new(ErrorCode::UnsupportedVersion),
                );
                rejection.v = MIN_SUPPORTED_PROTOCOL_VERSION;
                socket
                    .send(WsMessage::Text(rejection.to_string().into()))
                    .await
                    .unwrap();
                let _ = socket.send(WsMessage::Close(None)).await;
                continue;
            }

            assert_eq!(auth.v, MIN_SUPPORTED_PROTOCOL_VERSION);
            socket
                .send(WsMessage::Text(
                    Message::reply_for(&auth, unix_time_ms(), json!({"authorized": true}))
                        .to_string()
                        .into(),
                ))
                .await
                .unwrap();

            for _ in 0..2 {
                let request: Message = match socket.next().await.unwrap().unwrap() {
                    WsMessage::Text(text) => serde_json::from_str(&text).unwrap(),
                    frame => panic!("expected request text frame, got {frame:?}"),
                };
                assert_eq!(request.v, MIN_SUPPORTED_PROTOCOL_VERSION);
                assert_eq!(request.name, "state.get");
                socket
                    .send(WsMessage::Text(
                        Message::reply_for(&request, unix_time_ms(), json!({"legacy": true}))
                            .to_string()
                            .into(),
                    ))
                    .await
                    .unwrap();
            }
        }
        assert_eq!(
            attempted_versions,
            [PROTOCOL_VERSION, MIN_SUPPORTED_PROTOCOL_VERSION]
        );
    });

    let mut client = ControlClient::connect(
        format!("ws://{address}/v1"),
        "pairing-token",
        None,
        LinkConfig {
            heartbeat_interval: Duration::from_secs(5),
            offline_timeout: Duration::from_secs(15),
            request_timeout: Duration::from_secs(3),
            ..LinkConfig::default()
        },
    )
    .await
    .expect("client should retry using the immediately previous protocol version");

    loop {
        let event = timeout(Duration::from_secs(3), client.events().recv())
            .await
            .unwrap()
            .unwrap();
        if matches!(event, LinkEvent::Resync { state } if state["legacy"] == true) {
            break;
        }
    }
    assert_eq!(
        client.request("state.get", json!({})).await.unwrap()["legacy"],
        true
    );
    legacy_peer.await.unwrap();
}

#[tokio::test]
async fn current_pairing_client_falls_back_to_previous_protocol_peer() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    let identity = CameraIdentity::generate("legacy-camera").unwrap();
    let fingerprint = identity.fingerprint().to_string();
    let service = std::sync::Arc::new(LegacyPairingService {
        pin: Pin::parse("123456").unwrap(),
        tokens: std::sync::Arc::new(std::sync::Mutex::new(TokenLedger::new())),
        fingerprint: fingerprint.clone(),
    });
    let legacy_peer = tokio::spawn(async move {
        let (stream, _) = listener.accept().await.unwrap();
        let mut first = accept_async(stream).await.unwrap();
        let rejected: Message = match first.next().await.unwrap().unwrap() {
            WsMessage::Text(text) => serde_json::from_str(&text).unwrap(),
            frame => panic!("expected pairing hello frame, got {frame:?}"),
        };
        assert_eq!(rejected.v, PROTOCOL_VERSION);
        let mut rejection = Message::error_for(
            &rejected,
            unix_time_ms(),
            ProtocolError::new(ErrorCode::UnsupportedVersion),
        );
        rejection.v = MIN_SUPPORTED_PROTOCOL_VERSION;
        first
            .send(WsMessage::Text(rejection.to_string().into()))
            .await
            .unwrap();
        let _ = first.send(WsMessage::Close(None)).await;
        drop(first);

        let (stream, _) = listener.accept().await.unwrap();
        let second = accept_async(stream).await.unwrap();
        let (mut tx, mut rx) = second.split();
        zynko_server::pairing::serve_pairing(&mut tx, &mut rx, service)
            .await
            .unwrap();
    });

    let paired = pair_camera(
        &format!("ws://{address}/v1"),
        "current-hub",
        &Pin::parse("123456").unwrap(),
        None,
        &LinkConfig {
            request_timeout: Duration::from_secs(3),
            ..LinkConfig::default()
        },
    )
    .await
    .expect("pairing should retry with the previous protocol version");
    assert_eq!(paired.fingerprint, fingerprint);
    assert_eq!(paired.token.len(), 64);
    legacy_peer.await.unwrap();
}
