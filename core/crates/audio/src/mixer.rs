//! The mixer: channel strips into a stereo stream mix, then the preset
//! chain, the master fader and a limiter so the stream never clips.

use crate::dsp::{Biquad, Coeffs, Compressor, CompressorSettings, DelayLine, Limiter, Smoothed};
use crate::meter::{Meter, MeterReading};
use crate::preset::{Chain, Preset};
use crate::{BLOCK, SAMPLE_RATE, db_to_gain};

/// How long a preset change crossfades.
const PRESET_FADE_BLOCKS: u32 = 50; // 0.5 s
/// Longest lip-sync delay per channel.
pub const MAX_DELAY_MS: f32 = 500.0;

#[derive(Clone, Debug, PartialEq)]
pub struct ChannelSettings {
    pub name: String,
    /// Input gain (trim), -20 to +40 dB.
    pub gain_db: f32,
    /// High-pass cut-off in Hz; 0 turns it off.
    pub high_pass_hz: f32,
    pub low_db: f32,
    pub mid_db: f32,
    pub mid_hz: f32,
    pub high_db: f32,
    pub compressor: Option<CompressorSettings>,
    /// Fader, -inf (below -90) to +10 dB.
    pub fader_db: f32,
    pub mute: bool,
    /// -1 left, 0 centre, 1 right.
    pub pan: f32,
    /// Delays this channel to line its sound up with the picture.
    pub delay_ms: f32,
}

impl ChannelSettings {
    /// A sensible start for a microphone: rumble cut, faders at unity.
    pub fn microphone(name: &str) -> Self {
        Self {
            name: name.to_string(),
            gain_db: 0.0,
            high_pass_hz: 80.0,
            low_db: 0.0,
            mid_db: 0.0,
            mid_hz: 2500.0,
            high_db: 0.0,
            compressor: None,
            fader_db: 0.0,
            mute: false,
            pan: 0.0,
            delay_ms: 0.0,
        }
    }

    /// A line source such as the band desk or a phone's sound: no filter.
    pub fn line(name: &str) -> Self {
        Self {
            high_pass_hz: 0.0,
            ..Self::microphone(name)
        }
    }
}

struct Channel {
    settings: ChannelSettings,
    gain: Smoothed,
    fader: Smoothed,
    pan_l: Smoothed,
    pan_r: Smoothed,
    eq: [[Biquad; 4]; 2],
    compressor: Option<Compressor>,
    delay: [DelayLine; 2],
    meter: Meter,
    scratch: [Vec<f32>; 2],
}

fn pan_gains(pan: f32) -> (f32, f32) {
    // Constant power: centre is -3 dB each side.
    let theta = (pan.clamp(-1.0, 1.0) + 1.0) * std::f32::consts::FRAC_PI_4;
    (theta.cos(), theta.sin())
}

fn eq_coeffs(s: &ChannelSettings) -> [Coeffs; 4] {
    [
        if s.high_pass_hz > 0.0 {
            Coeffs::high_pass(s.high_pass_hz, 0.707)
        } else {
            Coeffs::PASS
        },
        Coeffs::low_shelf(120.0, s.low_db),
        Coeffs::peak(s.mid_hz, 1.0, s.mid_db),
        Coeffs::high_shelf(8000.0, s.high_db),
    ]
}

fn fader_gain(s: &ChannelSettings) -> f32 {
    if s.mute || s.fader_db <= -90.0 {
        0.0
    } else {
        db_to_gain(s.fader_db.min(10.0))
    }
}

fn delay_samples(ms: f32) -> usize {
    (ms.clamp(0.0, MAX_DELAY_MS) / 1000.0 * SAMPLE_RATE as f32).round() as usize
}

impl Channel {
    fn new(settings: ChannelSettings) -> Self {
        let (l, r) = pan_gains(settings.pan);
        let max_delay = delay_samples(MAX_DELAY_MS);
        let d = delay_samples(settings.delay_ms);
        let eq = eq_coeffs(&settings).map(Biquad::new);
        Self {
            gain: Smoothed::new(db_to_gain(settings.gain_db.clamp(-20.0, 40.0)), 20.0),
            fader: Smoothed::new(fader_gain(&settings), 20.0),
            pan_l: Smoothed::new(l, 20.0),
            pan_r: Smoothed::new(r, 20.0),
            eq: [eq, eq],
            compressor: settings.compressor.map(Compressor::new),
            delay: [DelayLine::new(max_delay, d), DelayLine::new(max_delay, d)],
            meter: Meter::new(),
            scratch: [vec![0.0; BLOCK], vec![0.0; BLOCK]],
            settings,
        }
    }

    fn apply(&mut self, s: ChannelSettings) {
        self.gain.set(db_to_gain(s.gain_db.clamp(-20.0, 40.0)));
        self.fader.set(fader_gain(&s));
        let (l, r) = pan_gains(s.pan);
        self.pan_l.set(l);
        self.pan_r.set(r);
        let eq = eq_coeffs(&s);
        for side in &mut self.eq {
            for (f, c) in side.iter_mut().zip(eq) {
                f.set(c);
            }
        }
        match (&mut self.compressor, s.compressor) {
            (Some(c), Some(new)) => c.set(new),
            (slot, new) => *slot = new.map(Compressor::new),
        }
        for d in &mut self.delay {
            d.set_delay(delay_samples(s.delay_ms));
        }
        self.settings = s;
    }

    /// Processes one block of input (one or two channels) and adds it to
    /// the mix.
    fn mix_into(&mut self, input: &[&[f32]], mix_l: &mut [f32], mix_r: &mut [f32]) {
        let [a, b] = &mut self.scratch;
        match input {
            [] => {
                a.fill(0.0);
                b.fill(0.0);
            }
            [mono] => {
                a.copy_from_slice(&mono[..BLOCK]);
                b.copy_from_slice(&mono[..BLOCK]);
            }
            [l, r, ..] => {
                a.copy_from_slice(&l[..BLOCK]);
                b.copy_from_slice(&r[..BLOCK]);
            }
        }
        for i in 0..BLOCK {
            let g = self.gain.step();
            a[i] *= g;
            b[i] *= g;
        }
        for (side, buf) in self.eq.iter_mut().zip([&mut *a, &mut *b]) {
            for f in side.iter_mut() {
                f.process(buf);
            }
        }
        // The input meter shows the level after trim and EQ, before the
        // fader, so it is useful for setting gain.
        self.meter.feed(a);
        if input.len() > 1 {
            self.meter.feed(b);
        }
        if let Some(c) = &mut self.compressor {
            c.process(&mut [&mut a[..], &mut b[..]]);
        }
        self.delay[0].process(a);
        self.delay[1].process(b);
        for i in 0..BLOCK {
            let f = self.fader.step();
            mix_l[i] += a[i] * f * self.pan_l.step();
            mix_r[i] += b[i] * f * self.pan_r.step();
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct MixerReading {
    pub channels: Vec<MeterReading>,
    pub master: MeterReading,
    /// How much the preset's compressor is turning the mix down, in dB.
    pub compression_db: f32,
    /// How much the limiter is turning the mix down, in dB.
    pub limiting_db: f32,
    pub preset: Option<Preset>,
}

pub struct Mixer {
    channels: Vec<Channel>,
    preset: Preset,
    chain: Chain,
    /// The previous preset, still sounding while it fades out.
    fading: Option<(Chain, u32)>,
    master: Smoothed,
    limiter: Limiter,
    meter: Meter,
    fade_l: Vec<f32>,
    fade_r: Vec<f32>,
}

impl Mixer {
    pub fn new(preset: Preset) -> Self {
        Self {
            channels: Vec::new(),
            preset,
            chain: Chain::new(preset.chain()),
            fading: None,
            master: Smoothed::new(1.0, 20.0),
            limiter: Limiter::new(-1.0),
            meter: Meter::new(),
            fade_l: vec![0.0; BLOCK],
            fade_r: vec![0.0; BLOCK],
        }
    }

    /// Adds a channel; returns its index.
    pub fn add_channel(&mut self, settings: ChannelSettings) -> usize {
        self.channels.push(Channel::new(settings));
        self.channels.len() - 1
    }

    pub fn remove_channel(&mut self, index: usize) {
        if index < self.channels.len() {
            self.channels.remove(index);
        }
    }

    pub fn channel(&self, index: usize) -> Option<&ChannelSettings> {
        self.channels.get(index).map(|c| &c.settings)
    }

    pub fn channel_count(&self) -> usize {
        self.channels.len()
    }

    /// Changes a channel; every change glides, so it can be done live.
    pub fn set_channel(&mut self, index: usize, settings: ChannelSettings) {
        if let Some(c) = self.channels.get_mut(index) {
            c.apply(settings);
        }
    }

    pub fn set_master_db(&mut self, db: f32) {
        self.master.set(if db <= -90.0 {
            0.0
        } else {
            db_to_gain(db.min(10.0))
        });
    }

    /// Changes the stream preset with a half-second crossfade.
    pub fn set_preset(&mut self, preset: Preset) {
        if preset == self.preset {
            return;
        }
        let old = std::mem::replace(&mut self.chain, Chain::new(preset.chain()));
        self.fading = Some((old, PRESET_FADE_BLOCKS));
        self.preset = preset;
    }

    pub fn preset(&self) -> Preset {
        self.preset
    }

    /// Mixes one block. `inputs[i]` is channel i's sound: one slice for a
    /// mono source, two for stereo, none for silence. Each slice holds at
    /// least [`BLOCK`] samples. Writes the stereo stream mix.
    pub fn process(&mut self, inputs: &[&[&[f32]]], left: &mut [f32], right: &mut [f32]) {
        let (left, right) = (&mut left[..BLOCK], &mut right[..BLOCK]);
        left.fill(0.0);
        right.fill(0.0);
        for (i, ch) in self.channels.iter_mut().enumerate() {
            ch.mix_into(inputs.get(i).copied().unwrap_or(&[]), left, right);
        }

        match self.fading.take() {
            None => self.chain.process(left, right),
            Some((mut old, blocks_left)) => {
                // Run both presets and crossfade with equal power.
                self.fade_l.copy_from_slice(left);
                self.fade_r.copy_from_slice(right);
                old.process(&mut self.fade_l, &mut self.fade_r);
                self.chain.process(left, right);
                let total = PRESET_FADE_BLOCKS as f32;
                let done = (PRESET_FADE_BLOCKS - blocks_left) as f32;
                for i in 0..BLOCK {
                    let t = ((done + i as f32 / BLOCK as f32) / total).min(1.0);
                    let (fade_out, fade_in) = (
                        (t * std::f32::consts::FRAC_PI_2).cos(),
                        (t * std::f32::consts::FRAC_PI_2).sin(),
                    );
                    left[i] = left[i] * fade_in + self.fade_l[i] * fade_out;
                    right[i] = right[i] * fade_in + self.fade_r[i] * fade_out;
                }
                if blocks_left > 1 {
                    self.fading = Some((old, blocks_left - 1));
                }
            }
        }

        for i in 0..BLOCK {
            let g = self.master.step();
            left[i] *= g;
            right[i] *= g;
        }
        self.limiter.process(left, right);
        self.meter.feed(left);
        self.meter.feed(right);
    }

    pub fn reading(&self) -> MixerReading {
        MixerReading {
            channels: self.channels.iter().map(|c| c.meter.reading()).collect(),
            master: self.meter.reading(),
            compression_db: self.chain.reduction_db(),
            limiting_db: self.limiter.reduction_db,
            preset: Some(self.preset),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::gain_to_db;

    fn sine(freq: f32, amp: f32, blocks: usize) -> Vec<f32> {
        (0..blocks * BLOCK)
            .map(|i| {
                amp * (2.0 * std::f32::consts::PI * freq * i as f32 / SAMPLE_RATE as f32).sin()
            })
            .collect()
    }

    fn run(m: &mut Mixer, inputs: &[Vec<f32>], blocks: usize) -> (Vec<f32>, Vec<f32>) {
        let mut out_l = Vec::new();
        let mut out_r = Vec::new();
        let (mut l, mut r) = (vec![0.0; BLOCK], vec![0.0; BLOCK]);
        for b in 0..blocks {
            let slices: Vec<&[f32]> = inputs.iter().map(|x| &x[b * BLOCK..]).collect();
            let per: Vec<[&[f32]; 1]> = slices.iter().map(|s| [*s]).collect();
            let ins: Vec<&[&[f32]]> = per.iter().map(|p| &p[..]).collect();
            m.process(&ins, &mut l, &mut r);
            out_l.extend_from_slice(&l);
            out_r.extend_from_slice(&r);
        }
        (out_l, out_r)
    }

    fn rms(x: &[f32]) -> f32 {
        (x.iter().map(|v| v * v).sum::<f32>() / x.len() as f32).sqrt()
    }

    fn biggest_step(x: &[f32]) -> f32 {
        x.windows(2)
            .map(|w| (w[1] - w[0]).abs())
            .fold(0.0, f32::max)
    }

    #[test]
    fn a_centred_channel_at_unity_reaches_both_sides() {
        let mut m = Mixer::new(Preset::Flat);
        m.add_channel(ChannelSettings::line("Band"));
        let tone = sine(1000.0, 0.25, 100);
        let (l, r) = run(&mut m, std::slice::from_ref(&tone), 100);
        let expect = rms(&tone) * std::f32::consts::FRAC_1_SQRT_2;
        let tail = 50 * BLOCK..;
        assert!((rms(&l[tail.clone()]) - expect).abs() / expect < 0.02);
        assert!((rms(&r[tail]) - expect).abs() / expect < 0.02);
    }

    #[test]
    fn fader_moves_and_mutes_without_clicks() {
        let mut m = Mixer::new(Preset::Flat);
        let ch = m.add_channel(ChannelSettings::line("Pulpit"));
        let tone = sine(440.0, 0.5, 60);
        let (mut out, _) = run(&mut m, &[tone[..20 * BLOCK].to_vec()], 20);
        let mut s = m.channel(ch).unwrap().clone();
        s.fader_db = -20.0;
        m.set_channel(ch, s.clone());
        out.extend(run(&mut m, &[tone[20 * BLOCK..40 * BLOCK].to_vec()], 20).0);
        s.mute = true;
        m.set_channel(ch, s);
        let (tail, _) = run(&mut m, &[tone[40 * BLOCK..].to_vec()], 20);
        out.extend(&tail);
        // A 440 Hz sine at 0.35 moves at most ~0.02 per sample; a click
        // would be a much bigger jump.
        assert!(biggest_step(&out) < 0.03, "{}", biggest_step(&out));
        assert!(rms(&tail[10 * BLOCK..]) < 1e-6, "muted");
    }

    #[test]
    fn preset_change_crossfades_smoothly() {
        let mut m = Mixer::new(Preset::Music);
        m.add_channel(ChannelSettings::line("Mix"));
        let tone = sine(3200.0, 0.1, 200);
        let (a, _) = run(&mut m, &[tone[..100 * BLOCK].to_vec()], 100);
        m.set_preset(Preset::Preaching);
        let (b, _) = run(&mut m, &[tone[100 * BLOCK..].to_vec()], 100);
        let mut all = a.clone();
        all.extend(&b);
        let tone_step = biggest_step(&tone) * 3.0; // allow the gain change
        assert!(
            biggest_step(&all) < tone_step,
            "{} vs {tone_step}",
            biggest_step(&all)
        );
        assert_eq!(m.preset(), Preset::Preaching);
        // Preaching lifts 3.2 kHz and adds makeup gain: louder at the end.
        assert!(rms(&b[60 * BLOCK..]) > rms(&a[60 * BLOCK..]));
    }

    #[test]
    fn the_stream_never_clips() {
        let mut m = Mixer::new(Preset::Preaching);
        for name in ["A", "B", "C"] {
            let mut s = ChannelSettings::line(name);
            s.fader_db = 10.0;
            m.add_channel(s);
        }
        let hot = sine(150.0, 0.9, 100);
        let (l, r) = run(&mut m, &[hot.clone(), hot.clone(), hot], 100);
        let ceiling = db_to_gain(-1.0) + 1e-6;
        assert!(l.iter().chain(&r).all(|x| x.abs() <= ceiling));
        let reading = m.reading();
        assert!(reading.limiting_db < 0.0, "{reading:?}");
        assert!(reading.master.peak_db <= -0.99);
    }

    #[test]
    fn channel_delay_lines_sound_up_with_the_picture() {
        let mut m = Mixer::new(Preset::Flat);
        let mut s = ChannelSettings::line("Phone");
        s.delay_ms = 40.0;
        m.add_channel(s);
        let mut click = vec![0.0; 10 * BLOCK];
        click[0] = 0.5;
        let (l, _) = run(&mut m, &[click], 10);
        let at = l.iter().position(|x| x.abs() > 0.1).unwrap();
        assert_eq!(at, 1920 + 72, "40 ms plus the limiter's 1.5 ms look-ahead");
    }

    #[test]
    fn meters_read_each_channel() {
        let mut m = Mixer::new(Preset::Flat);
        m.add_channel(ChannelSettings::line("Loud"));
        m.add_channel(ChannelSettings::line("Quiet"));
        run(&mut m, &[sine(1000.0, 0.5, 50), sine(1000.0, 0.05, 50)], 50);
        let r = m.reading();
        assert!((r.channels[0].peak_db + 6.0).abs() < 0.5, "{r:?}");
        assert!((r.channels[1].peak_db + 26.0).abs() < 0.5, "{r:?}");
        assert!(gain_to_db(0.5) > r.master.rms_db);
    }

    #[test]
    fn processing_a_block_is_cheap() {
        let mut m = Mixer::new(Preset::Preaching);
        for i in 0..16 {
            let mut s = ChannelSettings::microphone(&format!("Mic {i}"));
            s.compressor = Some(CompressorSettings {
                threshold_db: -20.0,
                ratio: 3.0,
                attack_ms: 5.0,
                release_ms: 100.0,
                makeup_db: 0.0,
            });
            m.add_channel(s);
        }
        let inputs: Vec<Vec<f32>> = (0..16)
            .map(|i| sine(200.0 + i as f32 * 50.0, 0.2, 100))
            .collect();
        let start = std::time::Instant::now();
        run(&mut m, &inputs, 100);
        let per_block = start.elapsed() / 100;
        eprintln!("16 channels: {per_block:?} per 10 ms block");
        // Generous bound for debug builds on slow machines.
        assert!(per_block < std::time::Duration::from_millis(10));
    }
}
