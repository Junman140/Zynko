//! Buffering for a sound source that runs on its own clock (a soundcard,
//! a phone, an NDI source). Two clocks are never quite equal, so a plain
//! buffer slowly empties or overflows and then clicks. This one reads at a
//! rate that is nudged, by a fraction of a percent, to keep the buffer at
//! its target fill: the drift is absorbed without a sound.

/// Keeps a planar multi-channel ring buffer and reads it with a gently
/// adjusted rate. Not thread-safe by itself; wrap it in a lock or a
/// single-producer queue when the writer is another thread.
pub struct DriftBuffer {
    rings: Vec<Vec<f32>>,
    capacity: usize,
    written: u64,
    read_pos: f64,
    target: f64,
    /// The target as asked for; `target` grows above it for a source that
    /// delivers in big chunks.
    base_target: f64,
    /// Source rate over hub rate.
    base: f64,
    source_rate: u32,
    ratio: f64,
    integral: f64,
    /// The fill, smoothed so a source that delivers in big chunks does not
    /// make the rate wobble.
    smooth_fill: Option<f64>,
    primed: bool,
    /// The last sample handed out on each channel, so a gap fades out
    /// from it instead of jumping to silence.
    last: Vec<f32>,
    /// The last block handed out was silence: fade the next one in.
    silent: bool,
    /// Times the buffer ran dry and played silence.
    pub underruns: u64,
    /// Times it overflowed and skipped ahead.
    pub overflows: u64,
}

/// Largest rate correction: 0.5 %, below what ears notice as pitch.
const MAX_CORRECTION: f64 = 0.005;
/// Samples over which a gap fades out and the sound fades back in.
const FADE: usize = 48;

impl DriftBuffer {
    /// `target_ms` of sound is kept waiting: enough to ride out jitter.
    pub fn new(channels: usize, target_ms: f32) -> Self {
        Self::with_rate(channels, target_ms, crate::SAMPLE_RATE)
    }

    /// For a source at another sample rate (44.1 kHz, 32 kHz…): it is read
    /// at that rate's ratio to the hub's 48 kHz, plus the drift correction.
    pub fn with_rate(channels: usize, target_ms: f32, source_rate: u32) -> Self {
        let rate = source_rate.max(8_000) as f64;
        let base = rate / crate::SAMPLE_RATE as f64;
        let target = (target_ms as f64 / 1000.0 * rate).max(crate::BLOCK as f64 * base);
        // Room for a second of sound, or four times the target.
        let capacity = ((target * 4.0) as usize + crate::BLOCK * 4).max(rate as usize);
        Self {
            rings: vec![vec![0.0; capacity]; channels.max(1)],
            capacity,
            written: 0,
            read_pos: 0.0,
            target,
            base_target: target,
            base,
            source_rate,
            ratio: base,
            integral: 0.0,
            smooth_fill: None,
            primed: false,
            last: vec![0.0; channels.max(1)],
            silent: true,
            underruns: 0,
            overflows: 0,
        }
    }

    pub fn source_rate(&self) -> u32 {
        self.source_rate
    }

    pub fn channels(&self) -> usize {
        self.rings.len()
    }

    /// Samples waiting to be read.
    pub fn fill(&self) -> f64 {
        self.written as f64 - self.read_pos
    }

    /// The current drift correction; above 1 means the source runs fast.
    pub fn ratio(&self) -> f64 {
        self.ratio / self.base
    }

    /// The fill as time, in milliseconds.
    pub fn fill_ms(&self) -> f64 {
        self.fill() / (self.base * crate::SAMPLE_RATE as f64) * 1000.0
    }

    /// Adds sound, one slice per channel (missing channels repeat the first).
    pub fn push(&mut self, planar: &[&[f32]]) {
        let Some(n) = planar.first().map(|c| c.len()) else {
            return;
        };
        for (c, ring) in self.rings.iter_mut().enumerate() {
            let src = planar.get(c).unwrap_or(&planar[0]);
            let mut w = (self.written % self.capacity as u64) as usize;
            for &x in &src[..n] {
                ring[w] = x;
                w = (w + 1) % self.capacity;
            }
        }
        self.written += n as u64;
        // A source that delivers in big chunks needs more waiting, or each
        // gap between chunks empties the buffer.
        let need =
            (1.5 * n as f64 + crate::BLOCK as f64 * self.base).min(self.capacity as f64 / 4.0);
        if need > self.target {
            self.target = need.max(self.base_target);
        }
        if self.fill() > (self.capacity - crate::BLOCK * 2) as f64 {
            // Far too much waiting (the reader stalled): jump to the target.
            self.read_pos = self.written as f64 - self.target;
            self.overflows += 1;
        }
        if !self.primed && self.fill() >= self.target {
            self.primed = true;
        }
    }

    /// Reads one block per channel. Returns false (and writes silence) when
    /// there is not enough sound yet.
    pub fn pull(&mut self, out: &mut [&mut [f32]]) -> bool {
        let n = out.first().map_or(0, |c| c.len());
        let need = n as f64 * self.ratio + 2.0;
        if !self.primed || self.fill() < need {
            // Not enough sound: fade from the last sample to silence over
            // 1 ms, so a network hiccup is a dip, not a click.
            for (c, dst) in out.iter_mut().enumerate() {
                let from = self.last[c.min(self.last.len() - 1)];
                for (i, x) in dst.iter_mut().enumerate() {
                    *x = if i < FADE {
                        from * (1.0 - (i + 1) as f32 / FADE as f32)
                    } else {
                        0.0
                    };
                }
            }
            self.last.fill(0.0);
            self.silent = true;
            if self.primed {
                self.underruns += 1;
                self.primed = false;
                self.integral = 0.0;
                self.smooth_fill = None;
            }
            return false;
        }
        for (c, dst) in out.iter_mut().enumerate() {
            let ring = &self.rings[c.min(self.rings.len() - 1)];
            let mut pos = self.read_pos;
            for x in dst.iter_mut() {
                let i0 = pos.floor();
                let frac = (pos - i0) as f32;
                let i0 = (i0 as u64 % self.capacity as u64) as usize;
                let i1 = (i0 + 1) % self.capacity;
                *x = ring[i0] + (ring[i1] - ring[i0]) * frac;
                pos += self.ratio;
            }
        }
        self.read_pos += n as f64 * self.ratio;
        if self.silent {
            // Coming back after silence: fade in over 1 ms.
            for dst in out.iter_mut() {
                for (i, x) in dst.iter_mut().take(FADE).enumerate() {
                    *x *= (i + 1) as f32 / FADE as f32;
                }
            }
            self.silent = false;
        }
        for (c, dst) in out.iter().enumerate() {
            if let (Some(l), Some(&v)) = (self.last.get_mut(c), dst.last()) {
                *l = v;
            }
        }

        // Steer the read rate toward the target fill (a PI controller on a
        // smoothed fill, so the pitch change is tiny and gradual).
        let fill = self.fill();
        let f = match self.smooth_fill {
            None => fill,
            Some(f) => f + 0.02 * (fill - f),
        };
        self.smooth_fill = Some(f);
        let error = (f - self.target) / self.target;
        self.integral = (self.integral + error * 5e-6).clamp(-MAX_CORRECTION, MAX_CORRECTION);
        self.ratio = self.base
            * (1.0 + (error * 0.004 + self.integral).clamp(-MAX_CORRECTION, MAX_CORRECTION));
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{BLOCK, SAMPLE_RATE};

    /// A source whose clock runs `ppm` parts per million fast or slow,
    /// delivering in its own chunk size, read in hub blocks for `secs`.
    fn drift_run(ppm: f64, chunk: usize, secs: usize) -> (DriftBuffer, Vec<f32>) {
        let mut buf = DriftBuffer::new(1, 40.0);
        let src_rate = SAMPLE_RATE as f64 * (1.0 + ppm / 1e6);
        let mut src_phase = 0.0f64;
        let mut produced = 0.0f64;
        let mut out = Vec::new();
        let mut block = vec![0.0; BLOCK];
        let blocks = secs * SAMPLE_RATE as usize / BLOCK;
        for b in 0..blocks {
            // How many source samples exist by the end of this hub block.
            let due = (b + 1) as f64 * BLOCK as f64 * src_rate / SAMPLE_RATE as f64;
            while produced + chunk as f64 <= due {
                let samples: Vec<f32> = (0..chunk)
                    .map(|_| {
                        let v = (src_phase * 2.0 * std::f64::consts::PI).sin() as f32 * 0.5;
                        src_phase += 440.0 / src_rate;
                        v
                    })
                    .collect();
                buf.push(&[&samples]);
                produced += chunk as f64;
            }
            buf.pull(&mut [&mut block[..]]);
            out.extend_from_slice(&block);
        }
        (buf, out)
    }

    fn biggest_step(x: &[f32]) -> f32 {
        x.windows(2)
            .map(|w| (w[1] - w[0]).abs())
            .fold(0.0, f32::max)
    }

    #[test]
    fn a_fast_source_is_absorbed_without_gaps() {
        // A soundcard 300 ppm fast, delivering 256-sample chunks, for 10 min.
        let (buf, out) = drift_run(300.0, 256, 600);
        assert_eq!(buf.underruns, 0);
        assert_eq!(buf.overflows, 0);
        assert!((buf.ratio() - 1.0003).abs() < 0.0003, "{}", buf.ratio());
        // After priming, the 440 Hz tone is continuous: no clicks.
        let settled = &out[SAMPLE_RATE as usize..];
        assert!(biggest_step(settled) < 0.03, "{}", biggest_step(settled));
    }

    #[test]
    fn a_slow_source_is_absorbed_without_gaps() {
        let (buf, out) = drift_run(-300.0, 480, 600);
        assert_eq!(buf.underruns, 0);
        assert_eq!(buf.overflows, 0);
        let settled = &out[SAMPLE_RATE as usize..];
        assert!(biggest_step(settled) < 0.03);
        assert!((buf.fill() - 1920.0).abs() < 480.0, "fill {}", buf.fill());
    }

    #[test]
    fn a_gap_in_the_source_fades_instead_of_clicking() {
        let mut buf = DriftBuffer::new(1, 40.0);
        let mut out = Vec::new();
        let mut block = vec![0.0; BLOCK];
        let mut phase = 0.0f32;
        for b in 0..300 {
            // The source stops for 100 ms, twice.
            if !(100..110).contains(&b) && !(200..210).contains(&b) {
                let chunk: Vec<f32> = (0..BLOCK)
                    .map(|_| {
                        phase += 440.0 / 48_000.0;
                        0.5 * (phase * std::f32::consts::TAU).sin()
                    })
                    .collect();
                buf.push(&[&chunk]);
            }
            buf.pull(&mut [&mut block[..]]);
            out.extend_from_slice(&block);
        }
        assert_eq!(buf.underruns, 2);
        // A 440 Hz tone at 0.5 moves at most ~0.03 per sample; a jump to
        // silence would be up to 0.5.
        assert!(biggest_step(&out) < 0.04, "{}", biggest_step(&out));
    }

    #[test]
    fn a_source_sending_big_chunks_gets_a_deeper_buffer() {
        // Some senders deliver 100 ms at a time.
        let (buf, out) = drift_run(-500.0, 4800, 300);
        assert_eq!(buf.underruns, 0);
        assert!(biggest_step(&out[5 * SAMPLE_RATE as usize..]) < 0.03);
    }

    #[test]
    fn a_44_1_khz_source_comes_out_at_48_khz() {
        let mut buf = DriftBuffer::with_rate(1, 40.0, 44_100);
        let mut phase = 0.0f64;
        let mut out = Vec::new();
        let mut block = vec![0.0; BLOCK];
        // 441 source samples per 10 ms.
        for _ in 0..6000 {
            let chunk: Vec<f32> = (0..441)
                .map(|_| {
                    phase += 1000.0 / 44_100.0;
                    (phase * 2.0 * std::f64::consts::PI).sin() as f32
                })
                .collect();
            buf.push(&[&chunk]);
            buf.pull(&mut [&mut block[..]]);
            out.extend_from_slice(&block);
        }
        assert_eq!(buf.underruns, 0);
        // Count rising zero crossings over the last 5 s: 1 kHz → ~5000.
        let tail = &out[out.len() - 5 * SAMPLE_RATE as usize..];
        let crossings = tail
            .windows(2)
            .filter(|w| w[0] < 0.0 && w[1] >= 0.0)
            .count();
        assert!((crossings as i64 - 5000).abs() <= 5, "{crossings}");
    }

    #[test]
    fn plays_silence_until_enough_is_waiting() {
        let mut buf = DriftBuffer::new(2, 40.0);
        let mut l = vec![1.0; BLOCK];
        let mut r = vec![1.0; BLOCK];
        assert!(!buf.pull(&mut [&mut l, &mut r]));
        assert!(l.iter().all(|x| *x == 0.0));
        for _ in 0..5 {
            buf.push(&[&vec![0.25; 480]]);
        }
        assert!(buf.pull(&mut [&mut l, &mut r]));
        assert!(r[0] < 0.01, "fades in after silence");
        assert!(
            r[FADE..].iter().all(|x| (*x - 0.25).abs() < 1e-6),
            "mono fills both"
        );
    }
}
