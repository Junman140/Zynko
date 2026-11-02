use rand::RngCore;
use serde_json::Value;
use tokio::sync::broadcast;
use zynko_proto::{Message, ProtocolError, unix_time_ms};

/// The camera-side application behind the WebSocket server.
pub trait CameraService: Send + Sync + 'static {
    fn handle_command(&self, name: &str, payload: Option<Value>) -> Result<Value, ProtocolError>;

    fn handle_authenticated_command(
        &self,
        _token: &str,
        name: &str,
        payload: Option<Value>,
    ) -> Result<Value, ProtocolError> {
        self.handle_command(name, payload)
    }

    fn handle_binary(&self, _data: Vec<u8>) -> Result<Value, ProtocolError> {
        Err(ProtocolError::new(zynko_proto::ErrorCode::Unsupported))
    }
}

/// Broadcast bus for unrequested events (state.changed, health, ...).
#[derive(Clone)]
pub struct EventBus {
    tx: broadcast::Sender<Message>,
    binary_tx: broadcast::Sender<BinaryEvent>,
}

#[derive(Clone, Debug)]
pub struct BinaryEvent {
    pub target_token: Option<String>,
    pub data: Vec<u8>,
}

impl EventBus {
    pub fn new() -> (Self, broadcast::Receiver<Message>) {
        let (tx, rx) = broadcast::channel(256);
        let (binary_tx, _) = broadcast::channel(16);
        (Self { tx, binary_tx }, rx)
    }

    pub fn subscribe(&self) -> broadcast::Receiver<Message> {
        self.tx.subscribe()
    }

    pub fn emit(&self, name: impl Into<String>, payload: Value) {
        let mut id = [0u8; 8];
        rand::rngs::OsRng.fill_bytes(&mut id);
        let id: String = id.iter().map(|byte| format!("{byte:02x}")).collect();
        let _ = self
            .tx
            .send(Message::event(id, name, unix_time_ms(), payload));
    }

    pub fn subscribe_binary(&self) -> broadcast::Receiver<BinaryEvent> {
        self.binary_tx.subscribe()
    }

    pub fn emit_binary_to(&self, target_token: impl Into<String>, data: Vec<u8>) {
        let _ = self.binary_tx.send(BinaryEvent {
            target_token: Some(target_token.into()),
            data,
        });
    }
}

impl Default for EventBus {
    fn default() -> Self {
        Self::new().0
    }
}
