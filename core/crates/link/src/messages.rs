//! What the phone and the hub say to each other: one JSON object per line.

use serde::{Deserialize, Serialize};

/// The link's version; a phone and hub that disagree say so plainly.
pub const LINK_VERSION: u32 = 1;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum PhoneMsg {
    /// First message on every connection.
    Hello {
        version: u32,
        /// Stable per phone install.
        device_id: String,
        /// What the operator called it, e.g. "Pulpit".
        name: String,
        model: String,
        /// Present once paired; absent asks to pair.
        token: Option<String>,
        /// Random per pairing attempt; mixed into the matching code.
        nonce: String,
    },
    Status(PhoneStatus),
    /// The operator holds or releases Talk.
    Talk {
        on: bool,
    },
    Ping {
        n: u64,
    },
    Pong {
        n: u64,
    },
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PhoneStatus {
    pub battery_percent: Option<u8>,
    pub charging: Option<bool>,
    pub temperature_c: Option<f32>,
    /// Lowest and highest zoom the lens offers (0.5 on an ultra-wide).
    pub zoom_min: f32,
    pub zoom_max: f32,
    pub zoom: f32,
    pub streaming: bool,
    pub width: u32,
    pub height: u32,
    pub fps: u32,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum HubMsg {
    /// Waiting for the hub operator to compare codes and accept.
    Pairing {
        code: String,
    },
    /// Paired and connected: where to send the picture and how.
    Welcome {
        token: Option<String>,
        camera: u32,
        hub_name: String,
        srt_port: u16,
        srt_passphrase: String,
        stream: StreamSettings,
    },
    Rejected {
        reason: String,
    },
    Tally {
        live: bool,
        next: bool,
    },
    Zoom {
        ratio: f32,
    },
    /// The hub operator is talking to this phone (or to everyone).
    Talk {
        on: bool,
    },
    /// Send a key frame now (a receiver just started).
    KeyFrame,
    Ping {
        n: u64,
    },
    Pong {
        n: u64,
    },
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct StreamSettings {
    pub width: u32,
    pub height: u32,
    pub fps: u32,
    pub bitrate_kbps: u32,
    /// "h264" or "hevc".
    pub codec: String,
    /// Seconds between key frames.
    pub key_frame_s: u32,
}

impl Default for StreamSettings {
    fn default() -> Self {
        Self {
            width: 1920,
            height: 1080,
            fps: 30,
            bitrate_kbps: 12_000,
            codec: "h264".into(),
            key_frame_s: 1,
        }
    }
}

/// The code both screens show while pairing. It comes from the hub's
/// certificate and the phone's nonce, so a device in the middle would make
/// the two screens show different codes.
pub fn pairing_code(hub_fingerprint: &str, nonce: &str) -> String {
    use sha2::{Digest, Sha256};
    let d = Sha256::digest(format!(
        "zynko-pair:{}:{nonce}",
        hub_fingerprint.to_lowercase()
    ));
    let n = u32::from_be_bytes([d[0], d[1], d[2], d[3]]) % 1_000_000;
    format!("{n:06}")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn messages_read_as_plain_json() {
        let m = HubMsg::Tally {
            live: true,
            next: false,
        };
        assert_eq!(
            serde_json::to_string(&m).unwrap(),
            r#"{"t":"tally","live":true,"next":false}"#
        );
        let p: PhoneMsg = serde_json::from_str(r#"{"t":"talk","on":true}"#).unwrap();
        assert_eq!(p, PhoneMsg::Talk { on: true });
    }

    #[test]
    fn codes_are_six_digits_and_depend_on_both_sides() {
        let a = pairing_code("ab12", "n1");
        assert_eq!(a.len(), 6);
        assert_eq!(a, pairing_code("AB12", "n1"));
        assert_ne!(a, pairing_code("ab12", "n2"));
        assert_ne!(a, pairing_code("ab13", "n1"));
        // The phone app checks the same value (PairingCodeTest.kt).
        assert_eq!(a, "757438");
    }
}
