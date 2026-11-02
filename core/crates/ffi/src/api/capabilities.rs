use zynko_state::CameraCapabilities;

/// Validate and serialize a native camera capability inventory through the
/// shared C02 model used by both Android and iOS adapters.
#[flutter_rust_bridge::frb(sync)]
pub fn normalize_camera_capabilities(input_json: String) -> Result<String, String> {
    let capabilities: CameraCapabilities =
        serde_json::from_str(&input_json).map_err(|error| error.to_string())?;
    serde_json::to_string(&capabilities).map_err(|error| error.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn native_inventory_is_validated_and_normalized_by_the_shared_state_model() {
        let input = json!({
            "lenses": [
                { "id": "camera-0", "facing": "back", "zoom": [1.0, 4.0] },
                { "id": "camera-1", "facing": "front", "zoom": [1.0, 2.0] }
            ],
            "iso": [50, 6400],
            "shutter_us": [100, 1000000],
            "ev": [-3.0, 3.0, 0.333333],
            "wb_kelvin": [2500, 10000],
            "manual_focus": true,
            "formats": [
                { "w": 1920, "h": 1080, "fps": [24, 25, 30] }
            ],
            "outputs": { "ndi": false, "ndi_hx": false, "usb_video": false }
        });

        let normalized = normalize_camera_capabilities(input.to_string()).unwrap();
        let decoded: CameraCapabilities = serde_json::from_str(&normalized).unwrap();
        assert_eq!(decoded.lenses.len(), 2);
        assert_eq!(decoded.iso, (50.0, 6400.0));
        assert_eq!(decoded.formats[0].fps, vec![24.0, 25.0, 30.0]);
        assert!(!decoded.outputs.ndi);
    }

    #[test]
    fn incomplete_native_inventory_returns_a_schema_error() {
        assert!(normalize_camera_capabilities("{\"lenses\":[]}".to_string()).is_err());
    }
}
