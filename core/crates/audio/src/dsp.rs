//! Building blocks: smoothed values, filters, a compressor, a limiter and a
//! delay line. All of them work in place on one block at a time.

use crate::{SAMPLE_RATE, db_to_gain};

/// A value that glides to its target over a fixed time, so a moved fader
/// or a changed gain never makes a step (a click) in the sound.
#[derive(Clone, Copy, Debug)]
pub struct Smoothed {
    current: f32,
    target: f32,
    step: f32,
    steps_left: u32,
    ramp: u32,
}

impl Smoothed {
    pub fn new(value: f32, ramp_ms: f32) -> Self {
        Self {
            current: value,
            target: value,
            step: 0.0,
            steps_left: 0,
            ramp: ((ramp_ms / 1000.0) * SAMPLE_RATE as f32).max(1.0) as u32,
        }
    }

    pub fn set(&mut self, target: f32) {
        if target == self.target {
            return;
        }
        self.target = target;
        self.steps_left = self.ramp;
        self.step = (target - self.current) / self.ramp as f32;
    }

    /// Jumps straight to `value`, for setup before any sound flows.
    pub fn reset(&mut self, value: f32) {
        self.current = value;
        self.target = value;
        self.steps_left = 0;
    }

    #[inline]
    pub fn step(&mut self) -> f32 {
        if self.steps_left > 0 {
            self.steps_left -= 1;
            self.current = if self.steps_left == 0 {
                self.target
            } else {
                self.current + self.step
            };
        }
        self.current
    }

    pub fn value(&self) -> f32 {
        self.current
    }

    pub fn target(&self) -> f32 {
        self.target
    }

    pub fn settled(&self) -> bool {
        self.steps_left == 0
    }
}

/// Biquad coefficients (RBJ audio EQ cookbook), normalised so a0 = 1.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Coeffs {
    b0: f32,
    b1: f32,
    b2: f32,
    a1: f32,
    a2: f32,
}

impl Coeffs {
    pub const PASS: Self = Self {
        b0: 1.0,
        b1: 0.0,
        b2: 0.0,
        a1: 0.0,
        a2: 0.0,
    };

    fn norm(b0: f32, b1: f32, b2: f32, a0: f32, a1: f32, a2: f32) -> Self {
        Self {
            b0: b0 / a0,
            b1: b1 / a0,
            b2: b2 / a0,
            a1: a1 / a0,
            a2: a2 / a0,
        }
    }

    fn w0(freq: f32) -> (f32, f32) {
        let w = 2.0 * std::f32::consts::PI * freq.clamp(10.0, 20_000.0) / SAMPLE_RATE as f32;
        (w.sin(), w.cos())
    }

    pub fn high_pass(freq: f32, q: f32) -> Self {
        let (s, c) = Self::w0(freq);
        let alpha = s / (2.0 * q);
        Self::norm(
            (1.0 + c) / 2.0,
            -(1.0 + c),
            (1.0 + c) / 2.0,
            1.0 + alpha,
            -2.0 * c,
            1.0 - alpha,
        )
    }

    pub fn peak(freq: f32, q: f32, gain_db: f32) -> Self {
        let (s, c) = Self::w0(freq);
        let a = 10f32.powf(gain_db / 40.0);
        let alpha = s / (2.0 * q);
        Self::norm(
            1.0 + alpha * a,
            -2.0 * c,
            1.0 - alpha * a,
            1.0 + alpha / a,
            -2.0 * c,
            1.0 - alpha / a,
        )
    }

    pub fn low_shelf(freq: f32, gain_db: f32) -> Self {
        let (s, c) = Self::w0(freq);
        let a = 10f32.powf(gain_db / 40.0);
        let alpha = s / 2.0 * std::f32::consts::SQRT_2;
        let k = 2.0 * a.sqrt() * alpha;
        Self::norm(
            a * ((a + 1.0) - (a - 1.0) * c + k),
            2.0 * a * ((a - 1.0) - (a + 1.0) * c),
            a * ((a + 1.0) - (a - 1.0) * c - k),
            (a + 1.0) + (a - 1.0) * c + k,
            -2.0 * ((a - 1.0) + (a + 1.0) * c),
            (a + 1.0) + (a - 1.0) * c - k,
        )
    }

    pub fn high_shelf(freq: f32, gain_db: f32) -> Self {
        let (s, c) = Self::w0(freq);
        let a = 10f32.powf(gain_db / 40.0);
        let alpha = s / 2.0 * std::f32::consts::SQRT_2;
        let k = 2.0 * a.sqrt() * alpha;
        Self::norm(
            a * ((a + 1.0) + (a - 1.0) * c + k),
            -2.0 * a * ((a - 1.0) + (a + 1.0) * c),
            a * ((a + 1.0) + (a - 1.0) * c - k),
            (a + 1.0) - (a - 1.0) * c + k,
            2.0 * ((a - 1.0) - (a + 1.0) * c),
            (a + 1.0) - (a - 1.0) * c - k,
        )
    }
}

/// One biquad filter on one channel (transposed direct form II).
/// New coefficients are blended in over a block so EQ moves are smooth.
#[derive(Clone, Copy, Debug)]
pub struct Biquad {
    c: Coeffs,
    next: Option<Coeffs>,
    z1: f32,
    z2: f32,
}

impl Default for Biquad {
    fn default() -> Self {
        Self::new(Coeffs::PASS)
    }
}

impl Biquad {
    pub fn new(c: Coeffs) -> Self {
        Self {
            c,
            next: None,
            z1: 0.0,
            z2: 0.0,
        }
    }

    pub fn set(&mut self, c: Coeffs) {
        if c != self.c {
            self.next = Some(c);
        }
    }

    #[inline]
    fn tick(&mut self, c: &Coeffs, x: f32) -> f32 {
        let y = c.b0 * x + self.z1;
        self.z1 = c.b1 * x - c.a1 * y + self.z2;
        self.z2 = c.b2 * x - c.a2 * y;
        y
    }

    pub fn process(&mut self, buf: &mut [f32]) {
        match self.next.take() {
            None => {
                let c = self.c;
                for x in buf.iter_mut() {
                    *x = self.tick(&c, *x);
                }
            }
            Some(n) => {
                // Blend the coefficients across this block.
                let len = buf.len().max(1) as f32;
                let o = self.c;
                for (i, x) in buf.iter_mut().enumerate() {
                    let t = (i + 1) as f32 / len;
                    let c = Coeffs {
                        b0: o.b0 + (n.b0 - o.b0) * t,
                        b1: o.b1 + (n.b1 - o.b1) * t,
                        b2: o.b2 + (n.b2 - o.b2) * t,
                        a1: o.a1 + (n.a1 - o.a1) * t,
                        a2: o.a2 + (n.a2 - o.a2) * t,
                    };
                    *x = self.tick(&c, *x);
                }
                self.c = n;
            }
        }
        // Flush tiny values so silence never costs CPU (denormals).
        if self.z1.abs() < 1e-20 {
            self.z1 = 0.0;
        }
        if self.z2.abs() < 1e-20 {
            self.z2 = 0.0;
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct CompressorSettings {
    pub threshold_db: f32,
    pub ratio: f32,
    pub attack_ms: f32,
    pub release_ms: f32,
    pub makeup_db: f32,
}

/// A feed-forward compressor that works on the louder of the linked
/// channels, so a stereo image does not wander.
#[derive(Clone, Debug)]
pub struct Compressor {
    s: CompressorSettings,
    env_db: f32,
    attack: f32,
    release: f32,
    makeup: Smoothed,
    /// Gain reduction at the end of the last block, in dB (0 or negative).
    pub reduction_db: f32,
}

fn coef(ms: f32) -> f32 {
    (-1.0 / ((ms.max(0.1) / 1000.0) * SAMPLE_RATE as f32)).exp()
}

impl Compressor {
    pub fn new(s: CompressorSettings) -> Self {
        Self {
            s,
            env_db: -120.0,
            attack: coef(s.attack_ms),
            release: coef(s.release_ms),
            makeup: Smoothed::new(db_to_gain(s.makeup_db), 50.0),
            reduction_db: 0.0,
        }
    }

    pub fn set(&mut self, s: CompressorSettings) {
        self.s = s;
        self.attack = coef(s.attack_ms);
        self.release = coef(s.release_ms);
        self.makeup.set(db_to_gain(s.makeup_db));
    }

    pub fn process(&mut self, channels: &mut [&mut [f32]]) {
        let n = channels.first().map_or(0, |c| c.len());
        for i in 0..n {
            let peak = channels.iter().map(|c| c[i].abs()).fold(0.0, f32::max);
            let level_db = crate::gain_to_db(peak);
            let k = if level_db > self.env_db {
                self.attack
            } else {
                self.release
            };
            self.env_db = level_db + k * (self.env_db - level_db);
            let over = self.env_db - self.s.threshold_db;
            let reduction = if over > 0.0 {
                -over * (1.0 - 1.0 / self.s.ratio.max(1.0))
            } else {
                0.0
            };
            let g = db_to_gain(reduction) * self.makeup.step();
            for c in channels.iter_mut() {
                c[i] *= g;
            }
            self.reduction_db = reduction;
        }
    }
}

/// A look-ahead peak limiter: nothing leaves above the ceiling, and the
/// gain moves smoothly so it never crackles.
#[derive(Clone, Debug)]
pub struct Limiter {
    ceiling: f32,
    delay: [DelayLine; 2],
    gain: f32,
    release: f32,
    window: Vec<f32>,
    pos: usize,
    pub reduction_db: f32,
}

impl Limiter {
    /// 1.5 ms look-ahead.
    const AHEAD: usize = 72;

    pub fn new(ceiling_db: f32) -> Self {
        Self {
            ceiling: db_to_gain(ceiling_db),
            delay: [
                DelayLine::new(Self::AHEAD, Self::AHEAD),
                DelayLine::new(Self::AHEAD, Self::AHEAD),
            ],
            gain: 1.0,
            release: coef(80.0),
            window: vec![0.0; Self::AHEAD],
            pos: 0,
            reduction_db: 0.0,
        }
    }

    pub fn set_ceiling(&mut self, ceiling_db: f32) {
        self.ceiling = db_to_gain(ceiling_db);
    }

    pub fn process(&mut self, left: &mut [f32], right: &mut [f32]) {
        let attack = coef(0.5);
        for i in 0..left.len() {
            let peak = left[i].abs().max(right[i].abs());
            self.window[self.pos] = peak;
            self.pos = (self.pos + 1) % Self::AHEAD;
            // Loudest sample in the look-ahead window decides the gain.
            let loudest = self.window.iter().copied().fold(0.0, f32::max);
            let want = if loudest > self.ceiling {
                self.ceiling / loudest
            } else {
                1.0
            };
            let k = if want < self.gain {
                attack
            } else {
                self.release
            };
            self.gain = want + k * (self.gain - want);
            let l = self.delay[0].tick(left[i]);
            let r = self.delay[1].tick(right[i]);
            // Hard safety net for the attack's first samples.
            left[i] = (l * self.gain).clamp(-self.ceiling, self.ceiling);
            right[i] = (r * self.gain).clamp(-self.ceiling, self.ceiling);
        }
        self.reduction_db = crate::gain_to_db(self.gain).min(0.0);
    }
}

/// A delay line in whole samples, for lip-sync and look-ahead. A changed
/// delay is reached by gliding, which bends pitch slightly for a moment
/// rather than clicking.
#[derive(Clone, Debug)]
pub struct DelayLine {
    buf: Vec<f32>,
    write: usize,
    delay: Smoothed,
}

impl DelayLine {
    pub fn new(max_samples: usize, delay_samples: usize) -> Self {
        Self {
            buf: vec![0.0; max_samples + 2],
            write: 0,
            delay: Smoothed::new(delay_samples.min(max_samples) as f32, 200.0),
        }
    }

    pub fn set_delay(&mut self, samples: usize) {
        let max = (self.buf.len() - 2) as f32;
        self.delay.set((samples as f32).min(max));
    }

    pub fn delay_samples(&self) -> f32 {
        self.delay.target()
    }

    #[inline]
    pub fn tick(&mut self, x: f32) -> f32 {
        let len = self.buf.len();
        self.buf[self.write] = x;
        let d = self.delay.step();
        let read = self.write as f32 - d;
        let read = if read < 0.0 { read + len as f32 } else { read };
        let i0 = read.floor() as usize % len;
        let i1 = (i0 + 1) % len;
        let frac = read - read.floor();
        self.write = (self.write + 1) % len;
        // Read a fraction of a sample later while the delay glides.
        self.buf[i0] * (1.0 - frac) + self.buf[i1] * frac
    }

    pub fn process(&mut self, buf: &mut [f32]) {
        for x in buf.iter_mut() {
            *x = self.tick(*x);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{BLOCK, gain_to_db};

    fn sine(freq: f32, amp: f32, n: usize) -> Vec<f32> {
        (0..n)
            .map(|i| {
                amp * (2.0 * std::f32::consts::PI * freq * i as f32 / SAMPLE_RATE as f32).sin()
            })
            .collect()
    }

    fn rms(x: &[f32]) -> f32 {
        (x.iter().map(|v| v * v).sum::<f32>() / x.len() as f32).sqrt()
    }

    /// Level of `freq` through a filter, in dB, after it settles.
    fn response(c: Coeffs, freq: f32) -> f32 {
        let mut f = Biquad::new(c);
        let mut x = sine(freq, 0.5, SAMPLE_RATE as usize / 2);
        f.process(&mut x);
        let tail = &x[x.len() / 2..];
        gain_to_db(rms(tail) / (0.5 / std::f32::consts::SQRT_2))
    }

    #[test]
    fn smoothed_reaches_target_without_jumping() {
        let mut s = Smoothed::new(0.0, 10.0);
        s.set(1.0);
        let mut last = 0.0;
        for _ in 0..480 {
            let v = s.step();
            assert!(v - last < 0.01, "a step of {}", v - last);
            last = v;
        }
        assert_eq!(s.value(), 1.0);
        assert!(s.settled());
    }

    #[test]
    fn high_pass_cuts_rumble_and_keeps_voice() {
        let c = Coeffs::high_pass(100.0, 0.707);
        assert!(response(c, 30.0) < -18.0);
        assert!(response(c, 1000.0).abs() < 0.5);
    }

    #[test]
    fn peak_and_shelves_boost_where_asked() {
        assert!((response(Coeffs::peak(3000.0, 1.0, 6.0), 3000.0) - 6.0).abs() < 0.5);
        assert!(response(Coeffs::peak(3000.0, 1.0, 6.0), 200.0).abs() < 0.5);
        assert!((response(Coeffs::low_shelf(150.0, -6.0), 40.0) + 6.0).abs() < 1.0);
        assert!((response(Coeffs::high_shelf(8000.0, 4.0), 16000.0) - 4.0).abs() < 1.0);
    }

    #[test]
    fn eq_changes_do_not_click() {
        let mut f = Biquad::new(Coeffs::PASS);
        let mut x = sine(500.0, 0.5, BLOCK * 4);
        let (a, b) = x.split_at_mut(BLOCK * 2);
        f.process(a);
        f.set(Coeffs::peak(500.0, 1.0, 9.0));
        f.process(b);
        let biggest_step = x
            .windows(2)
            .map(|w| (w[1] - w[0]).abs())
            .fold(0.0, f32::max);
        // A 500 Hz sine at 9 dB more never moves more than ~0.1 per sample.
        assert!(biggest_step < 0.15, "{biggest_step}");
    }

    #[test]
    fn compressor_reduces_loud_and_leaves_quiet() {
        let s = CompressorSettings {
            threshold_db: -20.0,
            ratio: 4.0,
            attack_ms: 5.0,
            release_ms: 100.0,
            makeup_db: 0.0,
        };
        let mut c = Compressor::new(s);
        let mut loud = sine(1000.0, 1.0, SAMPLE_RATE as usize);
        c.process(&mut [&mut loud[..]]);
        let out_db = gain_to_db(rms(&loud[loud.len() / 2..]) * std::f32::consts::SQRT_2);
        // 0 dBFS peak, 20 dB over at 4:1 -> about 15 dB down.
        assert!((out_db + 15.0).abs() < 2.0, "{out_db}");
        let mut c = Compressor::new(s);
        let mut quiet = sine(1000.0, 0.05, SAMPLE_RATE as usize);
        let before = rms(&quiet);
        c.process(&mut [&mut quiet[..]]);
        assert!((rms(&quiet) - before).abs() < 1e-3);
    }

    #[test]
    fn limiter_holds_the_ceiling() {
        let mut lim = Limiter::new(-1.0);
        let mut l = sine(200.0, 2.0, SAMPLE_RATE as usize);
        let mut r = l.clone();
        for (a, b) in l.chunks_mut(BLOCK).zip(r.chunks_mut(BLOCK)) {
            lim.process(a, b);
        }
        let ceiling = crate::db_to_gain(-1.0);
        assert!(l.iter().chain(&r).all(|x| x.abs() <= ceiling + 1e-6));
        assert!(rms(&l[l.len() / 2..]) > 0.5, "still loud, just not over");
    }

    #[test]
    fn delay_line_delays_exactly() {
        let mut d = DelayLine::new(4800, 480);
        let mut x = vec![0.0; 2000];
        x[0] = 1.0;
        d.process(&mut x);
        assert_eq!(x.iter().position(|v| *v > 0.5), Some(480));
    }
}
