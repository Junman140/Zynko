//! The hub operator's side of talkback: their microphone goes to the phones
//! they are talking to, and the operators' voices come out of the hub
//! computer's speakers or headset. Talkback never touches the sound mixer,
//! so none of it reaches Program.
//!
//! Windows and macOS use the computer's default microphone and speakers
//! directly. Linux goes through PulseAudio or PipeWire with ffmpeg and
//! ffplay, so the test build needs no extra libraries.

use parking_lot::Mutex;
use std::collections::{HashMap, HashSet, VecDeque};
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};
use zynko_link::{HubLink, VOICE_FRAME, VOICE_RATE};

/// Called with each 20 ms frame of the hub operator's microphone.
type SendFrame = Box<dyn FnMut(&[i16]) + Send>;

/// Who the hub operator is talking to right now.
#[derive(Default)]
struct Targets {
    all: bool,
    devices: HashSet<String>,
}

impl Targets {
    fn any(&self) -> bool {
        self.all || !self.devices.is_empty()
    }
}

/// Frames a voice may queue before old ones are dropped (200 ms).
const MAX_QUEUE: usize = 10;
/// Frames to gather before a voice starts playing (40 ms), to ride out
/// small gaps on the network.
const PREBUFFER: usize = 2;

pub struct Talkback {
    link: Arc<HubLink>,
    targets: Arc<Mutex<Targets>>,
    seq: Arc<AtomicU64>,
    mic: Option<backend::Mic>,
    mic_tried: bool,
    voices: Arc<Mutex<HashMap<String, Voice>>>,
    speaker_started: bool,
    problem: Arc<Mutex<Option<String>>>,
}

#[derive(Default)]
struct Voice {
    frames: VecDeque<Vec<i16>>,
    playing: bool,
    last: Option<Instant>,
}

impl Talkback {
    pub fn new(link: Arc<HubLink>) -> Self {
        Self {
            link,
            targets: Default::default(),
            seq: Default::default(),
            mic: None,
            mic_tried: false,
            voices: Default::default(),
            speaker_started: false,
            problem: Default::default(),
        }
    }

    /// What's wrong with the hub's microphone or speakers, if anything,
    /// in words for the screen.
    pub fn problem(&self) -> Option<String> {
        self.problem.lock().clone()
    }

    pub fn set_all(&mut self, on: bool) {
        self.targets.lock().all = on;
        self.link.set_talk_all(on);
        self.ensure_mic();
    }

    pub fn set_one(&mut self, device_id: &str, on: bool) {
        {
            let mut t = self.targets.lock();
            if on {
                t.devices.insert(device_id.to_string());
            } else {
                t.devices.remove(device_id);
            }
        }
        self.link.set_talk(device_id, on);
        self.ensure_mic();
    }

    /// A phone left: stop talking to it and drop its voice.
    pub fn forget(&mut self, device_id: &str) {
        self.targets.lock().devices.remove(device_id);
        self.voices.lock().remove(device_id);
    }

    /// An operator's voice arrived (16 kHz mono).
    pub fn heard(&mut self, device_id: &str, samples: Vec<i16>) {
        self.ensure_speaker();
        let mut v = self.voices.lock();
        let voice = v.entry(device_id.to_string()).or_default();
        voice.frames.push_back(samples);
        voice.last = Some(Instant::now());
        while voice.frames.len() > MAX_QUEUE {
            voice.frames.pop_front();
        }
    }

    fn ensure_mic(&mut self) {
        if self.mic_tried || !self.targets.lock().any() {
            return;
        }
        self.mic_tried = true;
        let link = self.link.clone();
        let targets = self.targets.clone();
        let seq = self.seq.clone();
        let send = move |frame: &[i16]| {
            let t = targets.lock();
            if !t.any() {
                return;
            }
            let n = seq.fetch_add(1, Ordering::Relaxed);
            if t.all {
                link.send_voice_all(n, frame);
            } else {
                for d in &t.devices {
                    link.send_voice(d, n, frame);
                }
            }
        };
        match backend::Mic::start(Box::new(send)) {
            Ok(m) => self.mic = Some(m),
            Err(e) => {
                *self.problem.lock() =
                    Some(format!("No microphone for talkback on this computer: {e}"))
            }
        }
    }

    fn ensure_speaker(&mut self) {
        if self.speaker_started {
            return;
        }
        self.speaker_started = true;
        let voices = self.voices.clone();
        let problem = self.problem.clone();
        std::thread::Builder::new()
            .name("zynko-talkback-speaker".into())
            .spawn(move || {
                let mut out = match backend::Speaker::start() {
                    Ok(s) => s,
                    Err(e) => {
                        *problem.lock() =
                            Some(format!("No speaker for talkback on this computer: {e}"));
                        return;
                    }
                };
                let frame = Duration::from_millis(1000 * VOICE_FRAME as u64 / VOICE_RATE as u64);
                let mut next = Instant::now();
                loop {
                    let mixed = mix(&mut voices.lock());
                    if let Some(m) = mixed
                        && out.play(&m).is_err()
                    {
                        *problem.lock() = Some("The talkback speaker stopped.".into());
                        return;
                    }
                    next += frame;
                    let now = Instant::now();
                    if next > now {
                        std::thread::sleep(next - now);
                    } else {
                        next = now;
                    }
                }
            })
            .ok();
    }
}

/// One 20 ms frame of every voice that's playing, added together. None when
/// nobody is talking.
fn mix(voices: &mut HashMap<String, Voice>) -> Option<Vec<i16>> {
    let mut sum = vec![0i32; VOICE_FRAME];
    let mut any = false;
    voices.retain(|_, v| {
        v.last
            .is_some_and(|t| t.elapsed() < Duration::from_secs(10))
    });
    for v in voices.values_mut() {
        if !v.playing {
            if v.frames.len() < PREBUFFER {
                continue;
            }
            v.playing = true;
        }
        match v.frames.pop_front() {
            Some(f) => {
                any = true;
                for (s, x) in sum.iter_mut().zip(f.iter()) {
                    *s += *x as i32;
                }
            }
            // Ran dry: wait for a fresh cushion before playing again.
            None => v.playing = false,
        }
    }
    any.then(|| {
        sum.into_iter()
            .map(|s| s.clamp(i16::MIN as i32, i16::MAX as i32) as i16)
            .collect()
    })
}

#[cfg(not(any(windows, target_os = "macos")))]
mod backend {
    use super::*;
    use std::io::{Read, Write};
    use std::process::{Child, ChildStdin, Command, Stdio};

    pub struct Mic(Child);

    impl Mic {
        pub fn start(mut send: SendFrame) -> Result<Self, String> {
            let mut child = Command::new("ffmpeg")
                .args([
                    "-hide_banner",
                    "-loglevel",
                    "error",
                    "-nostdin",
                    "-fflags",
                    "nobuffer",
                    "-f",
                    "pulse",
                    "-fragment_size",
                    "640",
                    "-i",
                    "default",
                    "-ac",
                    "1",
                    "-ar",
                ])
                .arg(VOICE_RATE.to_string())
                .args(["-f", "s16le", "pipe:1"])
                .stdin(Stdio::null())
                .stdout(Stdio::piped())
                .stderr(Stdio::null())
                .spawn()
                .map_err(|e| e.to_string())?;
            let mut out = child.stdout.take().ok_or("no output")?;
            std::thread::Builder::new()
                .name("zynko-talkback-mic".into())
                .spawn(move || {
                    let mut buf = vec![0u8; VOICE_FRAME * 2];
                    while out.read_exact(&mut buf).is_ok() {
                        let s: Vec<i16> = buf
                            .chunks_exact(2)
                            .map(|b| i16::from_le_bytes([b[0], b[1]]))
                            .collect();
                        send(&s);
                    }
                })
                .map_err(|e| e.to_string())?;
            Ok(Self(child))
        }
    }

    impl Drop for Mic {
        fn drop(&mut self) {
            let _ = self.0.kill();
        }
    }

    pub struct Speaker(Child, ChildStdin);

    impl Speaker {
        pub fn start() -> Result<Self, String> {
            let mut child = Command::new("ffplay")
                .args([
                    "-hide_banner",
                    "-loglevel",
                    "error",
                    "-nodisp",
                    "-fflags",
                    "nobuffer",
                    "-flags",
                    "low_delay",
                    "-probesize",
                    "32",
                    "-f",
                    "s16le",
                    "-sample_rate",
                ])
                .arg(VOICE_RATE.to_string())
                .args(["-ch_layout", "mono", "-i", "pipe:0"])
                .stdin(Stdio::piped())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn()
                .map_err(|e| e.to_string())?;
            let stdin = child.stdin.take().ok_or("no input")?;
            Ok(Self(child, stdin))
        }

        pub fn play(&mut self, s: &[i16]) -> std::io::Result<()> {
            let b: Vec<u8> = s.iter().flat_map(|x| x.to_le_bytes()).collect();
            self.1.write_all(&b)
        }
    }

    impl Drop for Speaker {
        fn drop(&mut self) {
            let _ = self.0.kill();
        }
    }
}

#[cfg(any(windows, target_os = "macos"))]
mod backend {
    use super::*;
    use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};

    /// The streams aren't Send on every platform, so each lives on its own
    /// thread for as long as the hub runs.
    fn park<F: FnOnce() -> Result<cpal::Stream, String> + Send + 'static>(
        make: F,
    ) -> Result<(), String> {
        let (tx, rx) = std::sync::mpsc::channel();
        std::thread::spawn(move || match make() {
            Ok(stream) => {
                let ok = stream.play().map_err(|e| e.to_string());
                let failed = ok.is_err();
                let _ = tx.send(ok);
                if !failed {
                    loop {
                        std::thread::park();
                    }
                }
            }
            Err(e) => {
                let _ = tx.send(Err(e));
            }
        });
        rx.recv().map_err(|e| e.to_string())?
    }

    pub struct Mic;

    impl Mic {
        pub fn start(mut send: SendFrame) -> Result<Self, String> {
            park(move || {
                let dev = cpal::default_host()
                    .default_input_device()
                    .ok_or("no microphone found")?;
                let cfg = dev.default_input_config().map_err(|e| e.to_string())?;
                let ch = cfg.channels() as usize;
                let step = cfg.sample_rate() as f64 / VOICE_RATE as f64;
                let mut pos = 0.0f64;
                let mut acc: Vec<i16> = Vec::with_capacity(VOICE_FRAME);
                let mut on_data = move |data: &[f32]| {
                    let frames = data.len() / ch.max(1);
                    while (pos as usize) < frames {
                        let i = pos as usize * ch;
                        let m: f32 = data[i..i + ch].iter().sum::<f32>() / ch as f32;
                        acc.push((m.clamp(-1.0, 1.0) * 32767.0) as i16);
                        if acc.len() == VOICE_FRAME {
                            send(&acc);
                            acc.clear();
                        }
                        pos += step;
                    }
                    pos -= frames as f64;
                };
                let err = |e: cpal::Error| eprintln!("talkback mic: {e}");
                let format = cfg.sample_format();
                let config: cpal::StreamConfig = cfg.into();
                match format {
                    cpal::SampleFormat::F32 => dev.build_input_stream(
                        config.clone(),
                        move |d: &[f32], _| on_data(d),
                        err,
                        None,
                    ),
                    cpal::SampleFormat::I16 => dev.build_input_stream(
                        config.clone(),
                        move |d: &[i16], _| {
                            let f: Vec<f32> = d.iter().map(|x| *x as f32 / 32768.0).collect();
                            on_data(&f)
                        },
                        err,
                        None,
                    ),
                    other => return Err(format!("unsupported microphone format {other:?}")),
                }
                .map_err(|e| e.to_string())
            })?;
            Ok(Mic)
        }
    }

    pub struct Speaker(Arc<Mutex<VecDeque<f32>>>);

    impl Speaker {
        pub fn start() -> Result<Self, String> {
            let q: Arc<Mutex<VecDeque<f32>>> = Default::default();
            let q2 = q.clone();
            park(move || {
                let dev = cpal::default_host()
                    .default_output_device()
                    .ok_or("no speaker found")?;
                let cfg = dev.default_output_config().map_err(|e| e.to_string())?;
                let ch = cfg.channels() as usize;
                let step = VOICE_RATE as f64 / cfg.sample_rate() as f64;
                let mut pos = 0.0f64;
                let mut last = 0.0f32;
                let mut fill = move |out: &mut [f32]| {
                    let mut q = q2.lock();
                    for frame in out.chunks_mut(ch.max(1)) {
                        pos += step;
                        while pos >= 1.0 {
                            pos -= 1.0;
                            last = q.pop_front().unwrap_or(0.0);
                        }
                        frame.fill(last);
                    }
                };
                let err = |e: cpal::Error| eprintln!("talkback speaker: {e}");
                let format = cfg.sample_format();
                let config: cpal::StreamConfig = cfg.into();
                match format {
                    cpal::SampleFormat::F32 => dev.build_output_stream(
                        config.clone(),
                        move |d: &mut [f32], _| fill(d),
                        err,
                        None,
                    ),
                    cpal::SampleFormat::I16 => dev.build_output_stream(
                        config.clone(),
                        move |d: &mut [i16], _| {
                            let mut f = vec![0.0f32; d.len()];
                            fill(&mut f);
                            for (o, x) in d.iter_mut().zip(f) {
                                *o = (x * 32767.0) as i16;
                            }
                        },
                        err,
                        None,
                    ),
                    other => return Err(format!("unsupported speaker format {other:?}")),
                }
                .map_err(|e| e.to_string())
            })?;
            Ok(Self(q))
        }

        pub fn play(&mut self, s: &[i16]) -> std::io::Result<()> {
            let mut q = self.0.lock();
            q.extend(s.iter().map(|x| *x as f32 / 32768.0));
            // Keep at most 300 ms waiting, so the delay can't grow.
            let max = VOICE_RATE as usize * 3 / 10;
            while q.len() > max {
                q.pop_front();
            }
            Ok(())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mixes_two_voices_and_waits_for_a_cushion() {
        let mut v: HashMap<String, Voice> = HashMap::new();
        let push = |v: &mut HashMap<String, Voice>, k: &str, x: i16| {
            let e = v.entry(k.into()).or_default();
            e.frames.push_back(vec![x; VOICE_FRAME]);
            e.last = Some(Instant::now());
        };
        push(&mut v, "a", 9000);
        assert_eq!(mix(&mut v), None, "one frame isn't a cushion yet");
        push(&mut v, "a", 9000);
        push(&mut v, "b", 30000);
        push(&mut v, "b", 30000);
        let m = mix(&mut v).unwrap();
        assert_eq!(m[0], i16::MAX, "clipped, not wrapped");
        let m = mix(&mut v).unwrap();
        assert_eq!(m[0], i16::MAX);
        assert_eq!(mix(&mut v), None, "both ran dry");
    }
}
