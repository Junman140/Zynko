use std::fs::{self, OpenOptions};
use std::io::Write;
use std::net::{IpAddr, Ipv4Addr, UdpSocket};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock, RwLock};

use crate::api::discovery::secure_endpoint_qr_uri;
use crate::api::token_store::{
    load_token_ledger, owner_file_path, persist_token_ledger, token_ledger_path,
};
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
    token_store_path: PathBuf,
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
                let mut tokens = self.tokens.lock().expect("token ledger lock");
                let mut candidate = tokens.clone();
                candidate.clear();
                persist_token_ledger(&self.token_store_path, &candidate)
                    .map_err(|_| ProtocolError::new(ErrorCode::BadState))?;
                *tokens = candidate;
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
    token_store_path: PathBuf,
    lock: PairingLock,
}

impl PairingService for PhonePairing {
    fn new_session(&self) -> CameraPairing {
        CameraPairing::with_lock(self.pin.clone(), self.camera_id.clone(), self.lock.clone())
    }

    fn issue_secrets(&self) -> Result<PairingSecrets, String> {
        let mut tokens = self.tokens.lock().expect("token ledger lock");
        let mut candidate = tokens.clone();
        let token = candidate.issue();
        persist_token_ledger(&self.token_store_path, &candidate)?;
        *tokens = candidate;
        Ok(PairingSecrets {
            token,
            fingerprint: self.fingerprint.clone(),
        })
    }

    fn revoke_token(&self, token: &str) -> Result<(), String> {
        let mut tokens = self.tokens.lock().expect("token ledger lock");
        let mut candidate = tokens.clone();
        candidate.revoke(token);
        persist_token_ledger(&self.token_store_path, &candidate)?;
        *tokens = candidate;
        Ok(())
    }
}

const CAMERA_IDENTITY_MAGIC: &[u8] = b"ZYNKO-CAMERA-ID-1\n";

fn stable_camera_identity(camera_id: &str) -> Result<CameraIdentity, String> {
    let path = owner_file_path("camera-identity", camera_id, "bin")?;
    if let Some(identity) = camera_identity_from_file(&path)? {
        return Ok(identity);
    }
    let identity = CameraIdentity::generate(camera_id).map_err(|error| error.to_string())?;
    persist_camera_identity(&path, &identity)?;
    Ok(identity)
}

fn camera_identity_from_file(path: &Path) -> Result<Option<CameraIdentity>, String> {
    let bytes = match fs::read(path) {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(format!("Camera identity read failed: {error}")),
    };
    if !bytes.starts_with(CAMERA_IDENTITY_MAGIC) {
        return Err("Stored camera identity has an unsupported format".to_string());
    }
    let mut cursor = CAMERA_IDENTITY_MAGIC.len();
    let cert_len = read_identity_length(&bytes, &mut cursor)?;
    let key_len = read_identity_length(&bytes, &mut cursor)?;
    let cert_end = cursor
        .checked_add(cert_len)
        .ok_or_else(|| "Stored camera certificate length overflow".to_string())?;
    let key_end = cert_end
        .checked_add(key_len)
        .ok_or_else(|| "Stored camera key length overflow".to_string())?;
    if key_end != bytes.len() || cert_len == 0 || key_len == 0 {
        return Err("Stored camera identity is malformed".to_string());
    }
    let cert = bytes[cursor..cert_end].to_vec();
    let key = String::from_utf8(bytes[cert_end..key_end].to_vec())
        .map_err(|error| format!("Stored camera key is not UTF-8: {error}"))?;
    CameraIdentity::from_certificate_and_key_pem(cert, key)
        .map(Some)
        .map_err(|error| error.to_string())
}

fn read_identity_length(bytes: &[u8], cursor: &mut usize) -> Result<usize, String> {
    let end = cursor
        .checked_add(4)
        .ok_or_else(|| "Stored camera identity length overflow".to_string())?;
    let raw = bytes
        .get(*cursor..end)
        .ok_or_else(|| "Stored camera identity is truncated".to_string())?;
    *cursor = end;
    Ok(u32::from_le_bytes(raw.try_into().expect("four byte length")) as usize)
}

fn persist_camera_identity(path: &Path, identity: &CameraIdentity) -> Result<(), String> {
    let parent = path
        .parent()
        .ok_or_else(|| "Camera identity path has no parent directory".to_string())?;
    fs::create_dir_all(parent).map_err(|error| format!("Camera identity directory: {error}"))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(parent, fs::Permissions::from_mode(0o700))
            .map_err(|error| format!("Camera identity directory permissions: {error}"))?;
    }

    let cert = identity.cert_der();
    let key = identity.key_pem().as_bytes();
    let cert_len = u32::try_from(cert.len())
        .map_err(|_| "Camera certificate is too large to persist".to_string())?;
    let key_len = u32::try_from(key.len())
        .map_err(|_| "Camera private key is too large to persist".to_string())?;
    let mut bytes = Vec::with_capacity(CAMERA_IDENTITY_MAGIC.len() + 8 + cert.len() + key.len());
    bytes.extend_from_slice(CAMERA_IDENTITY_MAGIC);
    bytes.extend_from_slice(&cert_len.to_le_bytes());
    bytes.extend_from_slice(&key_len.to_le_bytes());
    bytes.extend_from_slice(cert);
    bytes.extend_from_slice(key);

    let temporary = path.with_extension(format!("{}.tmp", std::process::id()));
    let mut file = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .open(&temporary)
        .map_err(|error| format!("Camera identity create failed: {error}"))?;
    file.write_all(&bytes)
        .map_err(|error| format!("Camera identity write failed: {error}"))?;
    file.sync_all()
        .map_err(|error| format!("Camera identity flush failed: {error}"))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&temporary, fs::Permissions::from_mode(0o600))
            .map_err(|error| format!("Camera identity file permissions: {error}"))?;
    }
    #[cfg(windows)]
    if path.exists() {
        fs::remove_file(path)
            .map_err(|error| format!("Camera identity replacement preparation failed: {error}"))?;
    }
    fs::rename(&temporary, path).map_err(|error| format!("Camera identity replace failed: {error}"))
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
    let identity = stable_camera_identity(&camera_id)?;
    let tls = zynko_server::tls::server_config(&identity).map_err(|error| error.to_string())?;
    let token_store_path = token_ledger_path("camera", &camera_id)?;
    let tokens = Arc::new(Mutex::new(load_token_ledger(&token_store_path)?));
    let (commands, command_receiver) = mpsc::channel(128);
    let (events, _) = EventBus::new();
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
        token_store_path: token_store_path.clone(),
    });
    // Pairing shares the server token ledger and lockout state.
    let pairing: Arc<dyn PairingService> = Arc::new(PhonePairing {
        pin: pin.clone(),
        camera_id: camera_id.clone(),
        fingerprint: identity.fingerprint().to_string(),
        tokens: tokens.clone(),
        token_store_path,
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

    struct TestFileCleanup(Vec<PathBuf>);

    impl Drop for TestFileCleanup {
        fn drop(&mut self) {
            for path in &self.0 {
                let _ = fs::remove_file(path);
            }
        }
    }

    #[test]
    fn camera_identity_survives_server_reconstruction() {
        let directory = std::env::temp_dir().join(format!(
            "zynko-camera-identity-test-{}-{}",
            std::process::id(),
            fingerprint(format!("{:?}", std::thread::current().id()).as_bytes())
        ));
        let path = directory.join("identity.bin");
        let _ = fs::remove_dir_all(&directory);

        let first = CameraIdentity::generate("restart-camera").unwrap();
        persist_camera_identity(&path, &first).unwrap();
        let restored = camera_identity_from_file(&path).unwrap().unwrap();
        assert_eq!(first.fingerprint(), restored.fingerprint());
        assert_eq!(first.cert_der(), restored.cert_der());

        fs::remove_dir_all(directory).unwrap();
    }

    #[test]
    fn camera_pairing_ledger_restores_and_revokes_tokens_across_instances() {
        let directory = std::env::temp_dir().join(format!(
            "zynko-camera-ledger-test-{}-{}",
            std::process::id(),
            fingerprint(format!("{:?}", std::thread::current().id()).as_bytes())
        ));
        let path = directory.join("ledger.json");
        let _ = fs::remove_dir_all(&directory);
        let tokens = Arc::new(Mutex::new(TokenLedger::new()));
        let pairing = PhonePairing {
            pin: Pin::parse("123456").unwrap(),
            camera_id: "restart-camera".to_string(),
            fingerprint: "camera-fingerprint".to_string(),
            tokens: tokens.clone(),
            token_store_path: path.clone(),
            lock: PairingLock::default(),
        };

        let issued = pairing.issue_secrets().unwrap();
        drop(pairing);
        let restored = Arc::new(Mutex::new(load_token_ledger(&path).unwrap()));
        assert!(restored.lock().unwrap().is_valid(&issued.token));
        let pairing = PhonePairing {
            pin: Pin::parse("123456").unwrap(),
            camera_id: "restart-camera".to_string(),
            fingerprint: "camera-fingerprint".to_string(),
            tokens: restored.clone(),
            token_store_path: path.clone(),
            lock: PairingLock::default(),
        };
        pairing.revoke_token(&issued.token).unwrap();
        assert!(!load_token_ledger(&path).unwrap().is_valid(&issued.token));

        fs::remove_dir_all(directory).unwrap();
    }

    #[tokio::test]
    async fn secure_phone_server_pairs_accepts_commands_and_resyncs_actual_state() {
        let test_suffix = fingerprint(format!("{:?}", std::thread::current().id()).as_bytes());
        let camera_id = format!("camera-test-{}-{}", std::process::id(), &test_suffix[..8]);
        let _cleanup = TestFileCleanup(vec![
            token_ledger_path("camera", &camera_id).unwrap(),
            owner_file_path("camera-identity", &camera_id, "bin").unwrap(),
        ]);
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
            camera_id.clone(),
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
        let handle = crate::api::client::connect_camera(
            url,
            paired.token.clone(),
            Some(paired.fingerprint.clone()),
        )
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

        let restarted = start_camera_server(
            camera_id.clone(),
            "Test Phone".to_string(),
            "android".to_string(),
            "Test Device".to_string(),
            capabilities.to_string(),
            state.to_string(),
            0,
        )
        .await
        .expect("camera endpoint restarts with its saved identity and token ledger");
        assert_eq!(restarted.fingerprint, info.fingerprint);
        let restored_handle = crate::api::client::connect_camera(
            format!("wss://{}:{}/v1", restarted.host, restarted.port),
            paired.token.clone(),
            Some(restarted.fingerprint),
        )
        .await
        .expect("the pre-restart pairing token remains valid after restart");
        let unpair_reply = crate::api::client::camera_request(
            restored_handle,
            "camera.unpair".to_string(),
            "{}".to_string(),
        )
        .await
        .unwrap();
        assert!(unpair_reply.contains("tokens_revoked"));
        crate::api::client::disconnect_camera(restored_handle)
            .await
            .unwrap();
        stop_camera_server().await.unwrap();

        let after_unpair = start_camera_server(
            camera_id,
            "Test Phone".to_string(),
            "android".to_string(),
            "Test Device".to_string(),
            capabilities.to_string(),
            state.to_string(),
            0,
        )
        .await
        .expect("camera endpoint restarts after unpair");
        let old_token = crate::api::client::connect_camera(
            format!("wss://{}:{}/v1", after_unpair.host, after_unpair.port),
            paired.token,
            Some(after_unpair.fingerprint),
        )
        .await;
        assert!(old_token.is_err(), "unpair revocation must survive restart");
        stop_camera_server().await.unwrap();
    }
}
