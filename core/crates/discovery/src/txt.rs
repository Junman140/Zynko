use std::collections::HashMap;
use std::fmt;

use serde::{Deserialize, Serialize};
use zynko_proto::PROTOCOL_VERSION;

pub const TEXT_ID: &str = "id";
pub const TEXT_NAME: &str = "name";
pub const TEXT_PLATFORM: &str = "platform";
pub const TEXT_MODEL: &str = "model";
pub const TEXT_PROTO: &str = "proto";
pub const TEXT_CAPS: &str = "caps";
pub const TEXT_NDI: &str = "ndi";
pub const TEXT_PAIRED: &str = "paired";
pub const TEXT_SECURE: &str = "secure";
pub const TEXT_FINGERPRINT: &str = "fp";

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Platform {
    Ios,
    Android,
}

impl Platform {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Ios => "ios",
            Self::Android => "android",
        }
    }

    fn parse(value: &str) -> Result<Self, TxtError> {
        match value {
            "ios" => Ok(Self::Ios),
            "android" => Ok(Self::Android),
            other => Err(TxtError::BadValue {
                field: TEXT_PLATFORM,
                value: other.to_string(),
            }),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeviceIdentity {
    pub id: String,
    pub name: String,
}

#[derive(Clone, Debug, PartialEq)]
pub struct CameraAnnouncement {
    pub identity: DeviceIdentity,
    pub platform: Platform,
    pub model: String,
    pub caps: Vec<String>,
    pub ndi_name: String,
    pub paired: bool,
    pub secure: bool,
    pub fingerprint: Option<String>,
}

impl CameraAnnouncement {
    pub fn to_txt(&self) -> Vec<(String, String)> {
        vec![
            (TEXT_ID.to_string(), self.identity.id.clone()),
            (TEXT_NAME.to_string(), self.identity.name.clone()),
            (
                TEXT_PLATFORM.to_string(),
                self.platform.as_str().to_string(),
            ),
            (TEXT_MODEL.to_string(), self.model.clone()),
            (TEXT_PROTO.to_string(), PROTOCOL_VERSION.to_string()),
            (TEXT_CAPS.to_string(), self.caps.join(",")),
            (TEXT_NDI.to_string(), self.ndi_name.clone()),
            (
                TEXT_PAIRED.to_string(),
                if self.paired { "1" } else { "0" }.to_string(),
            ),
            (
                TEXT_SECURE.to_string(),
                if self.secure { "1" } else { "0" }.to_string(),
            ),
            if let Some(fingerprint) = &self.fingerprint {
                (TEXT_FINGERPRINT.to_string(), fingerprint.clone())
            } else {
                (TEXT_FINGERPRINT.to_string(), String::new())
            },
        ]
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct CameraTxt {
    pub id: String,
    pub name: String,
    pub platform: Platform,
    pub model: String,
    pub proto: u16,
    pub caps: Vec<String>,
    pub ndi_name: String,
    pub paired: bool,
    pub secure: bool,
    pub fingerprint: Option<String>,
}

impl CameraTxt {
    pub fn from_properties(properties: &HashMap<String, String>) -> Result<Self, TxtError> {
        Ok(Self {
            id: required(properties, TEXT_ID)?,
            name: required(properties, TEXT_NAME)?,
            platform: Platform::parse(&required(properties, TEXT_PLATFORM)?)?,
            model: required(properties, TEXT_MODEL)?,
            proto: parse_proto(&required(properties, TEXT_PROTO)?)?,
            caps: required(properties, TEXT_CAPS)?
                .split(',')
                .map(str::trim)
                .filter(|part| !part.is_empty())
                .map(str::to_string)
                .collect(),
            ndi_name: required(properties, TEXT_NDI)?,
            paired: match required(properties, TEXT_PAIRED)?.as_str() {
                "1" => true,
                "0" => false,
                other => {
                    return Err(TxtError::BadValue {
                        field: TEXT_PAIRED,
                        value: other.to_string(),
                    });
                }
            },
            secure: match properties.get(TEXT_SECURE).map(String::as_str) {
                Some("1") => true,
                Some("0") | None => false,
                Some(other) => {
                    return Err(TxtError::BadValue {
                        field: TEXT_SECURE,
                        value: other.to_string(),
                    });
                }
            },
            fingerprint: properties
                .get(TEXT_FINGERPRINT)
                .filter(|value| !value.is_empty())
                .cloned(),
        })
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct HubAnnouncement {
    pub identity: DeviceIdentity,
}

impl HubAnnouncement {
    pub fn to_txt(&self) -> Vec<(String, String)> {
        vec![
            (TEXT_ID.to_string(), self.identity.id.clone()),
            (TEXT_NAME.to_string(), self.identity.name.clone()),
            (TEXT_PROTO.to_string(), PROTOCOL_VERSION.to_string()),
        ]
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HubTxt {
    pub id: String,
    pub name: String,
    pub proto: u16,
}

impl HubTxt {
    pub fn from_properties(properties: &HashMap<String, String>) -> Result<Self, TxtError> {
        Ok(Self {
            id: required(properties, TEXT_ID)?,
            name: required(properties, TEXT_NAME)?,
            proto: parse_proto(&required(properties, TEXT_PROTO)?)?,
        })
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum TxtError {
    MissingField(&'static str),
    BadValue { field: &'static str, value: String },
}

impl fmt::Display for TxtError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::MissingField(field) => write!(formatter, "missing TXT field {field}"),
            Self::BadValue { field, value } => {
                write!(formatter, "invalid TXT field {field}: {value}")
            }
        }
    }
}

impl std::error::Error for TxtError {}

fn required(properties: &HashMap<String, String>, field: &'static str) -> Result<String, TxtError> {
    properties
        .get(field)
        .cloned()
        .ok_or(TxtError::MissingField(field))
}

fn parse_proto(value: &str) -> Result<u16, TxtError> {
    value.parse::<u16>().map_err(|_| TxtError::BadValue {
        field: TEXT_PROTO,
        value: value.to_string(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn announcement() -> CameraAnnouncement {
        CameraAnnouncement {
            identity: DeviceIdentity {
                id: "8f14e45f-ceea-467f-a1d6-1f7a3b2c9d01".to_string(),
                name: "Sanctuary cam 1".to_string(),
            },
            platform: Platform::Android,
            model: "Pixel 8".to_string(),
            caps: vec![
                "ndi".to_string(),
                "ndihx".to_string(),
                "usbout".to_string(),
                "lut".to_string(),
            ],
            ndi_name: "Zynko Cam 1".to_string(),
            paired: false,
            secure: true,
            fingerprint: Some("ab".repeat(32)),
        }
    }

    #[test]
    fn camera_announcement_round_trips_through_txt_properties() {
        let announcement = announcement();
        let properties: HashMap<String, String> = announcement.to_txt().into_iter().collect();

        let parsed = CameraTxt::from_properties(&properties).unwrap();
        assert_eq!(parsed.id, announcement.identity.id);
        assert_eq!(parsed.name, announcement.identity.name);
        assert_eq!(parsed.platform, Platform::Android);
        assert_eq!(parsed.model, "Pixel 8");
        assert_eq!(parsed.proto, PROTOCOL_VERSION);
        assert_eq!(parsed.caps, vec!["ndi", "ndihx", "usbout", "lut"]);
        assert_eq!(parsed.ndi_name, "Zynko Cam 1");
        assert!(!parsed.paired);
        assert!(parsed.secure);
        assert_eq!(parsed.fingerprint, announcement.fingerprint);
    }

    #[test]
    fn missing_and_malformed_fields_are_actionable() {
        let mut properties: HashMap<String, String> = announcement().to_txt().into_iter().collect();

        properties.remove(TEXT_MODEL);
        assert_eq!(
            CameraTxt::from_properties(&properties),
            Err(TxtError::MissingField(TEXT_MODEL))
        );

        let mut properties: HashMap<String, String> = announcement().to_txt().into_iter().collect();
        properties.insert(TEXT_PROTO.to_string(), "one".to_string());
        assert!(matches!(
            CameraTxt::from_properties(&properties),
            Err(TxtError::BadValue {
                field: TEXT_PROTO,
                ..
            })
        ));

        let mut properties: HashMap<String, String> = announcement().to_txt().into_iter().collect();
        properties.insert(TEXT_PAIRED.to_string(), "maybe".to_string());
        assert!(matches!(
            CameraTxt::from_properties(&properties),
            Err(TxtError::BadValue {
                field: TEXT_PAIRED,
                ..
            })
        ));

        let mut properties: HashMap<String, String> = announcement().to_txt().into_iter().collect();
        properties.insert(TEXT_PLATFORM.to_string(), "windows".to_string());
        assert!(matches!(
            CameraTxt::from_properties(&properties),
            Err(TxtError::BadValue {
                field: TEXT_PLATFORM,
                ..
            })
        ));
    }

    #[test]
    fn future_protocol_versions_still_parse_for_the_device_list() {
        let mut properties: HashMap<String, String> = announcement().to_txt().into_iter().collect();
        properties.insert(TEXT_PROTO.to_string(), "2".to_string());

        let parsed = CameraTxt::from_properties(&properties).unwrap();
        assert_eq!(parsed.proto, 2);
    }

    #[test]
    fn hub_announcement_round_trips() {
        let announcement = HubAnnouncement {
            identity: DeviceIdentity {
                id: "hub-1".to_string(),
                name: "Booth hub".to_string(),
            },
        };
        let properties: HashMap<String, String> = announcement.to_txt().into_iter().collect();
        let parsed = HubTxt::from_properties(&properties).unwrap();

        assert_eq!(
            parsed,
            HubTxt {
                id: "hub-1".to_string(),
                name: "Booth hub".to_string(),
                proto: PROTOCOL_VERSION,
            }
        );
    }

    #[test]
    fn empty_caps_field_means_no_optional_capabilities() {
        let mut properties: HashMap<String, String> = announcement().to_txt().into_iter().collect();
        properties.insert(TEXT_CAPS.to_string(), String::new());

        let parsed = CameraTxt::from_properties(&properties).unwrap();
        assert!(parsed.caps.is_empty());
    }
}
