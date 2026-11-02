use serde::{Deserialize, Serialize};
use zynko_proto::{ErrorCode, ProtocolError};

use crate::backend::CameraBackend;
use crate::model::{
    CameraCommand, CameraModel, CameraSet, ChangedFields, ExposureMode, FocusMode, WbMode, Writer,
};

pub const PROFILE_VERSION: u32 = 1;

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum ApplySection {
    Exposure,
    Wb,
    Focus,
    Lut,
}

impl ApplySection {
    pub fn field_name(self) -> &'static str {
        match self {
            Self::Exposure => "exposure",
            Self::Wb => "wb",
            Self::Focus => "focus",
            Self::Lut => "lut",
        }
    }
}

#[derive(Clone, Debug, Default, Deserialize, PartialEq, Serialize)]
pub struct ExposureSection {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mode: Option<ExposureMode>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub iso: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub shutter_us: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ev: Option<f64>,
}

#[derive(Clone, Debug, Default, Deserialize, PartialEq, Serialize)]
pub struct WbSection {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mode: Option<WbMode>,
    #[serde(default, skip_serializing_if = "Option::is_none", rename = "kelvin")]
    pub kelvin: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tint: Option<f64>,
}

#[derive(Clone, Debug, Default, Deserialize, PartialEq, Serialize)]
pub struct FocusSection {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mode: Option<FocusMode>,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct LutRef {
    pub name: String,
    pub sha256: String,
    pub intensity: f64,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct Profile {
    pub profile_version: u32,
    pub name: String,
    pub apply: Vec<ApplySection>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub exposure: Option<ExposureSection>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wb: Option<WbSection>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub focus: Option<FocusSection>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub lut: Option<LutRef>,
}

impl Profile {
    pub fn validate(&self) -> Result<(), ProtocolError> {
        if self.profile_version != PROFILE_VERSION {
            return Err(ProtocolError {
                code: ErrorCode::BadState,
                field: Some("profile_version".to_string()),
                min: Some(f64::from(PROFILE_VERSION)),
                max: Some(f64::from(PROFILE_VERSION)),
            });
        }
        for section in &self.apply {
            let present = match section {
                ApplySection::Exposure => self.exposure.is_some(),
                ApplySection::Wb => self.wb.is_some(),
                ApplySection::Focus => self.focus.is_some(),
                ApplySection::Lut => self.lut.is_some(),
            };
            if !present {
                return Err(bad_state(section.field_name()));
            }
        }
        if let Some(lut) = &self.lut {
            if !is_sha256_hex(&lut.sha256) {
                return Err(bad_state("lut.sha256"));
            }
            if !(0.0..=1.0).contains(&lut.intensity) {
                return Err(ProtocolError::out_of_range("lut.intensity", 0.0, 1.0));
            }
        }
        Ok(())
    }
}

impl From<&ExposureSection> for CameraSet {
    fn from(section: &ExposureSection) -> Self {
        Self {
            exposure_mode: section.mode,
            iso: section.iso,
            shutter_us: section.shutter_us,
            ev: section.ev,
            ..Self::default()
        }
    }
}

impl From<&WbSection> for CameraSet {
    fn from(section: &WbSection) -> Self {
        Self {
            wb_mode: section.mode,
            wb_kelvin: section.kelvin,
            tint: section.tint,
            ..Self::default()
        }
    }
}

impl From<&FocusSection> for CameraSet {
    fn from(section: &FocusSection) -> Self {
        Self {
            focus_mode: section.mode,
            ..Self::default()
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(tag = "status", rename_all = "snake_case")]
pub enum SectionOutcome {
    Applied { changed: ChangedFields },
    Skipped { field: String },
    NeedsAsset { sha256: String, name: String },
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct SectionResult {
    pub section: ApplySection,
    #[serde(flatten)]
    pub outcome: SectionOutcome,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct ProfileApplyResult {
    pub results: Vec<SectionResult>,
}

impl CameraModel {
    pub fn apply_profile(
        &mut self,
        profile: &Profile,
        writer: &Writer,
        backend: &mut dyn CameraBackend,
        lut_available: &dyn Fn(&str) -> bool,
    ) -> Result<ProfileApplyResult, ProtocolError> {
        profile.validate()?;
        let mut results = Vec::new();
        for section in &profile.apply {
            let outcome = match section {
                ApplySection::Exposure => {
                    let set = CameraSet::from(
                        profile
                            .exposure
                            .as_ref()
                            .expect("validated section presence"),
                    );
                    self.apply_section_set(set, writer, backend)?
                }
                ApplySection::Wb => {
                    let set =
                        CameraSet::from(profile.wb.as_ref().expect("validated section presence"));
                    self.apply_section_set(set, writer, backend)?
                }
                ApplySection::Focus => {
                    let set = CameraSet::from(
                        profile.focus.as_ref().expect("validated section presence"),
                    );
                    self.apply_section_set(set, writer, backend)?
                }
                ApplySection::Lut => {
                    let lut = profile.lut.as_ref().expect("validated section presence");
                    if lut_available(&lut.sha256) {
                        SectionOutcome::Applied {
                            changed: ChangedFields::default(),
                        }
                    } else {
                        SectionOutcome::NeedsAsset {
                            sha256: lut.sha256.clone(),
                            name: lut.name.clone(),
                        }
                    }
                }
            };
            results.push(SectionResult {
                section: *section,
                outcome,
            });
        }
        Ok(ProfileApplyResult { results })
    }

    fn apply_section_set(
        &mut self,
        set: CameraSet,
        writer: &Writer,
        backend: &mut dyn CameraBackend,
    ) -> Result<SectionOutcome, ProtocolError> {
        match self.apply(CameraCommand::Set(set), writer, backend) {
            Ok(diff) => Ok(SectionOutcome::Applied {
                changed: diff.changed,
            }),
            Err(error) if matches!(error.code, ErrorCode::Unsupported | ErrorCode::OutOfRange) => {
                Ok(SectionOutcome::Skipped {
                    field: error.field.unwrap_or_else(|| "unknown".to_string()),
                })
            }
            Err(error) => Err(error),
        }
    }
}

fn bad_state(field: &str) -> ProtocolError {
    ProtocolError {
        code: ErrorCode::BadState,
        field: Some(field.to_string()),
        min: None,
        max: None,
    }
}

fn is_sha256_hex(value: &str) -> bool {
    value.len() == 64 && value.bytes().all(|byte| byte.is_ascii_hexdigit())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::backend::FakeBackend;
    use crate::capabilities::CameraCapabilities;
    use serde_json::json;

    const LUT_SHA: &str = "3b71e5a9c2d4f6081a9e7c3d5b0f2a4e6d8c1b3a5f7e9d0c2b4a6f8e1d3c5b7a";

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

    fn documented_profile_json() -> serde_json::Value {
        json!({
            "profile_version": 1,
            "name": "Sunday service, warm",
            "apply": ["exposure", "wb", "lut"],
            "exposure": { "mode": "manual", "iso": 400, "shutter_us": 10000, "ev": 0.0 },
            "wb": { "mode": "manual", "kelvin": 4800, "tint": 0 },
            "focus": { "mode": "continuous" },
            "lut": { "name": "warm-gentle", "sha256": LUT_SHA, "intensity": 0.8 }
        })
    }

    #[test]
    fn the_documented_profile_fixture_round_trips() {
        let profile: Profile = serde_json::from_value(documented_profile_json()).unwrap();
        assert_eq!(profile.profile_version, 1);
        assert_eq!(profile.name, "Sunday service, warm");
        assert_eq!(
            profile.apply,
            vec![ApplySection::Exposure, ApplySection::Wb, ApplySection::Lut]
        );
        assert_eq!(profile.exposure.as_ref().unwrap().iso, Some(400.0));
        assert_eq!(profile.wb.as_ref().unwrap().kelvin, Some(4800.0));
        assert_eq!(profile.lut.as_ref().unwrap().intensity, 0.8);
        assert_eq!(
            profile.focus.as_ref().unwrap().mode,
            Some(FocusMode::Continuous)
        );

        let reencoded = serde_json::to_value(&profile).unwrap();
        let reparsed: Profile = serde_json::from_value(reencoded.clone()).unwrap();
        assert_eq!(reparsed, profile);
        assert_eq!(reencoded["exposure"]["iso"], json!(400.0));
        assert_eq!(reencoded["wb"]["kelvin"], json!(4800.0));
        assert_eq!(reencoded["wb"]["tint"], json!(0.0));
    }

    #[test]
    fn invalid_versions_and_missing_sections_are_rejected() {
        let mut profile: Profile = serde_json::from_value(documented_profile_json()).unwrap();
        profile.profile_version = 2;
        let error = profile.validate().unwrap_err();
        assert_eq!(error.code, ErrorCode::BadState);
        assert_eq!(error.field.as_deref(), Some("profile_version"));
        assert_eq!(error.min, Some(1.0));

        let mut profile: Profile = serde_json::from_value(documented_profile_json()).unwrap();
        profile.lut = None;
        let error = profile.validate().unwrap_err();
        assert_eq!(error.code, ErrorCode::BadState);
        assert_eq!(error.field.as_deref(), Some("lut"));

        let mut profile: Profile = serde_json::from_value(documented_profile_json()).unwrap();
        profile.exposure = None;
        let error = profile.validate().unwrap_err();
        assert_eq!(error.field.as_deref(), Some("exposure"));
    }

    #[test]
    fn malformed_lut_metadata_is_rejected() {
        let mut profile: Profile = serde_json::from_value(documented_profile_json()).unwrap();
        profile.lut.as_mut().unwrap().sha256 = "abc".to_string();
        let error = profile.validate().unwrap_err();
        assert_eq!(error.code, ErrorCode::BadState);
        assert_eq!(error.field.as_deref(), Some("lut.sha256"));

        let mut profile: Profile = serde_json::from_value(documented_profile_json()).unwrap();
        profile.lut.as_mut().unwrap().intensity = 1.5;
        let error = profile.validate().unwrap_err();
        assert_eq!(error.code, ErrorCode::OutOfRange);
        assert_eq!(error.field.as_deref(), Some("lut.intensity"));
        assert_eq!(error.min, Some(0.0));
        assert_eq!(error.max, Some(1.0));
    }

    #[test]
    fn the_documented_profile_updates_the_authoritative_state() {
        let mut backend = FakeBackend::new();
        let mut model = CameraModel::from_device(capabilities(), &mut backend);
        let profile: Profile = serde_json::from_value(documented_profile_json()).unwrap();

        let result = model
            .apply_profile(&profile, &Writer::Hub, &mut backend, &|_| true)
            .unwrap();

        assert!(
            result
                .results
                .iter()
                .all(|section| matches!(section.outcome, SectionOutcome::Applied { .. }))
        );
        assert_eq!(model.state().iso, 400.0);
        assert_eq!(model.state().shutter_us, 10000.0);
        assert_eq!(model.state().exposure_mode, ExposureMode::Manual);
        assert_eq!(model.state().wb_mode, WbMode::Manual);
        assert_eq!(model.state().wb_kelvin, 4800.0);
        assert_eq!(model.state().tint, 0.0);
    }

    #[test]
    fn capability_gaps_skip_only_the_unrelated_section() {
        let caps = CameraCapabilities {
            manual_focus: false,
            ..capabilities()
        };
        let mut backend = FakeBackend::new();
        let mut model = CameraModel::from_device(caps, &mut backend);

        let profile: Profile = serde_json::from_value(json!({
            "profile_version": 1,
            "name": "partial",
            "apply": ["exposure", "focus", "wb"],
            "exposure": { "iso": 800 },
            "focus": { "mode": "manual" },
            "wb": { "kelvin": 3200 }
        }))
        .unwrap();

        let result = model
            .apply_profile(&profile, &Writer::Hub, &mut backend, &|_| false)
            .unwrap();

        assert!(matches!(
            result.results[0].outcome,
            SectionOutcome::Applied { .. }
        ));
        assert_eq!(model.state().iso, 800.0);
        assert_eq!(model.state().exposure_mode, ExposureMode::Manual);

        assert!(matches!(
            &result.results[1].outcome,
            SectionOutcome::Skipped { field } if field == "focus_mode"
        ));
        assert_eq!(model.state().focus_mode, FocusMode::Auto);

        assert!(matches!(
            result.results[2].outcome,
            SectionOutcome::Applied { .. }
        ));
        assert_eq!(model.state().wb_kelvin, 3200.0);
    }

    #[test]
    fn out_of_range_section_values_are_skipped_not_fatal() {
        let mut backend = FakeBackend::new();
        let mut model = CameraModel::from_device(capabilities(), &mut backend);

        let profile: Profile = serde_json::from_value(json!({
            "profile_version": 1,
            "name": "flagship look",
            "apply": ["exposure", "wb"],
            "exposure": { "iso": 6400 },
            "wb": { "kelvin": 4800 }
        }))
        .unwrap();

        let result = model
            .apply_profile(&profile, &Writer::Hub, &mut backend, &|_| false)
            .unwrap();

        assert!(matches!(
            &result.results[0].outcome,
            SectionOutcome::Skipped { field } if field == "iso"
        ));
        assert_eq!(model.state().iso, capabilities().iso.0);
        assert!(matches!(
            result.results[1].outcome,
            SectionOutcome::Applied { .. }
        ));
        assert_eq!(model.state().wb_kelvin, 4800.0);
    }

    #[test]
    fn missing_lut_assets_are_actionable_and_present_ones_apply() {
        let mut backend = FakeBackend::new();
        let mut model = CameraModel::from_device(capabilities(), &mut backend);
        let profile: Profile = serde_json::from_value(documented_profile_json()).unwrap();

        let result = model
            .apply_profile(&profile, &Writer::Hub, &mut backend, &|_| false)
            .unwrap();
        let lut = result
            .results
            .iter()
            .find(|section| section.section == ApplySection::Lut)
            .unwrap();
        assert!(matches!(
            &lut.outcome,
            SectionOutcome::NeedsAsset { sha256, name }
                if sha256 == LUT_SHA && name == "warm-gentle"
        ));

        let result = model
            .apply_profile(&profile, &Writer::Hub, &mut backend, &|sha| sha == LUT_SHA)
            .unwrap();
        let lut = result
            .results
            .iter()
            .find(|section| section.section == ApplySection::Lut)
            .unwrap();
        assert!(matches!(lut.outcome, SectionOutcome::Applied { .. }));
    }

    #[test]
    fn apply_results_serialize_for_the_protocol_reply() {
        let result = ProfileApplyResult {
            results: vec![
                SectionResult {
                    section: ApplySection::Exposure,
                    outcome: SectionOutcome::Applied {
                        changed: ChangedFields {
                            iso: Some(400.0),
                            ..ChangedFields::default()
                        },
                    },
                },
                SectionResult {
                    section: ApplySection::Focus,
                    outcome: SectionOutcome::Skipped {
                        field: "focus_mode".to_string(),
                    },
                },
                SectionResult {
                    section: ApplySection::Lut,
                    outcome: SectionOutcome::NeedsAsset {
                        sha256: LUT_SHA.to_string(),
                        name: "warm-gentle".to_string(),
                    },
                },
            ],
        };

        assert_eq!(
            serde_json::to_value(&result).unwrap(),
            json!({
                "results": [
                    { "section": "exposure", "status": "applied", "changed": { "iso": 400.0 } },
                    { "section": "focus", "status": "skipped", "field": "focus_mode" },
                    { "section": "lut", "status": "needs_asset", "sha256": LUT_SHA, "name": "warm-gentle" }
                ]
            })
        );
    }
}
