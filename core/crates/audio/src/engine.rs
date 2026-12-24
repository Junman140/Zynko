//! The sound engine: a thread that, every 10 ms, takes a block from each
//! input's buffer, mixes it and hands the stream mix to every output
//! (NDI Program, a recording, a virtual sound device).

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use parking_lot::Mutex;

use crate::mixer::{ChannelSettings, Mixer, MixerReading};
use crate::preset::Preset;
use crate::resample::DriftBuffer;
use crate::{BLOCK, SAMPLE_RATE};

/// Where the stream mix goes. Called on the sound thread every 10 ms, so
/// it must not wait on anything slow.
pub trait AudioSink: Send {
    fn send(&mut self, left: &[f32], right: &[f32]);
}

/// A sound source feeding the mixer. Push sound into it from whichever
/// thread delivers it (a soundcard callback, an NDI receiver).
#[derive(Clone)]
pub struct SoundInput {
    id: u32,
    buffer: Arc<Mutex<DriftBuffer>>,
    buffer_ms: f32,
}

impl SoundInput {
    pub fn id(&self) -> u32 {
        self.id
    }

    /// One slice per channel, all the same length, at the rate given when
    /// the input was added.
    pub fn push(&self, planar: &[&[f32]]) {
        self.buffer.lock().push(planar);
    }

    /// Like [`push`](Self::push), for a source that says its rate with each
    /// block (NDI does). A changed rate restarts this input's buffer.
    pub fn push_at(&self, sample_rate: u32, planar: &[&[f32]]) {
        let mut b = self.buffer.lock();
        if b.source_rate() != sample_rate && sample_rate >= 8_000 {
            *b = DriftBuffer::with_rate(b.channels(), self.buffer_ms, sample_rate);
        }
        b.push(planar);
    }

    pub fn underruns(&self) -> u64 {
        self.buffer.lock().underruns
    }

    pub fn fill_ms(&self) -> f64 {
        self.buffer.lock().fill_ms()
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct SoundStats {
    pub blocks: u64,
    /// Blocks that started more than 5 ms late.
    pub late_blocks: u64,
}

struct Input {
    id: u32,
    channels: usize,
    buffer: Arc<Mutex<DriftBuffer>>,
    scratch: Vec<Vec<f32>>,
}

struct State {
    mixer: Mixer,
    inputs: Vec<Input>,
    sinks: Vec<Box<dyn AudioSink>>,
    next_id: u32,
}

struct Shared {
    state: Mutex<State>,
    stop: AtomicBool,
    blocks: AtomicU64,
    late: AtomicU64,
}

pub struct SoundEngine {
    shared: Arc<Shared>,
    thread: Option<JoinHandle<()>>,
}

/// How much sound each input keeps waiting, to ride out network jitter.
const INPUT_BUFFER_MS: f32 = 60.0;

/// Sound that comes over Wi-Fi or a cable from a phone arrives in bursts,
/// so it gets a deeper buffer. The picture is held back by the same amount
/// (the channel's delay) to keep lip-sync.
pub const NETWORK_BUFFER_MS: f32 = 150.0;

impl SoundEngine {
    pub fn start(preset: Preset) -> Self {
        let shared = Arc::new(Shared {
            state: Mutex::new(State {
                mixer: Mixer::new(preset),
                inputs: Vec::new(),
                sinks: Vec::new(),
                next_id: 1,
            }),
            stop: AtomicBool::new(false),
            blocks: AtomicU64::new(0),
            late: AtomicU64::new(0),
        });
        let s = shared.clone();
        let thread = std::thread::Builder::new()
            .name("zynko-sound".into())
            .spawn(move || sound_loop(&s))
            .expect("start the sound thread");
        Self {
            shared,
            thread: Some(thread),
        }
    }

    /// Adds a source with `channels` channels (1 or 2) at `sample_rate`.
    pub fn add_input(
        &self,
        settings: ChannelSettings,
        channels: usize,
        sample_rate: u32,
    ) -> SoundInput {
        self.add_input_buffered(settings, channels, sample_rate, INPUT_BUFFER_MS)
    }

    /// Like [`add_input`](Self::add_input), with a buffer of `buffer_ms`
    /// for sound that arrives unevenly (see [`NETWORK_BUFFER_MS`]).
    pub fn add_input_buffered(
        &self,
        settings: ChannelSettings,
        channels: usize,
        sample_rate: u32,
        buffer_ms: f32,
    ) -> SoundInput {
        let channels = channels.clamp(1, 2);
        let buffer = Arc::new(Mutex::new(DriftBuffer::with_rate(
            channels,
            buffer_ms,
            sample_rate,
        )));
        let mut st = self.shared.state.lock();
        let id = st.next_id;
        st.next_id += 1;
        st.mixer.add_channel(settings);
        st.inputs.push(Input {
            id,
            channels,
            buffer: buffer.clone(),
            scratch: vec![vec![0.0; BLOCK]; channels],
        });
        SoundInput {
            id,
            buffer,
            buffer_ms,
        }
    }

    pub fn remove_input(&self, id: u32) {
        let mut st = self.shared.state.lock();
        if let Some(i) = st.inputs.iter().position(|x| x.id == id) {
            st.inputs.remove(i);
            st.mixer.remove_channel(i);
        }
    }

    fn index(st: &State, id: u32) -> Option<usize> {
        st.inputs.iter().position(|x| x.id == id)
    }

    pub fn channel(&self, id: u32) -> Option<ChannelSettings> {
        let st = self.shared.state.lock();
        Self::index(&st, id).and_then(|i| st.mixer.channel(i).cloned())
    }

    /// Changes a channel (fader, mute, EQ, delay…); it glides, so it is
    /// safe to do live.
    pub fn set_channel(&self, id: u32, settings: ChannelSettings) {
        let mut st = self.shared.state.lock();
        if let Some(i) = Self::index(&st, id) {
            st.mixer.set_channel(i, settings);
        }
    }

    pub fn set_preset(&self, preset: Preset) {
        self.shared.state.lock().mixer.set_preset(preset);
    }

    pub fn set_master_db(&self, db: f32) {
        self.shared.state.lock().mixer.set_master_db(db);
    }

    pub fn add_sink(&self, sink: Box<dyn AudioSink>) {
        self.shared.state.lock().sinks.push(sink);
    }

    /// Each input's id, in the same order as `reading().channels`.
    pub fn input_ids(&self) -> Vec<u32> {
        self.shared
            .state
            .lock()
            .inputs
            .iter()
            .map(|i| i.id)
            .collect()
    }

    /// Meters for every channel (in the order inputs were added) and the mix.
    pub fn reading(&self) -> MixerReading {
        self.shared.state.lock().mixer.reading()
    }

    pub fn stats(&self) -> SoundStats {
        SoundStats {
            blocks: self.shared.blocks.load(Ordering::Relaxed),
            late_blocks: self.shared.late.load(Ordering::Relaxed),
        }
    }
}

impl Drop for SoundEngine {
    fn drop(&mut self) {
        self.shared.stop.store(true, Ordering::Relaxed);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

fn sound_loop(shared: &Shared) {
    let period = Duration::from_nanos(1_000_000_000 * BLOCK as u64 / SAMPLE_RATE as u64);
    let start = Instant::now();
    let mut n: u64 = 0;
    let mut left = vec![0.0f32; BLOCK];
    let mut right = vec![0.0f32; BLOCK];
    while !shared.stop.load(Ordering::Relaxed) {
        let due = start + period * n as u32;
        let now = Instant::now();
        if due > now {
            std::thread::sleep(due - now);
        } else if now - due > Duration::from_millis(5) {
            shared.late.fetch_add(1, Ordering::Relaxed);
            if now - due > period * 10 {
                // Far behind (the PC was asleep): start counting again
                // rather than racing to catch up.
                n = ((now - start).as_nanos() / period.as_nanos()) as u64;
            }
        }
        {
            let mut st = shared.state.lock();
            let State {
                mixer,
                inputs,
                sinks,
                ..
            } = &mut *st;
            for input in inputs.iter_mut() {
                let mut outs: Vec<&mut [f32]> =
                    input.scratch.iter_mut().map(|v| &mut v[..]).collect();
                input.buffer.lock().pull(&mut outs);
            }
            let slices: Vec<Vec<&[f32]>> = inputs
                .iter()
                .map(|i| i.scratch[..i.channels].iter().map(|v| &v[..]).collect())
                .collect();
            let ins: Vec<&[&[f32]]> = slices.iter().map(|v| &v[..]).collect();
            mixer.process(&ins, &mut left, &mut right);
            for sink in sinks.iter_mut() {
                sink.send(&left, &right);
            }
        }
        shared.blocks.fetch_add(1, Ordering::Relaxed);
        n += 1;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Capture(Arc<Mutex<Vec<f32>>>);
    impl AudioSink for Capture {
        fn send(&mut self, left: &[f32], _right: &[f32]) {
            self.0.lock().extend_from_slice(left);
        }
    }

    #[test]
    fn mixes_a_live_input_to_every_sink() {
        let engine = SoundEngine::start(Preset::Flat);
        let got = Arc::new(Mutex::new(Vec::new()));
        engine.add_sink(Box::new(Capture(got.clone())));
        let input = engine.add_input(ChannelSettings::line("Phone"), 1, 48_000);
        // Feed a 1 kHz tone in real time for 1 s, as a receiver would.
        let start = Instant::now();
        let mut phase = 0.0f32;
        for i in 0..100u32 {
            let block: Vec<f32> = (0..BLOCK)
                .map(|_| {
                    phase += 1000.0 / 48_000.0;
                    0.3 * (phase * std::f32::consts::TAU).sin()
                })
                .collect();
            input.push(&[&block]);
            let due = start + Duration::from_millis(10 * (i as u64 + 1));
            std::thread::sleep(due.saturating_duration_since(Instant::now()));
        }
        let stats = engine.stats();
        drop(engine);
        let out = got.lock();
        assert!(stats.blocks >= 95, "{stats:?}");
        assert!(out.len() >= 95 * BLOCK);
        let loud = out.iter().filter(|x| x.abs() > 0.1).count();
        assert!(loud > 40 * BLOCK, "tone came through: {loud}");
    }

    #[test]
    fn channels_are_set_by_id_after_removal() {
        let engine = SoundEngine::start(Preset::Flat);
        let a = engine.add_input(ChannelSettings::line("A"), 1, 48_000);
        let b = engine.add_input(ChannelSettings::line("B"), 2, 48_000);
        engine.remove_input(a.id());
        let mut s = engine.channel(b.id()).unwrap();
        assert_eq!(s.name, "B");
        s.fader_db = -10.0;
        engine.set_channel(b.id(), s);
        assert_eq!(engine.channel(b.id()).unwrap().fader_db, -10.0);
        assert!(engine.channel(a.id()).is_none());
        assert_eq!(engine.reading().channels.len(), 1);
    }
}
