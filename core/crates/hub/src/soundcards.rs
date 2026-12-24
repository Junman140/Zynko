//! The sound desk: soundcards and USB audio interfaces feeding the mixer.
//! This is the sound that goes out on Program. Camera mics stay off it by
//! default; they are for talkback.
//!
//! Soundcards are opened through the operating system's audio (WASAPI on
//! Windows, Core Audio on macOS). The Linux build has no soundcard input
//! yet and says so.

use serde::{Deserialize, Serialize};
use zynko_audio::{ChannelSettings, SoundEngine, SoundInput};

/// A sound input the computer offers.
#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq, Eq)]
pub struct SoundDevice {
    pub name: String,
    pub channels: u16,
    pub sample_rate: u32,
    pub is_default: bool,
    /// Already feeding the mixer.
    pub in_use: bool,
}

/// How a soundcard's inputs become mixer channels.
#[derive(Clone, Copy, Debug, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Layout {
    /// Inputs 1 and 2 as one stereo channel: the desk's main mix.
    #[default]
    Stereo,
    /// Every input as its own mono channel.
    Each,
}

/// A soundcard feeding the mixer, and the mixer channels it feeds.
pub struct OpenCard {
    pub name: String,
    pub channels: Vec<u32>,
    #[cfg(any(windows, target_os = "macos"))]
    _card: zynko_audio::soundcard::Soundcard,
}

/// Every sound input the computer offers, the default first.
pub fn list() -> Vec<SoundDevice> {
    #[cfg(any(windows, target_os = "macos"))]
    {
        zynko_audio::soundcard::list_inputs()
            .into_iter()
            .map(|d| SoundDevice {
                name: d.name,
                channels: d.channels,
                sample_rate: d.sample_rate,
                is_default: d.is_default,
                in_use: false,
            })
            .collect()
    }
    #[cfg(not(any(windows, target_os = "macos")))]
    {
        Vec::new()
    }
}

/// Whether this build can take sound from a soundcard.
pub const SUPPORTED: bool = cfg!(any(windows, target_os = "macos"));

/// The mixer channels a card with `channels` inputs gets in `layout`:
/// (first input, stereo, name).
pub fn plan(card: &str, channels: u16, layout: Layout) -> Vec<(usize, bool, String)> {
    let short = short_name(card);
    match layout {
        Layout::Stereo if channels >= 2 => vec![(0, true, format!("{short} 1-2"))],
        Layout::Stereo => vec![(0, false, short)],
        Layout::Each => (0..channels.max(1) as usize)
            .map(|i| (i, false, format!("{short} {}", i + 1)))
            .collect(),
    }
}

fn short_name(card: &str) -> String {
    // "Line In (2- USB Audio CODEC )" -> "USB Audio CODEC"
    let inner = card
        .split_once('(')
        .and_then(|(_, r)| r.rsplit_once(')').map(|(i, _)| i))
        .unwrap_or(card);
    let inner = inner
        .trim()
        .trim_start_matches(|c: char| c.is_ascii_digit() || c == '-' || c == ' ');
    let s: String = inner.chars().take(18).collect();
    if s.trim().is_empty() {
        "Sound desk".into()
    } else {
        s.trim().to_string()
    }
}

/// Opens `name` and adds its mixer channels. On failure no channel is left
/// behind.
pub fn open(sound: &SoundEngine, name: &str, layout: Layout) -> Result<OpenCard, String> {
    #[cfg(any(windows, target_os = "macos"))]
    {
        use zynko_audio::route::Route;
        use zynko_audio::soundcard::Soundcard;
        let (rate, channels) = Soundcard::rate_of(Some(name))
            .ok_or_else(|| format!("{name} isn't connected any more."))?;
        let mut inputs: Vec<SoundInput> = Vec::new();
        let mut routes = Vec::new();
        for (first, stereo, label) in plan(name, channels, layout) {
            let input = sound.add_input(
                ChannelSettings::line(&label),
                if stereo { 2 } else { 1 },
                rate,
            );
            inputs.push(input.clone());
            routes.push(Route {
                first,
                stereo,
                input,
            });
        }
        match Soundcard::open(Some(name), routes) {
            Ok(card) => Ok(OpenCard {
                name: name.to_string(),
                channels: inputs.iter().map(|i| i.id()).collect(),
                _card: card,
            }),
            Err(e) => {
                for i in &inputs {
                    sound.remove_input(i.id());
                }
                Err(format!("{name} couldn't start ({e})."))
            }
        }
    }
    #[cfg(not(any(windows, target_os = "macos")))]
    {
        let _ = (sound, name, layout, ChannelSettings::line, SoundInput::id);
        Err(
            "Soundcard input works in the Windows hub. This Linux test build can't open one yet."
                .into(),
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stereo_desk_is_one_channel() {
        let p = plan("Line In (2- USB Audio CODEC )", 2, Layout::Stereo);
        assert_eq!(p, vec![(0, true, "USB Audio CODEC 1-2".to_string())]);
    }

    #[test]
    fn each_input_is_its_own_channel() {
        let p = plan("Behringer UMC404HD", 4, Layout::Each);
        assert_eq!(p.len(), 4);
        assert_eq!(p[3], (3, false, "Behringer UMC404HD 4".to_string()));
    }

    #[test]
    fn mono_card() {
        assert_eq!(
            plan("Mic", 1, Layout::Stereo),
            vec![(0, false, "Mic".to_string())]
        );
    }
}
