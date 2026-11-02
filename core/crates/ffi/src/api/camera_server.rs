use std::collections::HashSet;
use std::net::{IpAddr, Ipv4Addr, UdpSocket};
use std::sync::{Arc, Mutex, OnceLock, RwLock};

use crate::api::discovery::secure_endpoint_qr_uri;
use crate::frb_generated::StreamSink;
use base64::Engine;
use base64::engine::general_purpose::STANDARD as BASE64;
use serde_json::{Value, json};
use tokio::net::TcpListener;
use tokio::sync::{mpsc, oneshot};
use zynko_discovery::{Advertiser, CameraAnnouncement, DeviceIdentity, Platform};
use zynko_pairing::{
    CameraIdentity, CameraPairing, PairingLock, PairingSecrets, Pin, TokenLedger, fingerprint,
};
use zynko_proto::{ErrorCode, LinkConfig, ProtocolError, unix_time_ms};
use zynko_server::{CameraService, EventBus, PairingService, TokenValidator, serve};

/// Public values shown by the phone for manual/QR pairing. The QR URI contains
/// only the endpoint; the PIN is rendered separately and never put in transport.
#[derive(Clone, Debug)]
pub struct CameraServerInfo {
    pub host: String,
    pub port: u16,
    pub pin: String,
    pub qr_uri: String,
    pub secure: bool,
    pub fingerprint: String,
}

struct PhoneCameraService {
    state: RwLock<Value>,
    capabilities: Value,
    health: RwLock<Value>,
    output: RwLock<Value>,
    format: RwLock<Value>,
    lut: RwLock<Value>,
    events: EventBus,
    commands: mpsc::Sender<String>,
    pending_lut_upload: Mutex<Option<String>>,
    tokens: Arc<Mutex<TokenLedger>>,
    issued_tokens: Arc<Mutex<HashSet<String>>>,
}

impl CameraService for PhoneCameraService {
    fn handle_command(&self, name: &str, payload: Option<Value>) -> Result<Value, ProtocolError> {
        let payload = payload.unwrap_or(Value::Null);
        match name {
            "time.sync" => {
                let client_send_ms = payload
                    .get("client_send_ms")
                    .and_then(Value::as_u64)
                    .ok_or_else(|| ProtocolError::new(ErrorCode::BadState))?;
                let server_receive_ms = unix_time_ms();
                let server_send_ms = unix_time_ms();
                Ok(json!({
                    "client_send_ms": client_send_ms,
                    "server_receive_ms": server_receive_ms,
                    "server_send_ms": server_send_ms,
                }))
            }
            "state.get" => Ok(self.state.read().expect("camera state lock").clone()),
            "caps.get" => Ok(self.capabilities.clone()),
            "health.get" => Ok(self.health.read().expect("health lock").clone()),
            "output.get" => Ok(self.output.read().expect("output lock").clone()),
            "format.get" => Ok(self.format.read().expect("format lock").clone()),
            "lut.get" => Ok(self.lut.read().expect("LUT state lock").clone()),
            "lut.upload.begin" => {
                let hash = payload
                    .get("sha256")
                    .and_then(Value::as_str)
                    .filter(|hash| {
                        hash.len() == 64 && hash.bytes().all(|value| value.is_ascii_hexdigit())
                    })
                    .ok_or_else(|| ProtocolError::new(ErrorCode::BadState))?;
                let size = payload
                    .get("size_bytes")
                    .and_then(Value::as_u64)
                    .unwrap_or(0);
                if size == 0 || size > 16 * 1024 * 1024 {
                    return Err(ProtocolError::new(ErrorCode::BadState));
                }
                let mut pending = self.pending_lut_upload.lock().expect("LUT upload lock");
                if pending.is_some() {
                    return Err(ProtocolError::new(ErrorCode::Busy));
                }
                *pending = Some(hash.to_lowercase());
                Ok(json!({"accepted": true, "sha256": hash.to_lowercase()}))
            }
            "camera.unpair" => {
                let issued =
                    std::mem::take(&mut *self.issued_tokens.lock().expect("issued token lock"));
                let mut tokens = self.tokens.lock().expect("token ledger lock");
                for token in issued {
                    tokens.revoke(&token);
                }
                Ok(json!({"tokens_revoked": true}))
            }
            "camera.set" | "camera.lock" | "camera.nudge" | "camera.tally" | "camera.identify"
            | "clock.offset.set" | "output.set" | "format.set" | "profile.apply" | "lut.apply" => {
                let command = json!({"name": name, "payload": payload});
                self.commands
                    .try_send(command.to_string())
                    .map_err(|_| ProtocolError::new(ErrorCode::Busy))?;
                Ok(json!({"accepted": true}))
            }
            other => Err(ProtocolError {
                code: ErrorCode::Unsupported,
                field: Some(other.to_string()),
                min: None,
                max: None,
            }),
        }
    }

    fn handle_binary(&self, data: Vec<u8>) -> Result<Value, ProtocolError> {
        if data.is_empty() || data.len() > 16 * 1024 * 1024 {
            return Err(ProtocolError::new(ErrorCode::BadState));
        }
        let expected = self
            .pending_lut_upload
            .lock()
            .expect("LUT upload lock")
            .take()
            .ok_or_else(|| ProtocolError::new(ErrorCode::BadState))?;
        let actual = fingerprint(&data);
        if actual != expected {
            return Err(ProtocolError::new(ErrorCode::Unauthorized));
        }
        let payload = json!({"sha256": actual, "data_base64": BASE64.encode(&data)});
        self.commands
            .try_send(json!({"name": "lut.install", "payload": payload}).to_string())
            .map_err(|_| ProtocolError::new(ErrorCode::Busy))?;
        Ok(json!({"accepted": true, "sha256": actual}))
    }
}

struct PhoneTokenValidator(Arc<Mutex<TokenLedger>>);

impl TokenValidator for PhoneTokenValidator {
    fn validate(&self, token: &str) -> bool {
        self.0.lock().expect("token ledger lock").is_valid(token)
    }
}

struct PhonePairing {
    pin: Pin,
    camera_id: String,
    fingerprint: String,
    tokens: Arc<Mutex<TokenLedger>>,
    issued_tokens: Arc<Mutex<HashSet<String>>>,
    lock: PairingLock,
}

impl PairingService for PhonePairing {
    fn new_session(&self) -> CameraPairing {
        CameraPairing::with_lock(self.pin.clone(), self.camera_id.clone(), self.lock.clone())
    }

    fn issue_secrets(&self) -> PairingSecrets {
        let token = self.tokens.lock().expect("token ledger lock").issue();
        self.issued_tokens
            .lock()
            .expect("issued token lock")
            .insert(token.clone());
        PairingSecrets {
            token,
            fingerprint: self.fingerprint.clone(),
        }
    }

    fn revoke_token(&self, token: &str) {
        self.tokens.lock().expect("token ledger lock").revoke(token);
        self.issued_tokens
            .lock()
            .expect("issued token lock")
            .remove(token);
    }
}

struct ActiveCameraServer {
    info: CameraServerInfo,
    shutdown: Option<oneshot::Sender<()>>,
    task: tokio::task::JoinHandle<()>,
    _advertiser: Advertiser,
    service: Arc<PhoneCameraService>,
    command_receiver: Option<mpsc::Receiver<String>>,
}

fn active_server() -> &'static tokio::sync::Mutex<Option<ActiveCameraServer>> {
    static SERVER: OnceLock<tokio::sync::Mutex<Option<ActiveCameraServer>>> = OnceLock::new();
    SERVER.get_or_init(|| tokio::sync::Mutex::new(None))
}

/// Start the authenticated mobile camera endpoint and its mDNS advertisement.
pub async fn start_camera_server(
    camera_id: String,
    name: String,
    platform: String,
    model: String,
    capabilities_json: String,
    state_json: String,
    port: u16,
) -> Result<CameraServerInfo, String> {
    stop_camera_server().await?;
    let capabilities: Value = serde_json::from_str(&capabilities_json)
        .map_err(|error| format!("invalid camera capabilities: {error}"))?;
    let state: Value = serde_json::from_str(&state_json)
        .map_err(|error| format!("invalid camera state: {error}"))?;
    if !capabilities.is_object() || !state.is_object() {
        return Err("camera capabilities and state must be JSON objects".to_string());
    }
    let initial_format = capabilities
        .get("formats")
        .and_then(Value::as_array)
        .and_then(|formats| formats.first())
        .cloned()
        .map(|mut format| {
            if let Some(fields) = format.as_object_mut() {
                let current_fps = fields
                    .get("fps")
                    .and_then(Value::as_array)
                    .and_then(|rates| rates.first())
                    .cloned()
                    .unwrap_or(Value::Null);
                fields.insert("fps_current".to_string(), current_fps);
            }
            format
        })
        .unwrap_or_else(|| json!({}));

    let listener = TcpListener::bind((Ipv4Addr::UNSPECIFIED, port))
        .await
        .map_err(|error| format!("camera server bind failed: {error}"))?;
    let bound_port = listener
        .local_addr()
        .map_err(|error| error.to_string())?
        .port();
    let host = local_ipv4()?.to_string();
    let pin = Pin::generate();
    let identity = CameraIdentity::generate(&camera_id).map_err(|error| error.to_string())?;
    let tls = zynko_server::tls::server_config(&identity).map_err(|error| error.to_string())?;
    let tokens = Arc::new(Mutex::new(TokenLedger::new()));
    let (commands, command_receiver) = mpsc::channel(128);
    let (events, _) = EventBus::new();
    let issued_tokens = Arc::new(Mutex::new(HashSet::<String>::new()));
    let service = Arc::new(PhoneCameraService {
        state: RwLock::new(state),
        capabilities: capabilities.clone(),
        health: RwLock::new(json!({
            "battery": {"percent": 100.0, "charging": false},
            "thermal": "nominal",
            "recording": false,
            "uptime_s": 0
        })),
        output: RwLock::new(json!({"ndi": "off", "ndi_hx": "off", "usb_video": "off"})),
        format: RwLock::new(initial_format),
        lut: RwLock::new(json!({"status": "off"})),
        events: events.clone(),
        commands,
        pending_lut_upload: Mutex::new(None),
        tokens: tokens.clone(),
        issued_tokens: issued_tokens.clone(),
    });
    // Pairing shares the server token ledger and lockout state.
    let pairing: Arc<dyn PairingService> = Arc::new(PhonePairing {
        pin: pin.clone(),
        camera_id: camera_id.clone(),
        fingerprint: identity.fingerprint().to_string(),
        tokens: tokens.clone(),
        issued_tokens: issued_tokens.clone(),
        lock: PairingLock::default(),
    });
    let announcements = CameraAnnouncement {
        identity: DeviceIdentity {
            id: camera_id.clone(),
            name: name.clone(),
        },
        platform: match platform.to_lowercase().as_str() {
            "ios" => Platform::Ios,
            _ => Platform::Android,
        },
        model,
        caps: capabilities
            .get("outputs")
            .and_then(Value::as_object)
            .map(|outputs| {
                outputs
                    .iter()
                    .filter_map(|(key, value)| {
                        value.as_bool().filter(|on| *on).map(|_| key.clone())
                    })
                    .collect()
            })
            .unwrap_or_default(),
        ndi_name: name.clone(),
        paired: false,
        secure: true,
        fingerprint: Some(identity.fingerprint().to_string()),
    };
    let advertiser = Advertiser::advertise_camera(&announcements, bound_port)
        .map_err(|error| format!("camera mDNS advertisement failed: {error}"))?;
    let fingerprint = identity.fingerprint().to_string();
    let info = CameraServerInfo {
        host: host.clone(),
        port: bound_port,
        pin: pin.to_string(),
        qr_uri: secure_endpoint_qr_uri(host, bound_port, fingerprint.clone()),
        secure: true,
        fingerprint,
    };
    let (shutdown, shutdown_rx) = oneshot::channel();
    let server_service = service.clone();
    let task = tokio::spawn(async move {
        let _ = serve(
            listener,
            server_service,
            Arc::new(PhoneTokenValidator(tokens)),
            events,
            LinkConfig::default(),
            Some(tls),
            Some(pairing),
            async move {
                let _ = shutdown_rx.await;
            },
        )
        .await;
    });
    *active_server().lock().await = Some(ActiveCameraServer {
        info: info.clone(),
        shutdown: Some(shutdown),
        task,
        _advertiser: advertiser,
        service,
        command_receiver: Some(command_receiver),
    });
    Ok(info)
}

pub async fn stop_camera_server() -> Result<(), String> {
    if let Some(mut active) = active_server().lock().await.take() {
        if let Some(shutdown) = active.shutdown.take() {
            let _ = shutdown.send(());
        }
        active.task.abort();
        let _ = active.task.await;
    }
    Ok(())
}

pub async fn camera_server_info() -> Option<CameraServerInfo> {
    active_server()
        .lock()
        .await
        .as_ref()
        .map(|active| active.info.clone())
}

/// Stream remote commands to the Flutter camera adapter for native application.
pub async fn subscribe_remote_camera_commands(sink: StreamSink<String>) -> Result<(), String> {
    let mut receiver = active_server()
        .lock()
        .await
        .as_mut()
        .ok_or("camera server is not running")?
        .command_receiver
        .take()
        .ok_or("remote command stream is already subscribed")?;
    tokio::spawn(async move {
        while let Some(command) = receiver.recv().await {
            if sink.add(command).is_err() {
                break;
            }
        }
    });
    Ok(())
}

/// Publish the actual state after native controls have completed.
pub async fn publish_camera_server_state(state_json: String) -> Result<(), String> {
    let state: Value = serde_json::from_str(&state_json).map_err(|error| error.to_string())?;
    let server = active_server().lock().await;
    let active = server.as_ref().ok_or("camera server is not running")?;
    *active.service.state.write().expect("camera state lock") = state.clone();
    active.service.events.emit(
        "state.changed",
        json!({"writer": "phone", "changed": state}),
    );
    Ok(())
}

pub async fn publish_camera_server_health(health_json: String) -> Result<(), String> {
    let health: Value = serde_json::from_str(&health_json).map_err(|error| error.to_string())?;
    let server = active_server().lock().await;
    let active = server.as_ref().ok_or("camera server is not running")?;
    *active.service.health.write().expect("health lock") = health.clone();
    active.service.events.emit("health.changed", health);
    Ok(())
}

pub async fn publish_camera_server_output(output_json: String) -> Result<(), String> {
    let output: Value = serde_json::from_str(&output_json).map_err(|error| error.to_string())?;
    let server = active_server().lock().await;
    let active = server.as_ref().ok_or("camera server is not running")?;
    *active.service.output.write().expect("output lock") = output.clone();
    active.service.events.emit("output.changed", output);
    Ok(())
}

pub async fn publish_camera_server_format(format_json: String) -> Result<(), String> {
    let format: Value = serde_json::from_str(&format_json).map_err(|error| error.to_string())?;
    let server = active_server().lock().await;
    let active = server.as_ref().ok_or("camera server is not running")?;
    *active.service.format.write().expect("format lock") = format.clone();
    active.service.events.emit("format.changed", format);
    Ok(())
}

pub async fn publish_camera_server_lut_status(lut_json: String) -> Result<(), String> {
    let lut: Value = serde_json::from_str(&lut_json).map_err(|error| error.to_string())?;
    let server = active_server().lock().await;
    let active = server.as_ref().ok_or("camera server is not running")?;
    *active.service.lut.write().expect("LUT state lock") = lut.clone();
    let event_name = if lut.get("status").and_then(Value::as_str) == Some("error") {
        "lut.error"
    } else {
        "lut.changed"
    };
    active.service.events.emit(event_name, lut);
    Ok(())
}

fn local_ipv4() -> Result<Ipv4Addr, String> {
    let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).map_err(|error| error.to_string())?;
    socket
        .connect((Ipv4Addr::new(192, 0, 2, 1), 80))
        .map_err(|error| error.to_string())?;
    match socket.local_addr().map_err(|error| error.to_string())?.ip() {
        IpAddr::V4(address) if !address.is_loopback() => Ok(address),
        _ => Err("no non-loopback IPv4 interface is available".to_string()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn secure_phone_server_pairs_accepts_commands_and_resyncs_actual_state() {
        let capabilities = json!({
            "lenses": [{"id": "back-wide", "facing": "back", "zoom": [1.0, 5.0]}],
            "iso": [50.0, 3200.0],
            "shutter_us": [100.0, 1000000.0],
            "ev": [-3.0, 3.0, 0.33],
            "wb_kelvin": [2500.0, 10000.0],
            "manual_focus": true,
            "formats": [{"w": 1920, "h": 1080, "fps": [24.0, 30.0]}],
            "outputs": {"ndi": false, "ndi_hx": false, "usb_video": false}
        });
        let state = json!({
            "lens": "back-wide", "zoom": 1.0, "focus_mode": "auto", "focus_pos": 0.0,
            "exposure_mode": "auto", "iso": 100.0, "shutter_us": 10000.0,
            "ev": 0.0, "wb_mode": "auto", "wb_kelvin": 5600.0, "tint": 0.0,
            "exposure_locked": false, "focus_locked": false, "wb_locked": false, "tally": "off"
        });
        let info = start_camera_server(
            "camera-test-42".to_string(),
            "Test Phone".to_string(),
            "android".to_string(),
            "Test Device".to_string(),
            capabilities.to_string(),
            state.to_string(),
            0,
        )
        .await
        .expect("secure camera endpoint starts");
        assert!(info.secure);
        assert_eq!(info.fingerprint.len(), 64);
        assert!(info.qr_uri.contains(&info.fingerprint));
        assert!(!info.qr_uri.contains(&info.pin));

        let mut commands = active_server()
            .lock()
            .await
            .as_mut()
            .expect("server remains running")
            .command_receiver
            .take()
            .expect("remote queue receiver is available");
        let url = format!("wss://{}:{}/v1", info.host, info.port);
        let paired = crate::api::pairing::pair_camera(
            url.clone(),
            "hub-test".to_string(),
            info.pin.clone(),
            Some(info.fingerprint.clone()),
        )
        .await
        .expect("PIN PAKE succeeds over pinned TLS");
        let handle =
            crate::api::client::connect_camera(url, paired.token, Some(paired.fingerprint))
                .await
                .expect("authenticated camera session opens");

        let capabilities_reply =
            crate::api::client::camera_request(handle, "caps.get".to_string(), "{}".to_string())
                .await
                .unwrap();
        assert!(capabilities_reply.contains("back-wide"));

        let set_reply = crate::api::client::camera_request(
            handle,
            "camera.set".to_string(),
            "{\"iso\":800}".to_string(),
        )
        .await
        .unwrap();
        assert!(set_reply.contains("accepted"));
        let command = commands.recv().await.unwrap();
        assert!(command.contains("camera.set"));

        let actual = json!({"lens":"back-wide","zoom":1.0,"focus_mode":"auto","focus_pos":0.0,"exposure_mode":"manual","iso":640.0,"shutter_us":10000.0,"ev":0.0,"wb_mode":"auto","wb_kelvin":5600.0,"tint":0.0,"exposure_locked":false,"focus_locked":false,"wb_locked":false,"tally":"off"});
        publish_camera_server_state(actual.to_string())
            .await
            .expect("native actual state publishes");
        let state_reply =
            crate::api::client::camera_request(handle, "state.get".to_string(), "{}".to_string())
                .await
                .unwrap();
        assert!(state_reply.contains("640.0"));

        let format_reply = crate::api::client::camera_request(
            handle,
            "format.set".to_string(),
            "{\"w\":1920,\"h\":1080,\"fps\":30}".to_string(),
        )
        .await
        .unwrap();
        assert!(format_reply.contains("accepted"));
        assert!(commands.recv().await.unwrap().contains("format.set"));
        publish_camera_server_format("{\"w\":1920,\"h\":1080,\"fps_current\":30}".to_string())
            .await
            .unwrap();
        let format_state =
            crate::api::client::camera_request(handle, "format.get".to_string(), "{}".to_string())
                .await
                .unwrap();
        assert!(format_state.contains("fps_current"));

        let lut_bytes = b"LUT_3D_SIZE 17\ncontent-addressed test asset".to_vec();
        let lut_hash = fingerprint(&lut_bytes);
        let begin_reply = crate::api::client::camera_request(
            handle,
            "lut.upload.begin".to_string(),
            json!({"sha256": lut_hash, "size_bytes": lut_bytes.len()}).to_string(),
        )
        .await
        .unwrap();
        assert!(begin_reply.contains("accepted"));
        crate::api::client::send_camera_binary(handle, lut_bytes.clone())
            .await
            .unwrap();
        let install = serde_json::from_str::<Value>(&commands.recv().await.unwrap()).unwrap();
        assert_eq!(install["name"], "lut.install");
        assert_eq!(install["payload"]["sha256"], lut_hash);
        assert_eq!(
            BASE64
                .decode(install["payload"]["data_base64"].as_str().unwrap())
                .unwrap(),
            lut_bytes
        );
        let lut_apply = crate::api::client::camera_request(
            handle,
            "lut.apply".to_string(),
            json!({"sha256": lut_hash, "enabled": true, "intensity": 0.75}).to_string(),
        )
        .await
        .unwrap();
        assert!(lut_apply.contains("accepted"));
        assert!(commands.recv().await.unwrap().contains("lut.apply"));
        publish_camera_server_lut_status(
            json!({"status":"applied", "sha256":lut_hash, "enabled":true, "intensity":0.75})
                .to_string(),
        )
        .await
        .unwrap();
        let lut_state =
            crate::api::client::camera_request(handle, "lut.get".to_string(), "{}".to_string())
                .await
                .unwrap();
        assert!(lut_state.contains(&lut_hash));

        crate::api::client::disconnect_camera(handle).await.unwrap();
        stop_camera_server().await.unwrap();
    }
}
