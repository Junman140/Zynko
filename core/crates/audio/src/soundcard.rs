//! Sound from a soundcard or USB audio interface (the church's sound desk),
//! through the operating system's audio system: WASAPI on Windows, Core
//! Audio on macOS, ALSA on Linux. Each route sends one channel, or a pair,
//! of the card into a mixer channel.

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};

use crate::route::{Deinterleaver, Route};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeviceInfo {
    pub name: String,
    pub channels: u16,
    pub sample_rate: u32,
    pub is_default: bool,
}

#[derive(Debug)]
pub enum SoundcardError {
    NoDevice(String),
    Config(String),
    Stream(String),
}

impl std::fmt::Display for SoundcardError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            SoundcardError::NoDevice(n) => write!(f, "no sound input called {n:?}"),
            SoundcardError::Config(e) => {
                write!(f, "the sound input's settings could not be read: {e}")
            }
            SoundcardError::Stream(e) => write!(f, "the sound input could not start: {e}"),
        }
    }
}

impl std::error::Error for SoundcardError {}

fn device_name(d: &cpal::Device) -> String {
    d.description()
        .map(|x| x.name().to_string())
        .unwrap_or_else(|_| "Unnamed input".into())
}

/// Every sound input the computer offers, the default first.
pub fn list_inputs() -> Vec<DeviceInfo> {
    let host = cpal::default_host();
    let default = host.default_input_device().map(|d| device_name(&d));
    let mut out: Vec<DeviceInfo> = host
        .input_devices()
        .map(|it| {
            it.filter_map(|d| {
                let cfg = d.default_input_config().ok()?;
                let name = device_name(&d);
                Some(DeviceInfo {
                    is_default: default.as_deref() == Some(&name),
                    name,
                    channels: cfg.channels(),
                    sample_rate: cfg.sample_rate(),
                })
            })
            .collect()
        })
        .unwrap_or_default();
    out.sort_by_key(|d| !d.is_default);
    out
}

/// A running soundcard. Sound flows until it is dropped.
pub struct Soundcard {
    _stream: cpal::Stream,
    pub info: DeviceInfo,
}

impl Soundcard {
    /// Opens the input called `name` (or the default) at its own rate and
    /// channel count. The mixer inputs in `routes` must have been added at
    /// the card's rate; [`Soundcard::rate_of`] says what that is.
    pub fn open(name: Option<&str>, routes: Vec<Route>) -> Result<Self, SoundcardError> {
        let host = cpal::default_host();
        let device = match name {
            None => host
                .default_input_device()
                .ok_or_else(|| SoundcardError::NoDevice("default".into()))?,
            Some(n) => host
                .input_devices()
                .map_err(|e| SoundcardError::NoDevice(e.to_string()))?
                .find(|d| device_name(d) == n)
                .ok_or_else(|| SoundcardError::NoDevice(n.into()))?,
        };
        let cfg = device
            .default_input_config()
            .map_err(|e| SoundcardError::Config(e.to_string()))?;
        let info = DeviceInfo {
            name: device_name(&device),
            channels: cfg.channels(),
            sample_rate: cfg.sample_rate(),
            is_default: name.is_none(),
        };
        let channels = cfg.channels() as usize;
        let rate = cfg.sample_rate();
        let format = cfg.sample_format();
        let config: cpal::StreamConfig = cfg.into();
        let mut deinterleave = Deinterleaver::new(channels, rate, routes);
        let on_error = |e: cpal::Error| eprintln!("sound input: {e}");
        let stream = match format {
            cpal::SampleFormat::F32 => device.build_input_stream(
                config,
                move |data: &[f32], _: &_| deinterleave.feed(data.iter().copied()),
                on_error,
                None,
            ),
            cpal::SampleFormat::I16 => device.build_input_stream(
                config,
                move |data: &[i16], _: &_| {
                    deinterleave.feed(data.iter().map(|&s| s as f32 / 32768.0))
                },
                on_error,
                None,
            ),
            cpal::SampleFormat::I32 => device.build_input_stream(
                config,
                move |data: &[i32], _: &_| {
                    deinterleave.feed(data.iter().map(|&s| s as f32 / 2_147_483_648.0))
                },
                on_error,
                None,
            ),
            other => {
                return Err(SoundcardError::Config(format!(
                    "{other:?} samples are not supported"
                )));
            }
        }
        .map_err(|e| SoundcardError::Stream(e.to_string()))?;
        stream
            .play()
            .map_err(|e| SoundcardError::Stream(e.to_string()))?;
        Ok(Self {
            _stream: stream,
            info,
        })
    }

    /// The rate and channel count the named input (or the default) runs at.
    pub fn rate_of(name: Option<&str>) -> Option<(u32, u16)> {
        list_inputs()
            .into_iter()
            .find(|d| match name {
                None => d.is_default,
                Some(n) => d.name == n,
            })
            .map(|d| (d.sample_rate, d.channels))
    }
}
