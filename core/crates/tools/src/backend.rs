use zynko_proto::ProtocolError;
use zynko_state::{CameraBackend, CameraCapabilities, CameraLock, CameraSet, CameraState};

/// A backend whose applied-set history and failure modes are scriptable, so
/// unsupported-control and disconnect scenarios are repeatable without phones.
#[derive(Clone, Debug)]
pub struct ConfigurableBackend {
    iso_steps: Vec<f64>,
    zoom_step: f64,
    focus_step: f64,
    ev_step: f64,
    fail_fields: Vec<String>,
    fail_next: bool,
    applied_sets: Vec<CameraSet>,
    applied_locks: Vec<CameraLock>,
}

impl ConfigurableBackend {
    pub fn new(iso_steps: Vec<f64>, zoom_step: f64, focus_step: f64, ev_step: f64) -> Self {
        Self {
            iso_steps,
            zoom_step,
            focus_step,
            ev_step,
            fail_fields: Vec::new(),
            fail_next: false,
            applied_sets: Vec::new(),
            applied_locks: Vec::new(),
        }
    }

    /// Make the named field report Unsupported on the next apply.
    pub fn set_unsupported(&mut self, field: &str) {
        self.fail_fields.push(field.to_string());
    }

    /// Make the next apply fail with Unsupported regardless of field.
    pub fn fail_next_apply(&mut self) {
        self.fail_next = true;
    }

    pub fn applied_sets(&self) -> &[CameraSet] {
        &self.applied_sets
    }

    pub fn applied_locks(&self) -> &[CameraLock] {
        &self.applied_locks
    }

    pub fn clear_history(&mut self) {
        self.applied_sets.clear();
        self.applied_locks.clear();
    }

    fn round_iso(&self, iso: f64) -> f64 {
        self.iso_steps
            .iter()
            .copied()
            .min_by(|a, b| {
                (a - iso)
                    .abs()
                    .partial_cmp(&(b - iso).abs())
                    .expect("iso steps are comparable")
            })
            .expect("configurable camera has iso steps")
    }

    fn round_step(value: f64, step: f64) -> f64 {
        (value / step).round() * step
    }
}

impl CameraBackend for ConfigurableBackend {
    fn read_state(&mut self, capabilities: &CameraCapabilities) -> CameraState {
        CameraState::from_capabilities(capabilities)
    }

    fn apply_set(&mut self, set: &CameraSet) -> Result<CameraSet, ProtocolError> {
        if self.fail_next {
            self.fail_next = false;
            return Err(ProtocolError::new(zynko_proto::ErrorCode::Unsupported));
        }
        if let Some(field) = self.fail_fields.first().cloned() {
            self.fail_fields.retain(|f| *f != field);
            return Err(ProtocolError {
                code: zynko_proto::ErrorCode::Unsupported,
                field: Some(field),
                min: None,
                max: None,
            });
        }
        let mut applied = CameraSet::default();
        applied.lens.clone_from(&set.lens);
        if let Some(zoom) = set.zoom {
            applied.zoom = Some(Self::round_step(zoom, self.zoom_step));
        }
        applied.focus_mode = set.focus_mode;
        if let Some(focus_pos) = set.focus_pos {
            applied.focus_pos = Some(Self::round_step(focus_pos, self.focus_step));
        }
        applied.exposure_mode = set.exposure_mode;
        if let Some(iso) = set.iso {
            applied.iso = Some(self.round_iso(iso));
        }
        applied.shutter_us = set.shutter_us;
        if let Some(ev) = set.ev {
            applied.ev = Some(Self::round_step(ev, self.ev_step));
        }
        applied.wb_mode = set.wb_mode;
        applied.wb_kelvin = set.wb_kelvin;
        applied.tint = set.tint;
        self.applied_sets.push(applied.clone());
        Ok(applied)
    }

    fn apply_lock(&mut self, lock: CameraLock) -> Result<(), ProtocolError> {
        self.applied_locks.push(lock);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use zynko_state::{CameraCommand, CameraModel, Writer};

    fn capabilities() -> CameraCapabilities {
        serde_json::from_value(json!({
            "lenses": [ { "id": "back-wide", "facing": "back", "zoom": [1.0, 10.0] } ],
            "iso": [50, 3200], "shutter_us": [125, 1000000], "ev": [-3.0, 3.0, 0.33],
            "wb_kelvin": [2500, 10000], "manual_focus": true,
            "formats": [ { "w": 1920, "h": 1080, "fps": [24, 25, 30] } ],
            "outputs": { "ndi": true, "ndi_hx": false, "usb_video": false }
        }))
        .unwrap()
    }

    #[test]
    fn rounds_to_configured_steps() {
        let mut backend = ConfigurableBackend::new(vec![100.0, 400.0, 1600.0], 0.1, 0.01, 0.33);
        let applied = backend
            .apply_set(&CameraSet {
                iso: Some(350.0),
                zoom: Some(1.23),
                ev: Some(0.5),
                ..CameraSet::default()
            })
            .unwrap();
        assert_eq!(applied.iso, Some(400.0));
        assert!((applied.zoom.unwrap() - 1.2).abs() < 1e-9);
        assert!((applied.ev.unwrap() - 0.66).abs() < 1e-9);
    }

    #[test]
    fn scripted_unsupported_field_rejects_once() {
        let mut backend = ConfigurableBackend::new(vec![100.0, 400.0], 0.1, 0.01, 0.33);
        let mut model = CameraModel::from_device(capabilities(), &mut backend);
        backend.set_unsupported("iso");

        let error = model
            .apply(
                CameraCommand::Set(CameraSet {
                    iso: Some(400.0),
                    ..CameraSet::default()
                }),
                &Writer::Hub,
                &mut backend,
            )
            .unwrap_err();
        assert_eq!(error.code, zynko_proto::ErrorCode::Unsupported);
        assert_eq!(error.field.as_deref(), Some("iso"));

        // The second attempt succeeds because the script was one-shot.
        let diff = model
            .apply(
                CameraCommand::Set(CameraSet {
                    iso: Some(400.0),
                    ..CameraSet::default()
                }),
                &Writer::Hub,
                &mut backend,
            )
            .unwrap();
        assert_eq!(diff.changed.iso, Some(400.0));
        assert_eq!(backend.applied_sets().len(), 1);
    }

    #[test]
    fn fail_next_apply_reports_unsupported() {
        let mut backend = ConfigurableBackend::new(vec![100.0], 0.1, 0.01, 0.33);
        backend.fail_next_apply();
        let error = backend
            .apply_set(&CameraSet {
                iso: Some(100.0),
                ..CameraSet::default()
            })
            .unwrap_err();
        assert_eq!(error.code, zynko_proto::ErrorCode::Unsupported);
    }
}
