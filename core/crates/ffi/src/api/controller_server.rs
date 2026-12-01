use std::collections::{HashMap, HashSet};
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::net::{IpAddr, Ipv4Addr, UdpSocket};
use std::path::PathBuf;
use std::sync::{Arc, Mutex, OnceLock, RwLock};

use crate::api::token_store::{load_token_ledger, persist_token_ledger, token_ledger_path};
use crate::frb_generated::StreamSink;
use serde_json::{Value, json};
use tokio::net::TcpListener;
use tokio::sync::{mpsc, oneshot};
use zynko_discovery::{Advertiser, DeviceIdentity, HubAnnouncement};
use zynko_pairing::{
    CameraIdentity, CameraPairing, PairingLock, PairingSecrets, Pin, TokenLedger, fingerprint,
};
use zynko_proto::{ErrorCode, LinkConfig, ProtocolError};
use zynko_server::{CameraService, EventBus, PairingService, TokenValidator, serve};

/// Secure local endpoint for phone controllers to pair with the Hub.
#[derive(Clone, Debug)]
pub struct ControllerServerInfo {
    pub host: String,
    pub port: u16,
    pub pin: String,
    pub qr_uri: String,
    pub fingerprint: String,
}

struct ControllerTokenLedger {
    ledger: TokenLedger,
    principals: HashMap<String, String>,
    path: PathBuf,
}

impl ControllerTokenLedger {
    fn load(path: PathBuf) -> Result<Self, String> {
        let ledger = load_token_ledger(&path)?;
        Ok(Self {
            ledger,
            principals: HashMap::new(),
            path,
        })
    }

    fn issue(&mut self) -> Result<String, String> {
        let token = self.ledger.issue();
        if let Err(error) = persist_token_ledger(&self.path, &self.ledger) {
            self.ledger.revoke(&token);
            return Err(error);
        }
        let controller_id = format!("controller-{}", &token[..8]);
        self.principals.insert(token.clone(), controller_id);
        Ok(token)
    }

    fn principal(&self, token: &str) -> Option<&str> {
        self.principals.get(token).map(String::as_str)
    }

    fn revoke(&mut self, token: &str) -> Result<(), String> {
        let mut candidate = self.ledger.clone();
        candidate.revoke(token);
        persist_token_ledger(&self.path, &candidate)?;
        self.ledger = candidate;
        self.principals.remove(token);
        Ok(())
    }

    fn validate_and_register(&mut self, token: &str) -> bool {
        if !self.ledger.is_valid(token) {
            return false;
        }
        self.principals
            .entry(token.to_string())
            .or_insert_with(|| format!("controller-{}", &token[..8]));
        true
    }
}

struct ControllerTokenValidator(Arc<Mutex<ControllerTokenLedger>>);

impl TokenValidator for ControllerTokenValidator {
    fn validate(&self, token: &str) -> bool {
        self.0
            .lock()
            .map(|mut tokens| tokens.validate_and_register(token))
            .unwrap_or(false)
    }
}

struct HubControllerPairing {
    pin: Pin,
    hub_id: String,
    fingerprint: String,
    tokens: Arc<Mutex<ControllerTokenLedger>>,
    lock: PairingLock,
}

impl PairingService for HubControllerPairing {
    fn new_session(&self) -> CameraPairing {
        CameraPairing::with_lock(self.pin.clone(), self.hub_id.clone(), self.lock.clone())
    }

    fn issue_secrets(&self) -> Result<PairingSecrets, String> {
        let token = self
            .tokens
            .lock()
            .expect("controller token ledger lock")
            .issue()?;
        Ok(PairingSecrets {
            token,
            fingerprint: self.fingerprint.clone(),
        })
    }

    fn revoke_token(&self, token: &str) -> Result<(), String> {
        self.tokens
            .lock()
            .expect("controller token ledger lock")
            .revoke(token)
    }
}

struct HubControllerService {
    switcher_state: RwLock<Value>,
    events: EventBus,
    commands: mpsc::Sender<String>,
    tokens: Arc<Mutex<ControllerTokenLedger>>,
    thumbnail_subscriptions: Mutex<HashSet<String>>,
}

impl HubControllerService {
    fn controller_id(&self, token: &str) -> Result<String, ProtocolError> {
        self.tokens
            .lock()
            .map_err(|_| ProtocolError::new(ErrorCode::BadState))?
            .principal(token)
            .map(str::to_string)
            .ok_or_else(|| ProtocolError::new(ErrorCode::Unauthorized))
    }

    fn forward(
        &self,
        controller_id: &str,
        name: &str,
        payload: Value,
    ) -> Result<Value, ProtocolError> {
        self.commands
            .try_send(
                json!({
                    "controllerId": controller_id,
                    "name": name,
                    "payload": payload,
                })
                .to_string(),
            )
            .map_err(|_| ProtocolError::new(ErrorCode::Busy))?;
        Ok(json!({"accepted": true}))
    }

    fn set_thumbnail_subscription(&self, controller_id: &str, subscribed: bool) {
        if let Ok(mut subscriptions) = self.thumbnail_subscriptions.lock() {
            if subscribed {
                subscriptions.insert(controller_id.to_string());
            } else {
                subscriptions.remove(controller_id);
            }
        }
    }

    fn emit_thumbnail(
        &self,
        input_id: &str,
        width: u32,
        height: u32,
        jpeg: Vec<u8>,
    ) -> Result<u32, String> {
        if jpeg.is_empty() || jpeg.len() > 15 * 1024 {
            return Err("Controller thumbnail must be 1–15360 bytes".to_string());
        }
        if width == 0 || width > 320 || height == 0 || height > 180 {
            return Err("Controller thumbnail dimensions exceed 320×180".to_string());
        }
        let subscriptions = self
            .thumbnail_subscriptions
            .lock()
            .map_err(|_| "Thumbnail subscription state is poisoned".to_string())?
            .clone();
        if subscriptions.is_empty() {
            return Ok(0);
        }
        let recipients = self
            .tokens
            .lock()
            .map_err(|_| "Controller token state is poisoned".to_string())?
            .principals
            .iter()
            .filter(|(_, controller_id)| subscriptions.contains(*controller_id))
            .map(|(token, _)| token.clone())
            .collect::<Vec<_>>();
        if recipients.is_empty() {
            return Ok(0);
        }
        let header = serde_json::to_vec(&json!({
            "type": "thumbnail",
            "inputId": input_id,
            "width": width,
            "height": height,
            "format": "jpeg",
        }))
        .map_err(|error| error.to_string())?;
        let header_len = u16::try_from(header.len())
            .map_err(|_| "Controller thumbnail header is too large".to_string())?;
        let mut frame = Vec::with_capacity(2 + header.len() + jpeg.len());
        frame.extend_from_slice(&header_len.to_le_bytes());
        frame.extend_from_slice(&header);
        frame.extend_from_slice(&jpeg);
        for token in &recipients {
            self.events.emit_binary_to(token, frame.clone());
        }
        Ok(recipients.len() as u32)
    }
}

impl CameraService for HubControllerService {
    fn handle_command(&self, _name: &str, _payload: Option<Value>) -> Result<Value, ProtocolError> {
        Err(ProtocolError::new(ErrorCode::Unauthorized))
    }

    fn handle_authenticated_command(
        &self,
        token: &str,
        name: &str,
        payload: Option<Value>,
    ) -> Result<Value, ProtocolError> {
        let controller_id = self.controller_id(token)?;
        let payload = payload.unwrap_or(Value::Null);
        match name {
            "state.get" | "controller.state.get" => self
                .switcher_state
                .read()
                .map(|state| state.clone())
                .map_err(|_| ProtocolError::new(ErrorCode::BadState)),
            "controller.rights.request" => {
                let state = self
                    .switcher_state
                    .read()
                    .map_err(|_| ProtocolError::new(ErrorCode::BadState))?;
                if state
                    .get("controllerSwitchLockout")
                    .and_then(Value::as_bool)
                    .unwrap_or(false)
                    || state
                        .get("controllerReadOnlyMode")
                        .and_then(Value::as_bool)
                        .unwrap_or(false)
                {
                    return Err(ProtocolError::new(ErrorCode::Unauthorized));
                }
                self.forward(&controller_id, name, payload)
            }
            "controller.rights.release" => {
                let state = self
                    .switcher_state
                    .read()
                    .map_err(|_| ProtocolError::new(ErrorCode::BadState))?;
                if state.get("switcherControllerId").and_then(Value::as_str)
                    != Some(controller_id.as_str())
                {
                    return Err(ProtocolError::new(ErrorCode::Unauthorized));
                }
                self.forward(&controller_id, name, payload)
            }
            "controller.thumbnails.subscribe" => {
                self.set_thumbnail_subscription(&controller_id, true);
                Ok(json!({"subscribed": true}))
            }
            "controller.thumbnails.unsubscribe" => {
                self.set_thumbnail_subscription(&controller_id, false);
                Ok(json!({"subscribed": false}))
            }
            "controller.unpair" => {
                let state = self
                    .switcher_state
                    .read()
                    .map_err(|_| ProtocolError::new(ErrorCode::BadState))?;
                let release_rights = state.get("switcherControllerId").and_then(Value::as_str)
                    == Some(controller_id.as_str());
                let cancel_request = state
                    .get("pendingSwitcherControllerId")
                    .and_then(Value::as_str)
                    == Some(controller_id.as_str());
                drop(state);
                self.tokens
                    .lock()
                    .map_err(|_| ProtocolError::new(ErrorCode::BadState))?
                    .revoke(token)
                    .map_err(|_| ProtocolError::new(ErrorCode::BadState))?;
                self.set_thumbnail_subscription(&controller_id, false);
                if release_rights {
                    let _ = self.forward(&controller_id, "controller.rights.release", Value::Null);
                } else if cancel_request {
                    let _ = self.forward(&controller_id, "controller.rights.cancel", Value::Null);
                }
                Ok(json!({"revoked": true}))
            }
            "controller.switch" => {
                let state = self
                    .switcher_state
                    .read()
                    .map_err(|_| ProtocolError::new(ErrorCode::BadState))?;
                if state
                    .get("controllerSwitchLockout")
                    .and_then(Value::as_bool)
                    .unwrap_or(false)
                    || state
                        .get("controllerReadOnlyMode")
                        .and_then(Value::as_bool)
                        .unwrap_or(false)
                    || state.get("switcherControllerId").and_then(Value::as_str)
                        != Some(controller_id.as_str())
                {
                    return Err(ProtocolError::new(ErrorCode::Unauthorized));
                }
                let action = payload
                    .get("action")
                    .and_then(Value::as_str)
                    .ok_or_else(|| ProtocolError::new(ErrorCode::BadState))?;
                if !matches!(
                    action,
                    "select_program" | "select_preview" | "cut" | "mix" | "fade"
                ) {
                    return Err(ProtocolError::new(ErrorCode::Unsupported));
                }
                self.forward(&controller_id, name, payload)
            }
            _ => Err(ProtocolError {
                code: ErrorCode::Unsupported,
                field: Some(name.to_string()),
                min: None,
                max: None,
            }),
        }
    }
}

struct ActiveControllerServer {
    info: ControllerServerInfo,
    shutdown: Option<oneshot::Sender<()>>,
    task: tokio::task::JoinHandle<()>,
    _advertiser: Advertiser,
    service: Arc<HubControllerService>,
    events: EventBus,
    command_receiver: Option<mpsc::Receiver<String>>,
}

const HUB_IDENTITY_MAGIC: &[u8] = b"ZYNKO-HUB-ID-1\n";

fn hub_identity_path(hub_id: &str) -> Result<PathBuf, String> {
    let base = if let Some(value) = std::env::var_os("LOCALAPPDATA") {
        PathBuf::from(value).join("Zynko")
    } else if cfg!(target_os = "macos") {
        PathBuf::from(
            std::env::var_os("HOME").ok_or("HOME is unavailable for storing the Hub identity")?,
        )
        .join("Library")
        .join("Application Support")
        .join("Zynko")
    } else if let Some(value) = std::env::var_os("XDG_DATA_HOME") {
        PathBuf::from(value).join("zynko")
    } else {
        PathBuf::from(
            std::env::var_os("HOME").ok_or("HOME is unavailable for storing the Hub identity")?,
        )
        .join(".local")
        .join("share")
        .join("zynko")
    };
    Ok(base
        .join("controller-identities")
        .join(format!("{}.bin", fingerprint(hub_id.as_bytes()))))
}

fn identity_from_file(path: &PathBuf) -> Result<Option<CameraIdentity>, String> {
    let bytes = match fs::read(path) {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(format!("Hub identity read failed: {error}")),
    };
    if !bytes.starts_with(HUB_IDENTITY_MAGIC) {
        return Err("Stored Hub identity has an unsupported format".to_string());
    }
    let mut cursor = HUB_IDENTITY_MAGIC.len();
    let read_length = |bytes: &[u8], cursor: &mut usize| -> Result<usize, String> {
        let end = cursor
            .checked_add(4)
            .ok_or_else(|| "Stored Hub identity length overflow".to_string())?;
        let raw = bytes
            .get(*cursor..end)
            .ok_or_else(|| "Stored Hub identity is truncated".to_string())?;
        *cursor = end;
        Ok(u32::from_le_bytes(raw.try_into().expect("four byte length")) as usize)
    };
    let cert_len = read_length(&bytes, &mut cursor)?;
    let key_len = read_length(&bytes, &mut cursor)?;
    let cert_end = cursor
        .checked_add(cert_len)
        .ok_or_else(|| "Stored Hub certificate length overflow".to_string())?;
    let key_end = cert_end
        .checked_add(key_len)
        .ok_or_else(|| "Stored Hub key length overflow".to_string())?;
    if key_end != bytes.len() || cert_len == 0 || key_len == 0 {
        return Err("Stored Hub identity is malformed".to_string());
    }
    let cert = bytes[cursor..cert_end].to_vec();
    let key = String::from_utf8(bytes[cert_end..key_end].to_vec())
        .map_err(|error| format!("Stored Hub key is not UTF-8: {error}"))?;
    CameraIdentity::from_certificate_and_key_pem(cert, key)
        .map(Some)
        .map_err(|error| error.to_string())
}

fn persist_hub_identity(path: &PathBuf, identity: &CameraIdentity) -> Result<(), String> {
    let parent = path
        .parent()
        .ok_or_else(|| "Hub identity path has no parent directory".to_string())?;
    fs::create_dir_all(parent).map_err(|error| format!("Hub identity directory: {error}"))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(parent, fs::Permissions::from_mode(0o700))
            .map_err(|error| format!("Hub identity directory permissions: {error}"))?;
    }

    let cert = identity.cert_der();
    let key = identity.key_pem().as_bytes();
    let cert_len = u32::try_from(cert.len())
        .map_err(|_| "Hub certificate is too large to persist".to_string())?;
    let key_len = u32::try_from(key.len())
        .map_err(|_| "Hub private key is too large to persist".to_string())?;
    let mut bytes = Vec::with_capacity(HUB_IDENTITY_MAGIC.len() + 8 + cert.len() + key.len());
    bytes.extend_from_slice(HUB_IDENTITY_MAGIC);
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
        .map_err(|error| format!("Hub identity create failed: {error}"))?;
    file.write_all(&bytes)
        .map_err(|error| format!("Hub identity write failed: {error}"))?;
    file.sync_all()
        .map_err(|error| format!("Hub identity flush failed: {error}"))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&temporary, fs::Permissions::from_mode(0o600))
            .map_err(|error| format!("Hub identity file permissions: {error}"))?;
    }
    fs::rename(&temporary, path).map_err(|error| format!("Hub identity replace failed: {error}"))
}

fn stable_hub_identity(hub_id: &str) -> Result<CameraIdentity, String> {
    let path = hub_identity_path(hub_id)?;
    if let Some(identity) = identity_from_file(&path)? {
        return Ok(identity);
    }
    let identity = CameraIdentity::generate(hub_id).map_err(|error| error.to_string())?;
    persist_hub_identity(&path, &identity)?;
    Ok(identity)
}

fn active_controller_server() -> &'static tokio::sync::Mutex<Option<ActiveControllerServer>> {
    static SERVER: OnceLock<tokio::sync::Mutex<Option<ActiveControllerServer>>> = OnceLock::new();
    SERVER.get_or_init(|| tokio::sync::Mutex::new(None))
}

/// Starts the Hub's TLS-protected controller pairing and command endpoint.
pub async fn start_controller_server(
    hub_id: String,
    name: String,
    port: u16,
) -> Result<ControllerServerInfo, String> {
    stop_controller_server().await?;
    let listener = TcpListener::bind((Ipv4Addr::UNSPECIFIED, port))
        .await
        .map_err(|error| format!("controller server bind failed: {error}"))?;
    let bound_port = listener
        .local_addr()
        .map_err(|error| error.to_string())?
        .port();
    let host = local_ipv4()?.to_string();
    let pin = Pin::generate();
    let identity = stable_hub_identity(&hub_id)?;
    let tls = zynko_server::tls::server_config(&identity).map_err(|error| error.to_string())?;
    let token_path = token_ledger_path("controller", &hub_id)?;
    let tokens = Arc::new(Mutex::new(ControllerTokenLedger::load(token_path)?));
    let (commands, command_receiver) = mpsc::channel(128);
    let (events, _) = EventBus::new();
    let service = Arc::new(HubControllerService {
        switcher_state: RwLock::new(json!({})),
        events: events.clone(),
        commands,
        tokens: tokens.clone(),
        thumbnail_subscriptions: Mutex::new(HashSet::new()),
    });
    let pairing: Arc<dyn PairingService> = Arc::new(HubControllerPairing {
        pin: pin.clone(),
        hub_id: hub_id.clone(),
        fingerprint: identity.fingerprint().to_string(),
        tokens: tokens.clone(),
        lock: PairingLock::default(),
    });
    let announcement = HubAnnouncement {
        identity: DeviceIdentity {
            id: hub_id.clone(),
            name: name.clone(),
        },
    };
    let advertiser = Advertiser::advertise_hub(&announcement, bound_port)
        .map_err(|error| format!("hub mDNS advertisement failed: {error}"))?;
    let fingerprint = identity.fingerprint().to_string();
    let qr_uri = format!("zynko:hub?h={host}&p={bound_port}&fp={fingerprint}");
    let info = ControllerServerInfo {
        host,
        port: bound_port,
        pin: pin.to_string(),
        qr_uri,
        fingerprint,
    };
    let (shutdown, shutdown_rx) = oneshot::channel();
    let server_service = service.clone();
    let server_tokens = tokens.clone();
    let server_events = events.clone();
    let task = tokio::spawn(async move {
        let _ = serve(
            listener,
            server_service,
            Arc::new(ControllerTokenValidator(server_tokens)),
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
    *active_controller_server().lock().await = Some(ActiveControllerServer {
        info: info.clone(),
        shutdown: Some(shutdown),
        task,
        _advertiser: advertiser,
        service,
        events: server_events,
        command_receiver: Some(command_receiver),
    });
    Ok(info)
}

pub async fn stop_controller_server() -> Result<(), String> {
    if let Some(mut active) = active_controller_server().lock().await.take() {
        if let Some(shutdown) = active.shutdown.take() {
            let _ = shutdown.send(());
        }
        active.task.abort();
        let _ = active.task.await;
    }
    Ok(())
}

pub async fn controller_server_info() -> Option<ControllerServerInfo> {
    active_controller_server()
        .lock()
        .await
        .as_ref()
        .map(|active| active.info.clone())
}

pub async fn subscribe_controller_commands(sink: StreamSink<String>) -> Result<(), String> {
    let mut receiver = active_controller_server()
        .lock()
        .await
        .as_mut()
        .ok_or("controller server is not running")?
        .command_receiver
        .take()
        .ok_or("controller command stream is already subscribed")?;
    tokio::spawn(async move {
        while let Some(command) = receiver.recv().await {
            if sink.add(command).is_err() {
                break;
            }
        }
    });
    Ok(())
}

pub async fn publish_switcher_state(state_json: String) -> Result<(), String> {
    let state: Value = serde_json::from_str(&state_json).map_err(|error| error.to_string())?;
    if !state.is_object() {
        return Err("switcher state must be a JSON object".to_string());
    }
    let server = active_controller_server().lock().await;
    let active = server.as_ref().ok_or("controller server is not running")?;
    *active
        .service
        .switcher_state
        .write()
        .expect("switcher state lock") = state.clone();
    active.events.emit("switcher.state.changed", state);
    Ok(())
}

/// Sends one bounded JPEG thumbnail to paired controllers that subscribed to
/// multiview. Unsubscribed controller sessions receive no binary frame.
pub async fn broadcast_controller_thumbnail(
    input_id: String,
    width: u32,
    height: u32,
    jpeg_bytes: Vec<u8>,
) -> Result<u32, String> {
    if input_id.is_empty() || input_id.len() > 512 {
        return Err("Controller thumbnail input ID is invalid".to_string());
    }
    let server = active_controller_server().lock().await;
    let active = server.as_ref().ok_or("controller server is not running")?;
    active
        .service
        .emit_thumbnail(&input_id, width, height, jpeg_bytes)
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

    #[test]
    fn controller_ledger_restores_tokens_and_persists_revocation() {
        let directory = std::env::temp_dir().join(format!(
            "zynko-controller-ledger-test-{}-{}",
            std::process::id(),
            fingerprint(format!("{:?}", std::thread::current().id()).as_bytes())
        ));
        let path = directory.join("ledger.json");
        let _ = fs::remove_dir_all(&directory);

        let mut first = ControllerTokenLedger::load(path.clone()).unwrap();
        let token = first.issue().unwrap();
        let expected_id = format!("controller-{}", &token[..8]);
        drop(first);

        let mut restored = ControllerTokenLedger::load(path.clone()).unwrap();
        assert!(restored.validate_and_register(&token));
        assert_eq!(restored.principal(&token), Some(expected_id.as_str()));
        restored.revoke(&token).unwrap();
        drop(restored);

        let mut after_revoke = ControllerTokenLedger::load(path.clone()).unwrap();
        assert!(!after_revoke.validate_and_register(&token));
        fs::remove_dir_all(directory).unwrap();
    }
}
