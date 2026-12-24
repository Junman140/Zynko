//! The Zynko hub's sound engine.
//!
//! Everything here runs in fixed 10 ms blocks at 48 kHz and allocates
//! nothing once running, so it can sit on a real-time audio thread. Every
//! setting a person can move (fader, gain, EQ, preset) glides to its new
//! value instead of jumping, which is what keeps changes click-free.

pub mod dsp;
pub mod engine;
pub mod meter;
pub mod mixer;
pub mod preset;
pub mod resample;
pub mod route;
#[cfg(feature = "soundcard")]
pub mod soundcard;
pub mod wav;

pub use engine::{AudioSink, NETWORK_BUFFER_MS, SoundEngine, SoundInput, SoundStats};
pub use meter::{Meter, MeterReading};
pub use mixer::{ChannelSettings, Mixer, MixerReading};
pub use preset::Preset;
pub use resample::DriftBuffer;
pub use route::{Deinterleaver, Route};
pub use wav::WavSink;

/// The hub's one sample rate.
pub const SAMPLE_RATE: u32 = 48_000;
/// Samples per channel in one processing block: 10 ms.
pub const BLOCK: usize = 480;

pub fn db_to_gain(db: f32) -> f32 {
    if db <= -120.0 {
        0.0
    } else {
        10f32.powf(db / 20.0)
    }
}

pub fn gain_to_db(gain: f32) -> f32 {
    if gain <= 1e-6 {
        -120.0
    } else {
        20.0 * gain.log10()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn db_round_trips() {
        for db in [-60.0, -6.0, 0.0, 6.0] {
            assert!((gain_to_db(db_to_gain(db)) - db).abs() < 1e-3);
        }
        assert_eq!(db_to_gain(-200.0), 0.0);
        assert!((db_to_gain(-6.0206) - 0.5).abs() < 1e-4);
    }
}
