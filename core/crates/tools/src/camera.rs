use std::sync::{Arc, Mutex};

use serde_json::{Value, json};
use tokio::net::TcpListener;
use zynko_discovery::{Advertiser, CameraAnnouncement, DeviceIdentity, Platform};
use zynko_pairing::{CameraIdentity, CameraPairing, PairingLock, PairingSecrets, Pin, TokenLedger};
use zynko_proto::{ErrorCode, LinkConfig, ProtocolError, unix_time_ms};
use zynko_server::{EventBus, PairingService, serve};
use zynko_state::{
    CameraCapabilities, CameraCommand, CameraLock, CameraModel, CameraNudge, CameraSet, Profile,
    Tally, Writer,
};

use crate::backend::ConfigurableBackend;
use crate::health::{HealthState, ThermalLevel};
use crate::output::{OutputState, OutputStatus};
use crate::pattern::{PatternFrame, TestPattern};
use crate::scenario::{ScenarioEvent, ScenarioScript};

/// Everything a fake camera needs to come up: identity, capabilities, port,
/// token(s), pairing PIN, health/output/pattern state and an optional scenario
/// script. Multiple cameras differ only by id/name/port (and optionally caps).
#[derive(Clone, Debug)]
pub struct FakeCameraConfig {
    pub camera_id: String,
    pub name: String,
    pub port: u16,
    pub capabilities: CameraCapabilities,
    pub tokens: Vec<String>,
    pub pin: Option<Pin>,
    pub pattern: TestPattern,
    pub health: HealthState,
    pub output: OutputState,
    pub scenario: ScenarioScript,
}

impl FakeCameraConfig {
    /// A minimal single-lens camera with a fixed token, ready to pair.
    pub fn basic(camera_id: &str, name: &str, port: u16, token: &str) -> Self {
        let capabilities: CameraCapabilities = serde_json::from_value(json!({
            "lenses": [ { "id": "back-wide", "facing": "back", "zoom": [1.0, 10.0] } ],
            "iso": [50, 3200], "shutter_us": [125, 1000000], "ev": [-3.0, 3.0, 0.33],
            "wb_kelvin": [2500, 10000], "manual_focus": true,
            "formats": [ { "w": 1920, "h": 1080, "fps": [24, 25, 30] } ],
            "outputs": { "ndi": true, "ndi_hx": false, "usb_video": false }
        }))
        .expect("basic capabilities are valid");
        Self {
            camera_id: camera_id.to_string(),
            name: name.to_string(),
            port,
            capabilities,
            tokens: vec![token.to_string()],
            pin: None,
            pattern: TestPattern::SweepBars,
            health: HealthState::default(),
            output: OutputState::default(),
            scenario: ScenarioScript::default(),
        }
    }

    pub fn with_pin(mut self, pin: Pin) -> Self {
        self.pin = Some(pin);
        self
    }

    pub fn with_pattern(mut self, pattern: TestPattern) -> Self {
        self.pattern = pattern;
        self
    }

    pub fn with_scenario(mut self, scenario: ScenarioScript) -> Self {
        self.scenario = scenario;
        self
    }

    pub fn with_token(mut self, token: &str) -> Self {
        self.tokens.push(token.to_string());
        self
    }
}

/// Live handle to a running fake camera: shared model/backend/health/output so
/// tests and the binary can inspect and steer it while the server runs.
pub struct FakeCamera {
    pub config: FakeCameraConfig,
    pub model: Arc<Mutex<CameraModel>>,
    pub backend: Arc<Mutex<ConfigurableBackend>>,
    pub health: Arc<Mutex<HealthState>>,
    pub output: Arc<Mutex<OutputState>>,
    pub format: Arc<Mutex<Value>>,
    pub pattern: Arc<Mutex<TestPattern>>,
    pub scenario: Arc<Mutex<ScenarioScript>>,
    pub tokens: Arc<Mutex<TokenLedger>>,
    pub events: EventBus,
    pub identity: Arc<CameraIdentity>,
}

/// Bridges `zynko_server::CameraService` to the shared `CameraModel` plus the
/// health/output/pattern/pairing extensions the fake camera adds on top of the
/// pure state model.
pub struct FakeCameraService {
    model: Arc<Mutex<CameraModel>>,
    backend: Arc<Mutex<ConfigurableBackend>>,
    health: Arc<Mutex<HealthState>>,
    output: Arc<Mutex<OutputState>>,
    format: Arc<Mutex<Value>>,
    pattern: Arc<Mutex<TestPattern>>,
    scenario: Arc<Mutex<ScenarioScript>>,
    tokens: Arc<Mutex<TokenLedger>>,
    events: EventBus,
}

impl zynko_server::CameraService for FakeCameraService {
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
            "clock.offset.set" => Ok(json!({"accepted": true})),
            "state.get" => {
                let model = self.model.lock().expect("model lock");
                serde_json::to_value(model.state())
                    .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))
            }
            "caps.get" => {
                let model = self.model.lock().expect("model lock");
                serde_json::to_value(model.capabilities())
                    .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))
            }
            "health.get" => {
                let health = self.health.lock().expect("health lock");
                serde_json::to_value(&*health)
                    .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))
            }
            "output.get" => {
                let output = self.output.lock().expect("output lock");
                serde_json::to_value(&*output)
                    .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))
            }
            "format.get" => Ok(self.format.lock().expect("format lock").clone()),
            "format.set" => self.handle_format_set(&payload),
            "pattern.get" => {
                let pattern = self.pattern.lock().expect("pattern lock");
                Ok(json!({ "pattern": format!("{pattern:?}") }))
            }
            "pairing.status" => Ok(json!({ "pairing": "idle" })),
            "camera.set" | "camera.lock" | "camera.nudge" | "camera.tally" | "profile.apply" => {
                self.handle_model_command(name, &payload)
            }
            "output.set" => self.handle_output_set(&payload),
            "health.set" => self.handle_health_set(&payload),
            "scenario.push" => self.handle_scenario_push(&payload),
            "camera.unpair" => {
                let mut tokens = self.tokens.lock().expect("token lock");
                *tokens = TokenLedger::new();
                Ok(json!({ "tokens_revoked": true }))
            }
            other => Err(ProtocolError {
                code: ErrorCode::Unsupported,
                field: Some(other.to_string()),
                min: None,
                max: None,
            }),
        }
    }

    fn handle_binary(&self, _data: Vec<u8>) -> Result<Value, ProtocolError> {
        let pattern = self.pattern.lock().expect("pattern lock");
        let frame = pattern.next_frame(0, [255, 0, 0]);
        Ok(pattern_frame_payload(&frame))
    }
}

impl FakeCameraService {
    fn handle_format_set(&self, payload: &Value) -> Result<Value, ProtocolError> {
        let width = payload.get("w").and_then(Value::as_u64).unwrap_or_default() as u32;
        let height = payload.get("h").and_then(Value::as_u64).unwrap_or_default() as u32;
        let fps = payload
            .get("fps")
            .and_then(Value::as_f64)
            .unwrap_or_default();
        let model = self.model.lock().expect("model lock");
        let capabilities = model.capabilities();
        let supported = capabilities
            .formats
            .iter()
            .any(|format| format.w == width && format.h == height && format.fps.contains(&fps));
        if !supported {
            return Err(ProtocolError {
                code: ErrorCode::Unsupported,
                field: Some("format".to_string()),
                min: None,
                max: None,
            });
        }
        let format = json!({"w": width, "h": height, "fps_current": fps});
        *self.format.lock().expect("format lock") = format.clone();
        self.events.emit("format.changed", format.clone());
        Ok(format)
    }

    fn handle_model_command(&self, name: &str, payload: &Value) -> Result<Value, ProtocolError> {
        let writer = Writer::Hub;
        // Drain one scripted fault event, if any, before applying the command so
        // scenario scripts deterministically line up with command order.
        if let Some(event) = self
            .scenario
            .lock()
            .expect("scenario lock")
            .pop_next_event()
        {
            self.apply_scenario(&event);
        }
        let command = match name {
            "camera.set" => {
                let set: CameraSet = serde_json::from_value(payload.clone())
                    .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))?;
                CameraCommand::Set(set)
            }
            "camera.lock" => {
                let lock: CameraLock = serde_json::from_value(payload.clone())
                    .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))?;
                CameraCommand::Lock(lock)
            }
            "camera.nudge" => {
                let nudge: CameraNudge = serde_json::from_value(payload.clone())
                    .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))?;
                CameraCommand::Nudge(nudge)
            }
            "camera.tally" => {
                let tally: Tally = serde_json::from_value(payload.clone())
                    .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))?;
                CameraCommand::Tally(tally)
            }
            "profile.apply" => {
                let profile: Profile = serde_json::from_value(payload.clone())
                    .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))?;
                return self.apply_profile(&profile, &writer);
            }
            other => {
                return Err(ProtocolError {
                    code: ErrorCode::Unsupported,
                    field: Some(other.to_string()),
                    min: None,
                    max: None,
                });
            }
        };
        let mut model = self.model.lock().expect("model lock");
        let mut backend = self.backend.lock().expect("backend lock");
        let backend = &mut *backend;
        let diff = model.apply(command, &writer, backend)?;
        self.events.emit(
            "state.changed",
            serde_json::to_value(&diff)
                .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))?,
        );
        serde_json::to_value(&diff.changed)
            .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))
    }

    fn apply_scenario(&self, event: &ScenarioEvent) {
        match event {
            ScenarioEvent::RejectNext { field } => {
                self.backend
                    .lock()
                    .expect("backend lock")
                    .set_unsupported(field);
            }
            ScenarioEvent::Battery { percent } => {
                let mut health = self.health.lock().expect("health lock");
                health.battery.percent = percent.clamp(0.0, 100.0);
            }
            ScenarioEvent::Thermal { level } => {
                self.health.lock().expect("health lock").set_thermal(*level);
            }
            ScenarioEvent::Recording { on } => {
                self.health.lock().expect("health lock").recording = *on;
            }
            ScenarioEvent::StartNdi => {
                self.output
                    .lock()
                    .expect("output lock")
                    .set_ndi(OutputStatus::Starting);
            }
            // Disconnect/reconnect needs the real server handle; the binary
            // and integration tests drive those via the public FakeCameraHandle.
            ScenarioEvent::Disconnect { .. } | ScenarioEvent::Reconnect => {}
        }
    }

    fn apply_profile(&self, profile: &Profile, writer: &Writer) -> Result<Value, ProtocolError> {
        let mut model = self.model.lock().expect("model lock");
        let mut backend = self.backend.lock().expect("backend lock");
        let backend = &mut *backend;
        let result = model.apply_profile(profile, writer, backend, &|_sha| true)?;
        serde_json::to_value(&result)
            .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))
    }

    fn handle_output_set(&self, payload: &Value) -> Result<Value, ProtocolError> {
        let ndi = payload.get("ndi").and_then(Value::as_str);
        let ndi_hx = payload.get("ndi_hx").and_then(Value::as_str);
        let usb_video = payload.get("usb_video").and_then(Value::as_str);
        let mut output = self.output.lock().expect("output lock");
        if let Some(status) = ndi.and_then(parse_output_status) {
            output.set_ndi(status);
        }
        if let Some(status) = ndi_hx.and_then(parse_output_status) {
            output.set_ndi_hx(status);
        }
        if let Some(status) = usb_video.and_then(parse_output_status) {
            output.set_usb_video(status);
        }
        self.events.emit(
            "output.changed",
            serde_json::to_value(&*output)
                .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))?,
        );
        serde_json::to_value(&*output)
            .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))
    }

    fn handle_health_set(&self, payload: &Value) -> Result<Value, ProtocolError> {
        let mut health = self.health.lock().expect("health lock");
        if let Some(percent) = payload.get("battery_percent").and_then(Value::as_f64) {
            health.battery.percent = percent.clamp(0.0, 100.0);
        }
        if let Some(charging) = payload.get("charging").and_then(Value::as_bool) {
            health.battery.charging = charging;
        }
        if let Some(level) = payload.get("thermal").and_then(Value::as_str)
            && let Some(level) = parse_thermal(level)
        {
            health.set_thermal(level);
        }
        if let Some(on) = payload.get("recording").and_then(Value::as_bool) {
            health.recording = on;
        }
        self.events.emit(
            "health.changed",
            serde_json::to_value(&*health)
                .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))?,
        );
        serde_json::to_value(&*health)
            .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))
    }

    fn handle_scenario_push(&self, payload: &Value) -> Result<Value, ProtocolError> {
        let event: ScenarioEvent = {
            let event = payload.get("event").cloned().unwrap_or(Value::Null);
            serde_json::from_value(event)
                .map_err(|error| ProtocolError::new(ErrorCode::BadState).with_detail(error))?
        };
        let mut scenario = self.scenario.lock().expect("scenario lock");
        scenario.push(event);
        Ok(json!({ "remaining": scenario.remaining() }))
    }
}

impl FakeCamera {
    /// Build the shared model/backend from the configured capabilities.
    pub fn build(config: FakeCameraConfig) -> Self {
        let backend = ConfigurableBackend::new(
            vec![100.0, 200.0, 400.0, 800.0, 1600.0, 3200.0],
            0.1,
            0.01,
            0.33,
        );
        let mut backend = backend;
        let model = CameraModel::from_device(config.capabilities.clone(), &mut backend);
        let initial_format = config.capabilities.formats.first().map_or_else(
            || json!({}),
            |format| {
                json!({
                    "w": format.w,
                    "h": format.h,
                    "fps_current": format.fps.first().copied().unwrap_or_default()
                })
            },
        );
        let (events, _rx) = EventBus::new();
        let identity =
            CameraIdentity::generate(&config.camera_id).expect("generate camera identity");
        let mut tokens = TokenLedger::new();
        for token in &config.tokens {
            // Seed the ledger with the configured tokens so a pre-shared token works.
            tokens.seed(token);
        }
        Self {
            model: Arc::new(Mutex::new(model)),
            backend: Arc::new(Mutex::new(backend)),
            health: Arc::new(Mutex::new(config.health.clone())),
            output: Arc::new(Mutex::new(config.output.clone())),
            format: Arc::new(Mutex::new(initial_format)),
            pattern: Arc::new(Mutex::new(config.pattern)),
            scenario: Arc::new(Mutex::new(config.scenario.clone())),
            tokens: Arc::new(Mutex::new(tokens)),
            events,
            identity: Arc::new(identity),
            config,
        }
    }

    pub fn service(&self) -> FakeCameraService {
        FakeCameraService {
            model: self.model.clone(),
            backend: self.backend.clone(),
            health: self.health.clone(),
            output: self.output.clone(),
            format: self.format.clone(),
            pattern: self.pattern.clone(),
            scenario: self.scenario.clone(),
            tokens: self.tokens.clone(),
            events: self.events.clone(),
        }
    }

    /// Camera-side pairing endpoint, present only when a PIN is configured.
    pub fn pairing_service(&self) -> Option<Arc<dyn PairingService>> {
        let pin = self.config.pin.clone()?;
        Some(Arc::new(FakePairing {
            pin,
            camera_id: self.config.camera_id.clone(),
            tokens: self.tokens.clone(),
            fingerprint: self.identity.fingerprint().to_string(),
            lock: PairingLock::default(),
        }))
    }

    /// Snapshot the current state as a `Value` (for tests).
    pub fn state(&self) -> Value {
        let model = self.model.lock().expect("model lock");
        serde_json::to_value(model.state()).expect("state serializes")
    }

    /// Snapshot the current health as a `Value` (for tests).
    pub fn health(&self) -> Value {
        let health = self.health.lock().expect("health lock");
        serde_json::to_value(&*health).expect("health serializes")
    }

    /// Issue a new pairing token and return it.
    pub fn issue_token(&self) -> String {
        let mut tokens = self.tokens.lock().expect("token lock");
        tokens.issue()
    }

    /// Start the WebSocket server + mDNS advertiser. Returns the bound port
    /// (useful when `config.port` is 0) and a handle that shuts everything down
    /// when dropped via the returned shutdown sender.
    pub async fn start(self: Arc<Self>) -> std::io::Result<FakeCameraHandle> {
        let port = self.config.port;
        self.start_on(port).await
    }

    /// Start on a specific port (0 means "pick one"). Useful for simulating a
    /// listener restart on the same port: call `handle.stop()` then
    /// `camera.start_on(port)` with the same `Arc<FakeCamera>` so the shared
    /// model/state survives.
    pub async fn start_on(self: Arc<Self>, port: u16) -> std::io::Result<FakeCameraHandle> {
        let listener = TcpListener::bind(("0.0.0.0", port)).await?;
        let port = listener.local_addr()?.port();

        let announcement = CameraAnnouncement {
            identity: DeviceIdentity {
                id: self.config.camera_id.clone(),
                name: self.config.name.clone(),
            },
            // The fake camera pretends to be an Android device so it appears in
            // the same discovery list as the real phones it stands in for.
            platform: Platform::Android,
            model: "Fake Camera".to_string(),
            caps: vec![
                "ndi".to_string(),
                "lut".to_string(),
                "test_pattern".to_string(),
            ],
            ndi_name: self.config.name.clone(),
            paired: !self.config.tokens.is_empty(),
            secure: false,
            fingerprint: None,
        };
        let advertiser = Advertiser::advertise_camera(&announcement, port)
            .map_err(|error| std::io::Error::other(format!("mDNS advertise failed: {error}")))?;

        let (shutdown_tx, shutdown_rx) = tokio::sync::oneshot::channel::<()>();
        let service = Arc::new(self.service());
        let tokens = self.tokens.clone();
        let validator = TokenLedgerValidator(tokens);
        let events = self.events.clone();
        let config = LinkConfig::default();
        let tls = None;
        let pairing = self.pairing_service();

        let serve_task = tokio::spawn(async move {
            let _ = serve(
                listener,
                service,
                Arc::new(validator),
                events,
                config,
                tls,
                pairing,
                async move {
                    let _ = shutdown_rx.await;
                },
            )
            .await;
        });

        Ok(FakeCameraHandle {
            port,
            shutdown_tx: Some(shutdown_tx),
            serve_task: Some(serve_task),
            advertiser: Some(advertiser),
            camera: self,
        })
    }
}

/// Camera-side PAKE endpoint backed by the fake camera's PIN and token ledger.
struct FakePairing {
    pin: Pin,
    camera_id: String,
    tokens: Arc<Mutex<TokenLedger>>,
    fingerprint: String,
    lock: PairingLock,
}

impl PairingService for FakePairing {
    fn new_session(&self) -> CameraPairing {
        CameraPairing::with_lock(self.pin.clone(), self.camera_id.clone(), self.lock.clone())
    }

    fn issue_secrets(&self) -> Result<PairingSecrets, String> {
        let token = self.tokens.lock().expect("token lock").issue();
        Ok(PairingSecrets {
            token,
            fingerprint: self.fingerprint.clone(),
        })
    }

    fn revoke_token(&self, token: &str) -> Result<(), String> {
        self.tokens.lock().expect("token lock").revoke(token);
        Ok(())
    }
}

/// Wraps a shared `TokenLedger` so tokens issued after startup are accepted.
struct TokenLedgerValidator(Arc<Mutex<TokenLedger>>);

impl zynko_server::TokenValidator for TokenLedgerValidator {
    fn validate(&self, token: &str) -> bool {
        self.0.lock().expect("token lock").is_valid(token)
    }
}

/// Running-camera handle: stops the server and drops the advertiser on drop.
pub struct FakeCameraHandle {
    pub port: u16,
    shutdown_tx: Option<tokio::sync::oneshot::Sender<()>>,
    serve_task: Option<tokio::task::JoinHandle<()>>,
    advertiser: Option<Advertiser>,
    pub camera: Arc<FakeCamera>,
}

impl FakeCameraHandle {
    pub fn url(&self) -> String {
        format!("ws://127.0.0.1:{}/v1", self.port)
    }

    /// Stop the server and mDNS advertisement now (also runs on drop).
    pub fn stop(mut self) {
        self.shutdown();
    }

    fn shutdown(&mut self) {
        if let Some(tx) = self.shutdown_tx.take() {
            let _ = tx.send(());
        }
        if let Some(handle) = self.serve_task.take() {
            handle.abort();
        }
        self.advertiser.take();
    }
}

impl Drop for FakeCameraHandle {
    fn drop(&mut self) {
        self.shutdown();
    }
}

/// Convenience: build + start a fake camera and return the handle.
pub async fn run_fake_camera(config: FakeCameraConfig) -> std::io::Result<FakeCameraHandle> {
    let camera = Arc::new(FakeCamera::build(config));
    camera.start().await
}

/// Render a `PatternFrame` to the JSON payload used over the wire.
pub fn pattern_frame_payload(frame: &PatternFrame) -> Value {
    json!({
        "index": frame.index,
        "sweep": frame.sweep,
        "rgb": frame.rgb,
    })
}

fn parse_output_status(text: &str) -> Option<OutputStatus> {
    match text {
        "off" => Some(OutputStatus::Off),
        "starting" => Some(OutputStatus::Starting),
        "on" => Some(OutputStatus::On),
        "error" => Some(OutputStatus::Error),
        _ => None,
    }
}

fn parse_thermal(text: &str) -> Option<ThermalLevel> {
    match text {
        "nominal" => Some(ThermalLevel::Nominal),
        "fair" => Some(ThermalLevel::Fair),
        "serious" => Some(ThermalLevel::Serious),
        "critical" => Some(ThermalLevel::Critical),
        _ => None,
    }
}

trait WithDetail {
    fn with_detail(self, error: impl std::fmt::Display) -> ProtocolError;
}

impl WithDetail for ProtocolError {
    fn with_detail(self, error: impl std::fmt::Display) -> ProtocolError {
        ProtocolError {
            code: self.code,
            field: self.field.or_else(|| Some(error.to_string())),
            min: self.min,
            max: self.max,
        }
    }
}
