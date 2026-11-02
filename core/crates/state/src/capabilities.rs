use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Facing {
    Back,
    Front,
    External,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct LensCapability {
    pub id: String,
    pub facing: Facing,
    pub zoom: (f64, f64),
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct FormatCapability {
    pub w: u32,
    pub h: u32,
    pub fps: Vec<f64>,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct OutputCapability {
    pub ndi: bool,
    pub ndi_hx: bool,
    pub usb_video: bool,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct CameraCapabilities {
    pub lenses: Vec<LensCapability>,
    pub iso: (f64, f64),
    pub shutter_us: (f64, f64),
    pub ev: (f64, f64, f64),
    pub wb_kelvin: (f64, f64),
    pub manual_focus: bool,
    pub formats: Vec<FormatCapability>,
    pub outputs: OutputCapability,
}

impl CameraCapabilities {
    pub fn lens(&self, id: &str) -> Option<&LensCapability> {
        self.lenses.iter().find(|lens| lens.id == id)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn fixture() -> CameraCapabilities {
        serde_json::from_value(json!({
            "lenses": [ { "id": "back-wide", "facing": "back", "zoom": [1.0, 10.0] } ],
            "iso": [50, 3200], "shutter_us": [125, 1000000], "ev": [-3.0, 3.0, 0.33],
            "wb_kelvin": [2500, 10000], "manual_focus": true,
            "formats": [ { "w": 1920, "h": 1080, "fps": [24, 25, 30, 50, 60] } ],
            "outputs": { "ndi": true, "ndi_hx": true, "usb_video": false }
        }))
        .unwrap()
    }

    #[test]
    fn the_documented_capability_payload_decodes() {
        let caps = fixture();

        assert_eq!(caps.lenses.len(), 1);
        assert_eq!(caps.lenses[0].id, "back-wide");
        assert_eq!(caps.lenses[0].facing, Facing::Back);
        assert_eq!(caps.lenses[0].zoom, (1.0, 10.0));
        assert_eq!(caps.iso, (50.0, 3200.0));
        assert_eq!(caps.shutter_us, (125.0, 1_000_000.0));
        assert_eq!(caps.ev, (-3.0, 3.0, 0.33));
        assert_eq!(caps.wb_kelvin, (2500.0, 10_000.0));
        assert!(caps.manual_focus);
        assert_eq!(caps.formats[0].fps, vec![24.0, 25.0, 30.0, 50.0, 60.0]);
        assert!(caps.outputs.ndi && caps.outputs.ndi_hx && !caps.outputs.usb_video);
    }

    #[test]
    fn capability_round_trip_preserves_ranges() {
        let caps = fixture();
        let encoded = serde_json::to_value(&caps).unwrap();

        assert_eq!(encoded["iso"], json!([50.0, 3200.0]));
        assert_eq!(encoded["ev"], json!([-3.0, 3.0, 0.33]));
        assert_eq!(
            serde_json::from_value::<CameraCapabilities>(encoded).unwrap(),
            caps
        );
    }

    #[test]
    fn lens_lookup_is_by_id() {
        let caps = fixture();

        assert!(caps.lens("back-wide").is_some());
        assert!(caps.lens("front").is_none());
    }
}
