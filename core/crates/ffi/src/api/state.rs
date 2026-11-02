use std::sync::OnceLock;

use crate::frb_generated::StreamSink;
use tokio::sync::broadcast;
use zynko_state::{CameraCapabilities, CameraState};

fn state_updates() -> &'static broadcast::Sender<String> {
    static UPDATES: OnceLock<broadcast::Sender<String>> = OnceLock::new();
    UPDATES.get_or_init(|| broadcast::channel(128).0)
}

/// Build the initial C02 camera state from a native capability inventory.
#[flutter_rust_bridge::frb(sync)]
pub fn initial_camera_state(capabilities_json: String) -> Result<String, String> {
    let capabilities: CameraCapabilities =
        serde_json::from_str(&capabilities_json).map_err(|error| error.to_string())?;
    if capabilities.lenses.is_empty() {
        return Err("camera capability inventory must contain at least one lens".to_string());
    }
    serde_json::to_string(&CameraState::from_capabilities(&capabilities))
        .map_err(|error| error.to_string())
}

/// Validate and serialize a native camera state through the shared C02 model.
#[flutter_rust_bridge::frb(sync)]
pub fn normalize_camera_state(state_json: String) -> Result<String, String> {
    let state: CameraState =
        serde_json::from_str(&state_json).map_err(|error| error.to_string())?;
    serde_json::to_string(&state).map_err(|error| error.to_string())
}

/// Publish a camera state snapshot to local Rust-backed UI subscribers.
pub async fn publish_camera_state(state_json: String) -> Result<(), String> {
    let normalized = normalize_camera_state(state_json)?;
    // A state update is still accepted when there are no active subscribers.
    let _ = state_updates().send(normalized);
    Ok(())
}

/// Stream state snapshots published by the local camera backend.
pub async fn subscribe_camera_state(sink: StreamSink<String>) -> Result<(), String> {
    let mut updates = state_updates().subscribe();
    tokio::spawn(async move {
        loop {
            match updates.recv().await {
                Ok(state) => {
                    if sink.add(state).is_err() {
                        break;
                    }
                }
                Err(broadcast::error::RecvError::Lagged(_)) => continue,
                Err(broadcast::error::RecvError::Closed) => break,
            }
        }
    });
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn initial_state_uses_the_shared_camera_state_model() {
        let capabilities = json!({
            "lenses": [{ "id": "back-wide", "facing": "back", "zoom": [1.0, 4.0] }],
            "iso": [50, 3200], "shutter_us": [100, 1000000], "ev": [-3.0, 3.0, 0.33],
            "wb_kelvin": [2500, 10000], "manual_focus": true,
            "formats": [{ "w": 1920, "h": 1080, "fps": [24, 30] }],
            "outputs": { "ndi": false, "ndi_hx": false, "usb_video": false }
        });
        let state = initial_camera_state(capabilities.to_string()).unwrap();
        let state: CameraState = serde_json::from_str(&state).unwrap();
        assert_eq!(state.lens, "back-wide");
        assert_eq!(state.iso, 50.0);
        assert_eq!(state.shutter_us, 1_000_000.0);
        assert_eq!(state.wb_kelvin, 5600.0);
    }

    #[test]
    fn state_normalization_rejects_incomplete_snapshots() {
        assert!(normalize_camera_state("{}".to_string()).is_err());
    }

    #[tokio::test]
    async fn published_camera_state_reaches_rust_stream_subscribers() {
        let capabilities = json!({
            "lenses": [{ "id": "back-wide", "facing": "back", "zoom": [1.0, 4.0] }],
            "iso": [50, 3200], "shutter_us": [100, 1000000], "ev": [-3.0, 3.0, 0.33],
            "wb_kelvin": [2500, 10000], "manual_focus": true,
            "formats": [{ "w": 1920, "h": 1080, "fps": [24, 30] }],
            "outputs": { "ndi": false, "ndi_hx": false, "usb_video": false }
        });
        let state = initial_camera_state(capabilities.to_string()).unwrap();
        let mut updates = state_updates().subscribe();

        publish_camera_state(state).await.unwrap();
        let published = updates.recv().await.unwrap();
        let published: CameraState = serde_json::from_str(&published).unwrap();
        assert_eq!(published.lens, "back-wide");
    }
}
