//! Level meters: peak with a falling hold, and short-term loudness (RMS
//! over 300 ms), both in dBFS, as broadcast meters show them.

use crate::{SAMPLE_RATE, gain_to_db};

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct MeterReading {
    pub peak_db: f32,
    pub rms_db: f32,
    /// Something reached full scale in the last 2 seconds.
    pub clipped: bool,
}

#[derive(Clone, Debug)]
pub struct Meter {
    peak: f32,
    mean_square: f32,
    rms_coef: f32,
    fall_per_sample: f32,
    clip_hold: u32,
}

impl Default for Meter {
    fn default() -> Self {
        Self::new()
    }
}

impl Meter {
    pub fn new() -> Self {
        Self {
            peak: 0.0,
            mean_square: 0.0,
            rms_coef: (-1.0 / (0.3 * SAMPLE_RATE as f32)).exp(),
            // Peak falls 20 dB a second.
            fall_per_sample: 10f32.powf(-20.0 / 20.0 / SAMPLE_RATE as f32),
            clip_hold: 0,
        }
    }

    pub fn feed(&mut self, samples: &[f32]) {
        for &x in samples {
            let a = x.abs();
            self.peak = if a > self.peak {
                a
            } else {
                self.peak * self.fall_per_sample
            };
            self.mean_square = x * x + self.rms_coef * (self.mean_square - x * x);
            if a >= 0.999 {
                self.clip_hold = 2 * SAMPLE_RATE;
            }
        }
        self.clip_hold = self.clip_hold.saturating_sub(samples.len() as u32);
    }

    pub fn reading(&self) -> MeterReading {
        MeterReading {
            peak_db: gain_to_db(self.peak),
            rms_db: gain_to_db(self.mean_square.sqrt()),
            clipped: self.clip_hold > 0,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_a_sine_correctly() {
        let mut m = Meter::new();
        let x: Vec<f32> = (0..SAMPLE_RATE)
            .map(|i| 0.5 * (i as f32 * 0.1).sin())
            .collect();
        m.feed(&x);
        let r = m.reading();
        assert!((r.peak_db + 6.02).abs() < 0.2, "{r:?}");
        assert!((r.rms_db + 9.03).abs() < 0.3, "{r:?}");
        assert!(!r.clipped);
    }

    #[test]
    fn peak_falls_and_clip_is_held() {
        let mut m = Meter::new();
        m.feed(&[1.0]);
        assert!(m.reading().clipped);
        m.feed(&vec![0.0; SAMPLE_RATE as usize]);
        let r = m.reading();
        assert!((r.peak_db + 20.0).abs() < 0.5, "{r:?}");
        assert!(r.clipped, "held for 2 s");
        m.feed(&vec![0.0; SAMPLE_RATE as usize + 10]);
        assert!(!m.reading().clipped);
    }
}
