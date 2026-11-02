use serde::{Deserialize, Serialize};
use zynko_proto::{ErrorCode, ProtocolError};

use crate::backend::CameraBackend;
use crate::capabilities::CameraCapabilities;

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum FocusMode {
    Auto,
    Continuous,
    Manual,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum ExposureMode {
    Auto,
    Manual,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum WbMode {
    Auto,
    Manual,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Tally {
    Off,
    Preview,
    Program,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct CameraState {
    pub lens: String,
    pub zoom: f64,
    pub focus_mode: FocusMode,
    pub focus_pos: f64,
    pub exposure_mode: ExposureMode,
    pub iso: f64,
    pub shutter_us: f64,
    pub ev: f64,
    pub wb_mode: WbMode,
    pub wb_kelvin: f64,
    pub tint: f64,
    pub exposure_locked: bool,
    pub focus_locked: bool,
    pub wb_locked: bool,
    pub tally: Tally,
}

impl CameraState {
    pub fn from_capabilities(capabilities: &CameraCapabilities) -> Self {
        let lens = capabilities
            .lenses
            .first()
            .expect("a camera reports at least one lens");
        Self {
            lens: lens.id.clone(),
            zoom: lens.zoom.0,
            focus_mode: FocusMode::Auto,
            focus_pos: 0.0,
            exposure_mode: ExposureMode::Auto,
            iso: capabilities.iso.0,
            shutter_us: capabilities.shutter_us.1,
            ev: 0.0,
            wb_mode: WbMode::Auto,
            wb_kelvin: 5600.0_f64.clamp(capabilities.wb_kelvin.0, capabilities.wb_kelvin.1),
            tint: 0.0,
            exposure_locked: false,
            focus_locked: false,
            wb_locked: false,
            tally: Tally::Off,
        }
    }
}

#[derive(Clone, Debug, Default, Deserialize, PartialEq, Serialize)]
pub struct CameraSet {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub lens: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub zoom: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub focus_mode: Option<FocusMode>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub focus_pos: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub exposure_mode: Option<ExposureMode>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub iso: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub shutter_us: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ev: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wb_mode: Option<WbMode>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wb_kelvin: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tint: Option<f64>,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum LockKind {
    Exposure,
    Focus,
    WhiteBalance,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq, Serialize)]
pub struct CameraLock {
    pub lock: LockKind,
    pub on: bool,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum NudgeKind {
    Zoom,
    Focus,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
pub struct CameraNudge {
    pub nudge: NudgeKind,
    pub delta: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub enum CameraCommand {
    Set(CameraSet),
    Lock(CameraLock),
    Nudge(CameraNudge),
    Tally(Tally),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Writer {
    LocalUi,
    Hub,
    Controller(String),
    Ndi,
}

impl Writer {
    pub fn as_str(&self) -> String {
        match self {
            Self::LocalUi => "local_ui".to_string(),
            Self::Hub => "hub".to_string(),
            Self::Controller(id) => format!("controller:{id}"),
            Self::Ndi => "ndi".to_string(),
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct ChangedFields {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub lens: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub zoom: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub focus_mode: Option<FocusMode>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub focus_pos: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub exposure_mode: Option<ExposureMode>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub iso: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub shutter_us: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ev: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wb_mode: Option<WbMode>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wb_kelvin: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tint: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub exposure_locked: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub focus_locked: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wb_locked: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tally: Option<Tally>,
}

impl ChangedFields {
    pub fn is_empty(&self) -> bool {
        *self == Self::default()
    }

    fn between(old: &CameraState, new: &CameraState) -> Self {
        Self {
            lens: (old.lens != new.lens).then(|| new.lens.clone()),
            zoom: (old.zoom != new.zoom).then_some(new.zoom),
            focus_mode: (old.focus_mode != new.focus_mode).then_some(new.focus_mode),
            focus_pos: (old.focus_pos != new.focus_pos).then_some(new.focus_pos),
            exposure_mode: (old.exposure_mode != new.exposure_mode).then_some(new.exposure_mode),
            iso: (old.iso != new.iso).then_some(new.iso),
            shutter_us: (old.shutter_us != new.shutter_us).then_some(new.shutter_us),
            ev: (old.ev != new.ev).then_some(new.ev),
            wb_mode: (old.wb_mode != new.wb_mode).then_some(new.wb_mode),
            wb_kelvin: (old.wb_kelvin != new.wb_kelvin).then_some(new.wb_kelvin),
            tint: (old.tint != new.tint).then_some(new.tint),
            exposure_locked: (old.exposure_locked != new.exposure_locked)
                .then_some(new.exposure_locked),
            focus_locked: (old.focus_locked != new.focus_locked).then_some(new.focus_locked),
            wb_locked: (old.wb_locked != new.wb_locked).then_some(new.wb_locked),
            tally: (old.tally != new.tally).then_some(new.tally),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct StateDiff {
    pub writer: String,
    pub changed: ChangedFields,
}

impl StateDiff {
    pub fn is_empty(&self) -> bool {
        self.changed.is_empty()
    }
}

pub struct CameraModel {
    capabilities: CameraCapabilities,
    state: CameraState,
}

impl CameraModel {
    pub fn new(capabilities: CameraCapabilities, state: CameraState) -> Self {
        Self {
            capabilities,
            state,
        }
    }

    pub fn from_device(capabilities: CameraCapabilities, backend: &mut dyn CameraBackend) -> Self {
        let state = backend.read_state(&capabilities);
        Self::new(capabilities, state)
    }

    pub fn capabilities(&self) -> &CameraCapabilities {
        &self.capabilities
    }

    pub fn state(&self) -> &CameraState {
        &self.state
    }

    pub fn apply(
        &mut self,
        command: CameraCommand,
        writer: &Writer,
        backend: &mut dyn CameraBackend,
    ) -> Result<StateDiff, ProtocolError> {
        let old = self.state.clone();
        match command {
            CameraCommand::Set(mut set) => {
                if set.exposure_mode.is_none() && (set.iso.is_some() || set.shutter_us.is_some()) {
                    set.exposure_mode = Some(ExposureMode::Manual);
                }
                if set.wb_mode.is_none() && (set.wb_kelvin.is_some() || set.tint.is_some()) {
                    set.wb_mode = Some(WbMode::Manual);
                }
                self.validate_set(&set)?;
                let applied = backend.apply_set(&set)?;
                self.merge_applied(&applied);
            }
            CameraCommand::Lock(lock) => {
                backend.apply_lock(lock)?;
                match lock.lock {
                    LockKind::Exposure => self.state.exposure_locked = lock.on,
                    LockKind::Focus => self.state.focus_locked = lock.on,
                    LockKind::WhiteBalance => self.state.wb_locked = lock.on,
                }
            }
            CameraCommand::Nudge(nudge) => {
                let set = self.absolute_set_for_nudge(nudge)?;
                let applied = backend.apply_set(&set)?;
                self.merge_applied(&applied);
            }
            CameraCommand::Tally(tally) => self.state.tally = tally,
        }
        Ok(StateDiff {
            writer: writer.as_str(),
            changed: ChangedFields::between(&old, &self.state),
        })
    }

    fn validate_set(&self, set: &CameraSet) -> Result<(), ProtocolError> {
        let caps = &self.capabilities;
        let target_lens = match &set.lens {
            Some(id) => caps.lens(id).ok_or_else(|| unsupported("lens"))?,
            None => caps
                .lens(&self.state.lens)
                .ok_or_else(|| unsupported("lens"))?,
        };
        if let Some(zoom) = set.zoom {
            check_range("zoom", zoom, target_lens.zoom)?;
        }
        if let Some(iso) = set.iso {
            check_range("iso", iso, caps.iso)?;
        }
        if let Some(shutter_us) = set.shutter_us {
            check_range("shutter_us", shutter_us, caps.shutter_us)?;
        }
        if let Some(ev) = set.ev {
            check_range("ev", ev, (caps.ev.0, caps.ev.1))?;
        }
        if let Some(wb_kelvin) = set.wb_kelvin {
            check_range("wb_kelvin", wb_kelvin, caps.wb_kelvin)?;
        }
        if let Some(focus_mode) = set.focus_mode
            && focus_mode == FocusMode::Manual
            && !caps.manual_focus
        {
            return Err(unsupported("focus_mode"));
        }
        if let Some(focus_pos) = set.focus_pos {
            if !caps.manual_focus {
                return Err(unsupported("focus_pos"));
            }
            check_range("focus_pos", focus_pos, (0.0, 1.0))?;
        }
        Ok(())
    }

    fn absolute_set_for_nudge(&self, nudge: CameraNudge) -> Result<CameraSet, ProtocolError> {
        match nudge.nudge {
            NudgeKind::Zoom => {
                let lens = self
                    .capabilities
                    .lens(&self.state.lens)
                    .ok_or_else(|| unsupported("lens"))?;
                let zoom = (self.state.zoom + nudge.delta).clamp(lens.zoom.0, lens.zoom.1);
                Ok(CameraSet {
                    zoom: Some(zoom),
                    ..CameraSet::default()
                })
            }
            NudgeKind::Focus => {
                if !self.capabilities.manual_focus {
                    return Err(unsupported("focus_pos"));
                }
                let focus_pos = (self.state.focus_pos + nudge.delta).clamp(0.0, 1.0);
                Ok(CameraSet {
                    focus_pos: Some(focus_pos),
                    ..CameraSet::default()
                })
            }
        }
    }

    fn merge_applied(&mut self, applied: &CameraSet) {
        if let Some(lens) = &applied.lens {
            self.state.lens = lens.clone();
        }
        if let Some(zoom) = applied.zoom {
            self.state.zoom = zoom;
        }
        if let Some(focus_mode) = applied.focus_mode {
            self.state.focus_mode = focus_mode;
        }
        if let Some(focus_pos) = applied.focus_pos {
            self.state.focus_pos = focus_pos;
        }
        if let Some(exposure_mode) = applied.exposure_mode {
            self.state.exposure_mode = exposure_mode;
        }
        if let Some(iso) = applied.iso {
            self.state.iso = iso;
        }
        if let Some(shutter_us) = applied.shutter_us {
            self.state.shutter_us = shutter_us;
        }
        if let Some(ev) = applied.ev {
            self.state.ev = ev;
        }
        if let Some(wb_mode) = applied.wb_mode {
            self.state.wb_mode = wb_mode;
        }
        if let Some(wb_kelvin) = applied.wb_kelvin {
            self.state.wb_kelvin = wb_kelvin;
        }
        if let Some(tint) = applied.tint {
            self.state.tint = tint;
        }
    }
}

fn unsupported(field: &str) -> ProtocolError {
    ProtocolError {
        code: ErrorCode::Unsupported,
        field: Some(field.to_string()),
        min: None,
        max: None,
    }
}

fn check_range(field: &str, value: f64, range: (f64, f64)) -> Result<(), ProtocolError> {
    if !value.is_finite() || value < range.0 || value > range.1 {
        Err(ProtocolError::out_of_range(field, range.0, range.1))
    } else {
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn capabilities() -> CameraCapabilities {
        serde_json::from_value(serde_json::json!({
            "lenses": [ { "id": "back-wide", "facing": "back", "zoom": [1.0, 10.0] } ],
            "iso": [50, 3200], "shutter_us": [125, 1000000], "ev": [-3.0, 3.0, 0.33],
            "wb_kelvin": [2500, 10000], "manual_focus": true,
            "formats": [ { "w": 1920, "h": 1080, "fps": [24, 25, 30] } ],
            "outputs": { "ndi": true, "ndi_hx": false, "usb_video": false }
        }))
        .unwrap()
    }

    #[test]
    fn out_of_range_values_report_the_field_and_bounds() {
        let model = CameraModel::new(
            capabilities(),
            CameraState::from_capabilities(&capabilities()),
        );

        for (set, field, min, max) in [
            (
                CameraSet {
                    iso: Some(6400.0),
                    ..CameraSet::default()
                },
                "iso",
                50.0,
                3200.0,
            ),
            (
                CameraSet {
                    shutter_us: Some(50.0),
                    ..CameraSet::default()
                },
                "shutter_us",
                125.0,
                1_000_000.0,
            ),
            (
                CameraSet {
                    ev: Some(4.0),
                    ..CameraSet::default()
                },
                "ev",
                -3.0,
                3.0,
            ),
            (
                CameraSet {
                    wb_kelvin: Some(2000.0),
                    ..CameraSet::default()
                },
                "wb_kelvin",
                2500.0,
                10_000.0,
            ),
            (
                CameraSet {
                    zoom: Some(12.0),
                    ..CameraSet::default()
                },
                "zoom",
                1.0,
                10.0,
            ),
            (
                CameraSet {
                    focus_pos: Some(1.5),
                    ..CameraSet::default()
                },
                "focus_pos",
                0.0,
                1.0,
            ),
        ] {
            let error = model
                .validate_set(&set)
                .expect_err("value outside capability range must fail");
            assert_eq!(error.code, ErrorCode::OutOfRange);
            assert_eq!(error.field.as_deref(), Some(field));
            assert_eq!(error.min, Some(min));
            assert_eq!(error.max, Some(max));
        }
    }

    #[test]
    fn unknown_lenses_and_missing_manual_focus_are_unsupported() {
        let model = CameraModel::new(
            capabilities(),
            CameraState::from_capabilities(&capabilities()),
        );

        let unknown = CameraSet {
            lens: Some("front".into()),
            ..CameraSet::default()
        };
        let error = model.validate_set(&unknown).unwrap_err();
        assert_eq!(error.code, ErrorCode::Unsupported);
        assert_eq!(error.field.as_deref(), Some("lens"));

        let no_manual = CameraCapabilities {
            manual_focus: false,
            ..capabilities()
        };
        let model = CameraModel::new(
            no_manual.clone(),
            CameraState::from_capabilities(&no_manual),
        );
        let error = model
            .validate_set(&CameraSet {
                focus_mode: Some(FocusMode::Manual),
                ..CameraSet::default()
            })
            .unwrap_err();
        assert_eq!(error.code, ErrorCode::Unsupported);
        assert_eq!(error.field.as_deref(), Some("focus_mode"));
    }

    #[test]
    fn in_range_absolute_commands_are_accepted() {
        let model = CameraModel::new(
            capabilities(),
            CameraState::from_capabilities(&capabilities()),
        );

        model
            .validate_set(&CameraSet {
                iso: Some(400.0),
                shutter_us: Some(8333.0),
                wb_kelvin: Some(5600.0),
                zoom: Some(2.0),
                ..CameraSet::default()
            })
            .unwrap();
    }

    #[test]
    fn manual_values_switch_exposure_and_wb_modes_implicitly() {
        use crate::backend::FakeBackend;

        let capabilities = capabilities();
        let mut backend = FakeBackend::new();
        let mut model = CameraModel::from_device(capabilities, &mut backend);
        assert_eq!(model.state().exposure_mode, ExposureMode::Auto);
        assert_eq!(model.state().wb_mode, WbMode::Auto);

        let diff = model
            .apply(
                CameraCommand::Set(CameraSet {
                    iso: Some(400.0),
                    wb_kelvin: Some(4800.0),
                    ..CameraSet::default()
                }),
                &Writer::Hub,
                &mut backend,
            )
            .unwrap();

        assert_eq!(model.state().exposure_mode, ExposureMode::Manual);
        assert_eq!(model.state().wb_mode, WbMode::Manual);
        assert_eq!(diff.changed.exposure_mode, Some(ExposureMode::Manual));
        assert_eq!(diff.changed.wb_mode, Some(WbMode::Manual));

        let diff = model
            .apply(
                CameraCommand::Set(CameraSet {
                    exposure_mode: Some(ExposureMode::Auto),
                    wb_mode: Some(WbMode::Auto),
                    ..CameraSet::default()
                }),
                &Writer::Hub,
                &mut backend,
            )
            .unwrap();
        assert_eq!(model.state().exposure_mode, ExposureMode::Auto);
        assert_eq!(model.state().wb_mode, WbMode::Auto);
        assert_eq!(diff.changed.exposure_mode, Some(ExposureMode::Auto));

        let diff = model
            .apply(
                CameraCommand::Set(CameraSet {
                    ev: Some(0.33),
                    ..CameraSet::default()
                }),
                &Writer::Hub,
                &mut backend,
            )
            .unwrap();
        assert_eq!(model.state().exposure_mode, ExposureMode::Auto);
        assert!(diff.changed.exposure_mode.is_none());
    }
}
