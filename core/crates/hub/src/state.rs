//! What the hub's screens read: one snapshot of everything, and the
//! commands they send. Both are plain data, so they cross into the app
//! as JSON.

use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
pub struct HubState {
    pub name: String,
    /// Addresses phones can type in to reach the hub.
    pub addresses: Vec<String>,
    pub link_port: u16,
    pub program: ProgramState,
    pub inputs: Vec<InputState>,
    /// Phones waiting for the operator to compare codes.
    pub pairing: Vec<PairRequest>,
    pub sound: SoundState,
    /// Capture cards, webcams and NDI sources that can be added now.
    pub available: Vec<AvailableSource>,
    /// The person model for auto tracking was found.
    pub tracking_ready: bool,
    /// Soundcards and USB audio interfaces this computer offers.
    pub sound_devices: Vec<crate::soundcards::SoundDevice>,
    /// This build can open a soundcard (Windows and macOS).
    pub soundcard_supported: bool,
    /// Plain-words problems to show, newest last (for example a missing
    /// NDI runtime or FFmpeg).
    pub problems: Vec<String>,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
pub struct ProgramState {
    pub live: Option<u32>,
    pub next: Option<u32>,
    pub fps: f32,
    pub frames: u64,
    pub skipped: u64,
    /// Program is faded to black.
    pub black: bool,
}

#[derive(Clone, Copy, Debug, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum InputKind {
    #[default]
    Phone,
    TestPattern,
    Ndi,
    Capture,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
pub struct InputState {
    pub id: u32,
    pub name: String,
    pub kind: InputKind,
    /// Picture arriving now.
    pub connected: bool,
    pub live: bool,
    pub next: bool,
    /// Frames a second that really arrived in the last few seconds.
    pub fps: f32,
    pub height: u32,
    /// Share of the sound that arrived, 0 to 100.
    pub sound_percent: f32,
    pub battery_percent: Option<u8>,
    pub temperature_c: Option<f32>,
    pub zoom: f32,
    pub zoom_min: f32,
    pub zoom_max: f32,
    /// The operator at this camera is holding Talk.
    pub talking: bool,
    /// The picture is shown mirrored (the camera's mirror switch).
    #[serde(default)]
    pub mirrored: bool,
    /// Auto tracking on this camera, when it is on.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tracking: Option<crate::tracking::TrackState>,
}

/// A source the hub can see but hasn't added.
#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
pub struct AvailableSource {
    pub kind: InputKind,
    /// Pass back in `AddSource`: a device number or the full NDI name.
    pub key: String,
    pub name: String,
    pub info: String,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
pub struct PairRequest {
    pub device_id: String,
    pub name: String,
    pub model: String,
    pub code: String,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
pub struct SoundState {
    pub preset: String,
    pub master_db: f32,
    pub master_peak_db: f32,
    pub master_rms_db: f32,
    pub compression_db: f32,
    pub channels: Vec<ChannelState>,
    /// The hub operator is talking to all cameras.
    pub talk_all: bool,
    /// Why talkback can't use this computer's microphone or speakers.
    #[serde(default)]
    pub talkback_problem: Option<String>,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
pub struct ChannelState {
    pub id: u32,
    pub name: String,
    /// The camera this sound comes from, if any.
    pub input: Option<u32>,
    /// "desk" for a soundcard (the sound that goes out), "camera" for a
    /// camera's own mic (off by default: cameras are for talkback).
    pub source: String,
    pub fader_db: f32,
    pub mute: bool,
    pub gain_db: f32,
    pub high_pass_hz: f32,
    pub low_db: f32,
    pub mid_db: f32,
    pub mid_hz: f32,
    pub high_db: f32,
    pub leveller: bool,
    pub pan: f32,
    pub delay_ms: f32,
    pub peak_db: f32,
    pub rms_db: f32,
    pub clipped: bool,
}

/// Everything the screens can ask the hub to do.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(tag = "do", rename_all = "snake_case")]
pub enum HubCommand {
    Preview {
        input: u32,
    },
    Cut,
    Auto {
        frames: u32,
    },
    FadeToBlack {
        frames: u32,
    },
    AcceptPhone {
        device_id: String,
    },
    RejectPhone {
        device_id: String,
    },
    ForgetPhone {
        device_id: String,
    },
    Zoom {
        input: u32,
        ratio: f32,
    },
    /// The camera's "Mirror picture" switch.
    Mirror {
        input: u32,
        on: bool,
    },
    TalkAll {
        on: bool,
    },
    Talk {
        input: u32,
        on: bool,
    },
    Fader {
        channel: u32,
        db: f32,
    },
    Mute {
        channel: u32,
        on: bool,
    },
    Preset {
        name: String,
    },
    MasterDb {
        db: f32,
    },
    /// Add a capture card, webcam or NDI source from `available`.
    /// Feed a soundcard into the mixer.
    AddSoundcard {
        name: String,
        #[serde(default)]
        layout: crate::soundcards::Layout,
    },
    RemoveSoundcard {
        name: String,
    },
    AddSource {
        kind: InputKind,
        key: String,
    },
    /// Take a capture card, webcam or NDI source out.
    RemoveInput {
        input: u32,
    },
    /// Turn auto tracking on or off for a camera, or change how it follows.
    Track {
        input: u32,
        set: crate::tracking::TrackSettings,
    },
    /// Give a tracked person a name, such as "Pastor".
    NamePerson {
        input: u32,
        person: u64,
        name: String,
    },
    /// Change any of a sound channel's settings.
    Channel {
        channel: u32,
        set: crate::channel::ChannelEdit,
    },
    /// One-tap clean-up for what is plugged in: Speech, Singing,
    /// Instrument or Line.
    ChannelPreset {
        channel: u32,
        name: String,
    },
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn commands_read_as_plain_json() {
        let c: HubCommand = serde_json::from_str(r#"{"do":"preview","input":2}"#).unwrap();
        assert_eq!(c, HubCommand::Preview { input: 2 });
        let c: HubCommand = serde_json::from_str(r#"{"do":"cut"}"#).unwrap();
        assert_eq!(c, HubCommand::Cut);
        assert_eq!(
            serde_json::to_string(&HubCommand::Fader {
                channel: 1,
                db: -6.0
            })
            .unwrap(),
            r#"{"do":"fader","channel":1,"db":-6.0}"#
        );
    }
}
