//! One sound channel's full settings as the screens see them, and the
//! one-tap channel presets ("what is plugged in here").

use serde::{Deserialize, Serialize};
use zynko_audio::ChannelSettings;
use zynko_audio::dsp::CompressorSettings;

/// A channel's settings, every field optional when sent: only the fields
/// given change.
#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
pub struct ChannelEdit {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    /// Input trim, -20 to +40 dB.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub gain_db: Option<f32>,
    /// Rumble cut in Hz; 0 turns it off.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub high_pass_hz: Option<f32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub low_db: Option<f32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mid_db: Option<f32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mid_hz: Option<f32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub high_db: Option<f32>,
    /// Evens out loud and soft.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub leveller: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub fader_db: Option<f32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mute: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pan: Option<f32>,
    /// Lip-sync delay, 0 to 500 ms.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub delay_ms: Option<f32>,
}

/// The leveller every channel preset uses when it is on.
fn leveller(voice: bool) -> CompressorSettings {
    if voice {
        CompressorSettings {
            threshold_db: -22.0,
            ratio: 3.0,
            attack_ms: 8.0,
            release_ms: 160.0,
            makeup_db: 4.0,
        }
    } else {
        CompressorSettings {
            threshold_db: -16.0,
            ratio: 2.0,
            attack_ms: 20.0,
            release_ms: 250.0,
            makeup_db: 2.0,
        }
    }
}

pub fn apply(s: &mut ChannelSettings, e: &ChannelEdit) {
    if let Some(v) = &e.name {
        s.name = v.clone();
    }
    if let Some(v) = e.gain_db {
        s.gain_db = v.clamp(-20.0, 40.0);
    }
    if let Some(v) = e.high_pass_hz {
        s.high_pass_hz = v.clamp(0.0, 400.0);
    }
    if let Some(v) = e.low_db {
        s.low_db = v.clamp(-15.0, 15.0);
    }
    if let Some(v) = e.mid_db {
        s.mid_db = v.clamp(-15.0, 15.0);
    }
    if let Some(v) = e.mid_hz {
        s.mid_hz = v.clamp(200.0, 8000.0);
    }
    if let Some(v) = e.high_db {
        s.high_db = v.clamp(-15.0, 15.0);
    }
    if let Some(on) = e.leveller {
        s.compressor = on.then(|| leveller(s.high_pass_hz >= 60.0));
    }
    if let Some(v) = e.fader_db {
        s.fader_db = v.clamp(-90.0, 10.0);
    }
    if let Some(v) = e.mute {
        s.mute = v;
    }
    if let Some(v) = e.pan {
        s.pan = v.clamp(-1.0, 1.0);
    }
    if let Some(v) = e.delay_ms {
        s.delay_ms = v.clamp(0.0, zynko_audio::mixer::MAX_DELAY_MS);
    }
}

/// Names of the one-tap channel presets, in screen order.
pub const CHANNEL_PRESETS: [&str; 4] = ["Speech", "Singing", "Instrument", "Line"];

/// Set the clean-up for what is plugged into this channel. Keeps its name,
/// level, mute, pan and delay.
pub fn channel_preset(s: &mut ChannelSettings, name: &str) -> bool {
    let (hp, low, mid, mid_hz, high, comp) = match name.to_ascii_lowercase().as_str() {
        // Pastor, MC, prayer: rumble cut, a little clarity, levelled.
        "speech" => (100.0, -2.0, 1.5, 3000.0, 0.0, Some(leveller(true))),
        // Lead singer or choir mic: less cut, a touch of air, gentle level.
        "singing" => (80.0, 0.0, 1.0, 3500.0, 1.5, Some(leveller(false))),
        // Keyboard, guitar, drums mic: full range, nothing added.
        "instrument" => (40.0, 0.0, 0.0, 2500.0, 0.0, None),
        // Band desk, playback PC, phone sound: untouched.
        "line" => (0.0, 0.0, 0.0, 2500.0, 0.0, None),
        _ => return false,
    };
    s.high_pass_hz = hp;
    s.low_db = low;
    s.mid_db = mid;
    s.mid_hz = mid_hz;
    s.high_db = high;
    s.compressor = comp;
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn edits_change_only_given_fields() {
        let mut s = ChannelSettings::microphone("Pastor");
        apply(
            &mut s,
            &serde_json::from_str(r#"{"fader_db":-6,"pan":5,"delay_ms":900}"#).unwrap(),
        );
        assert_eq!(s.fader_db, -6.0);
        assert_eq!(s.pan, 1.0); // clamped
        assert_eq!(s.delay_ms, 500.0); // clamped
        assert_eq!(s.name, "Pastor");
        assert_eq!(s.high_pass_hz, 80.0);
    }

    #[test]
    fn presets_keep_level_and_name() {
        let mut s = ChannelSettings::microphone("Choir");
        s.fader_db = -4.0;
        s.delay_ms = 120.0;
        assert!(channel_preset(&mut s, "Speech"));
        assert_eq!(s.high_pass_hz, 100.0);
        assert!(s.compressor.is_some());
        assert_eq!(
            (s.fader_db, s.delay_ms, s.name.as_str()),
            (-4.0, 120.0, "Choir")
        );
        assert!(channel_preset(&mut s, "line"));
        assert!(s.compressor.is_none());
        assert!(!channel_preset(&mut s, "loud"));
    }
}
