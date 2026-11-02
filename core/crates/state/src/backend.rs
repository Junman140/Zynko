use zynko_proto::ProtocolError;

use crate::capabilities::CameraCapabilities;
use crate::model::{CameraLock, CameraSet, CameraState};

pub trait CameraBackend {
    /// Read the camera's current settings at startup.
    fn read_state(&mut self, capabilities: &CameraCapabilities) -> CameraState;
    /// Apply absolute settings and return the values the hardware actually adopted.
    fn apply_set(&mut self, set: &CameraSet) -> Result<CameraSet, ProtocolError>;
    fn apply_lock(&mut self, lock: CameraLock) -> Result<(), ProtocolError>;
}

#[derive(Clone, Debug)]
pub struct FakeBackend {
    pub iso_steps: Vec<f64>,
    pub zoom_step: f64,
    pub focus_step: f64,
    pub ev_step: f64,
    pub applied_sets: Vec<CameraSet>,
    pub applied_locks: Vec<CameraLock>,
}

impl Default for FakeBackend {
    fn default() -> Self {
        Self {
            iso_steps: vec![100.0, 200.0, 400.0, 800.0, 1600.0, 3200.0],
            zoom_step: 0.1,
            focus_step: 0.01,
            ev_step: 0.33,
            applied_sets: Vec::new(),
            applied_locks: Vec::new(),
        }
    }
}

impl FakeBackend {
    pub fn new() -> Self {
        Self::default()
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
            .expect("fake camera has iso steps")
    }

    fn round_step(value: f64, step: f64) -> f64 {
        (value / step).round() * step
    }
}

impl CameraBackend for FakeBackend {
    fn read_state(&mut self, capabilities: &CameraCapabilities) -> CameraState {
        CameraState::from_capabilities(capabilities)
    }

    fn apply_set(&mut self, set: &CameraSet) -> Result<CameraSet, ProtocolError> {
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
    use crate::model::{CameraCommand, CameraNudge, FocusMode, NudgeKind, StateDiff, Writer};
    use serde_json::json;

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
    fn fake_backend_rounds_to_hardware_steps() {
        let mut backend = FakeBackend::new();

        let applied = backend
            .apply_set(&CameraSet {
                iso: Some(350.0),
                zoom: Some(1.23),
                ev: Some(0.5),
                focus_pos: Some(0.334),
                ..CameraSet::default()
            })
            .unwrap();

        assert_eq!(applied.iso, Some(400.0));
        assert!((applied.zoom.unwrap() - 1.2).abs() < 1e-9);
        assert!((applied.focus_pos.unwrap() - 0.33).abs() < 1e-9);
        assert!((applied.ev.unwrap() - 0.66).abs() < 1e-9);
    }

    #[test]
    fn one_authoritative_state_model_updates_through_every_command() {
        let capabilities = capabilities();
        let mut backend = FakeBackend::new();
        let mut model = crate::model::CameraModel::from_device(capabilities, &mut backend);

        let hub = Writer::Hub;
        let controller = Writer::Controller("ops-1".into());

        let diff = model
            .apply(
                CameraCommand::Set(CameraSet {
                    iso: Some(350.0),
                    shutter_us: Some(8333.0),
                    wb_kelvin: Some(4800.0),
                    focus_mode: Some(FocusMode::Manual),
                    focus_pos: Some(0.4),
                    ..CameraSet::default()
                }),
                &hub,
                &mut backend,
            )
            .unwrap();
        assert_eq!(diff.writer, "hub");
        assert_eq!(diff.changed.iso, Some(400.0));
        assert_eq!(diff.changed.shutter_us, Some(8333.0));
        assert_eq!(diff.changed.wb_kelvin, Some(4800.0));
        assert_eq!(diff.changed.focus_mode, Some(FocusMode::Manual));
        assert!((diff.changed.focus_pos.unwrap() - 0.4).abs() < 1e-9);

        let diff = model
            .apply(
                CameraCommand::Lock(crate::model::CameraLock {
                    lock: crate::model::LockKind::Exposure,
                    on: true,
                }),
                &hub,
                &mut backend,
            )
            .unwrap();
        assert_eq!(diff.changed.exposure_locked, Some(true));
        assert!(model.state().exposure_locked);

        let diff = model
            .apply(
                CameraCommand::Nudge(CameraNudge {
                    nudge: NudgeKind::Zoom,
                    delta: 0.7,
                }),
                &controller,
                &mut backend,
            )
            .unwrap();
        assert_eq!(diff.writer, "controller:ops-1");
        assert!((model.state().zoom - 1.7).abs() < 1e-9);

        let diff = model
            .apply(
                CameraCommand::Tally(crate::model::Tally::Program),
                &hub,
                &mut backend,
            )
            .unwrap();
        assert_eq!(diff.changed.tally, Some(crate::model::Tally::Program));

        assert_eq!(model.state().iso, 400.0);
        assert_eq!(model.state().lens, "back-wide");
        assert_eq!(backend.applied_sets.len(), 2);
        assert_eq!(backend.applied_locks.len(), 1);
    }

    #[test]
    fn repeating_an_absolute_command_is_harmless() {
        let capabilities = capabilities();
        let mut backend = FakeBackend::new();
        let mut model = crate::model::CameraModel::from_device(capabilities, &mut backend);
        let writer = Writer::LocalUi;

        let command = CameraCommand::Set(CameraSet {
            iso: Some(800.0),
            ..CameraSet::default()
        });
        let first = model.apply(command.clone(), &writer, &mut backend).unwrap();
        assert!(!first.is_empty());

        let second = model.apply(command, &writer, &mut backend).unwrap();
        assert!(second.is_empty());
        assert_eq!(model.state().iso, 800.0);
    }

    #[test]
    fn nudges_clamp_at_capability_bounds() {
        let capabilities = capabilities();
        let mut backend = FakeBackend::new();
        let mut model = crate::model::CameraModel::from_device(capabilities, &mut backend);
        let writer = Writer::Hub;

        model
            .apply(
                CameraCommand::Set(CameraSet {
                    zoom: Some(9.9),
                    focus_pos: Some(0.5),
                    ..CameraSet::default()
                }),
                &writer,
                &mut backend,
            )
            .unwrap();
        let diff = model
            .apply(
                CameraCommand::Nudge(CameraNudge {
                    nudge: NudgeKind::Zoom,
                    delta: 5.0,
                }),
                &writer,
                &mut backend,
            )
            .unwrap();
        assert!((model.state().zoom - 10.0).abs() < 1e-9);
        assert!((diff.changed.zoom.unwrap() - 10.0).abs() < 1e-9);

        let diff = model
            .apply(
                CameraCommand::Nudge(CameraNudge {
                    nudge: NudgeKind::Focus,
                    delta: -1.0,
                }),
                &writer,
                &mut backend,
            )
            .unwrap();
        assert_eq!(model.state().focus_pos, 0.0);
        assert_eq!(diff.changed.focus_pos, Some(0.0));
    }

    #[test]
    fn state_diffs_serialize_for_the_state_changed_event() {
        let capabilities = capabilities();
        let mut backend = FakeBackend::new();
        let mut model = crate::model::CameraModel::from_device(capabilities, &mut backend);

        let diff = model
            .apply(
                CameraCommand::Set(CameraSet {
                    iso: Some(100.0),
                    ..CameraSet::default()
                }),
                &Writer::Hub,
                &mut backend,
            )
            .unwrap();

        let payload = serde_json::to_value(&diff).unwrap();
        assert_eq!(
            payload,
            json!({
                "writer": "hub",
                "changed": { "iso": 100.0, "exposure_mode": "manual" }
            })
        );

        let empty = StateDiff {
            writer: "hub".into(),
            changed: crate::model::ChangedFields::default(),
        };
        assert!(serde_json::to_value(&empty).unwrap()["changed"].is_object());
    }
}
