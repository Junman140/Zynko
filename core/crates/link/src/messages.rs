//! What the phone and the hub say to each other: one JSON object per line.

use serde::{Deserialize, Serialize};

/// The link's version; a phone and hub that disagree say so plainly.
pub const LINK_VERSION: u32 = 1;

/// Talkback voice: 16 kHz mono, 16-bit, sent in 20 ms frames.
pub const VOICE_RATE: u32 = 16_000;
pub const VOICE_FRAME: usize = 320;

/// Packs voice samples for a message (little-endian 16-bit, base64).
pub fn encode_voice(samples: &[i16]) -> String {
    use base64::Engine as _;
    let mut bytes = Vec::with_capacity(samples.len() * 2);
    for s in samples {
        bytes.extend_from_slice(&s.to_le_bytes());
    }
    base64::engine::general_purpose::STANDARD.encode(bytes)
}

/// Unpacks voice samples; None if the text isn't valid.
pub fn decode_voice(pcm: &str) -> Option<Vec<i16>> {
    use base64::Engine as _;
    let bytes = base64::engine::general_purpose::STANDARD.decode(pcm).ok()?;
    if bytes.len() % 2 != 0 || bytes.len() > VOICE_FRAME * 2 * 10 {
        return None;
    }
    Some(
        bytes
            .chunks_exact(2)
            .map(|b| i16::from_le_bytes([b[0], b[1]]))
            .collect(),
    )
}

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
    /// The operator's voice while Talk is held (see `encode_voice`).
    Voice {
        seq: u64,
        pcm: String,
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
    /// The phone is held the other way round from how its stream started,
    /// so its picture arrives upside down and the hub turns it. (The phone
    /// can't change its stream's rotation while it's sending.)
    #[serde(default)]
    pub upside_down: bool,
    /// The operator wants this camera's picture mirrored (the selfie feel).
    /// The phone's own preview already shows it that way; the hub flips the
    /// picture to match. The stream itself always carries the true view.
    #[serde(default)]
    pub mirrored: bool,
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
        /// Every address of the hub, so a phone that is also on a cable
        /// (USB tethering) can send its picture over the cable.
        #[serde(default)]
        addresses: Vec<String>,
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
    /// Mirror this camera's picture or not (the hub's camera page switch).
    Mirror {
        on: bool,
    },
    /// The hub operator is talking to this phone (or to everyone).
    Talk {
        on: bool,
    },
    /// The hub operator's voice, or another operator's (see `encode_voice`).
    Voice {
        seq: u64,
        pcm: String,
    },
    /// Send a key frame now (a receiver just started).
    KeyFrame,
    /// Change the picture's size, rate or bitrate (the hub found the phone
    /// couldn't keep up, or can do more).
    Stream {
        stream: StreamSettings,
    },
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
        // The phone app checks the same value (ProtocolTest.kt).
        assert_eq!(a, "757438");
    }

    #[test]
    fn voice_round_trips() {
        let s: Vec<i16> = (0..320)
            .map(|i| (i * 97 % 65_000 - 32_000) as i16)
            .collect();
        assert_eq!(decode_voice(&encode_voice(&s)), Some(s));
        assert_eq!(decode_voice("not base64!"), None);
        // Same vector as the phone app's ProtocolTest.
        assert_eq!(encode_voice(&[1, -2, 300]), "AQD+/ywB");
    }

    #[test]
    fn stream_change_has_the_shape_the_phone_reads() {
        let m = HubMsg::Stream {
            stream: StreamSettings {
                width: 960,
                height: 540,
                fps: 30,
                bitrate_kbps: 4000,
                codec: "h264".into(),
                key_frame_s: 1,
            },
        };
        assert_eq!(
            serde_json::to_string(&m).unwrap(),
            r#"{"t":"stream","stream":{"width":960,"height":540,"fps":30,"bitrate_kbps":4000,"codec":"h264","key_frame_s":1}}"#
        );
    }
}
