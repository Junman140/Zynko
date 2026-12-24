//! The Zynko hub as one library: video switcher, sound mixer, phone link,
//! Program and per-camera NDI outputs, and the automatic stream size.
//!
//! The screens (and the text hub) drive it the same way: send a
//! [`HubCommand`], read [`Hub::state`], and take [`HubEvent`]s for the
//! few things that need an answer, such as a phone asking to pair.

pub mod channel;
pub mod soundcards;
pub mod sources;
pub mod state;
pub mod talkback;
pub mod thumbs;
pub mod tracking;

use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::mpsc::{Receiver, Sender, channel};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use parking_lot::Mutex;
use zynko_audio::{ChannelSettings, NETWORK_BUFFER_MS, Preset, SoundEngine, SoundInput};
use zynko_discovery::{Advertiser, DeviceIdentity, HubAnnouncement};
use zynko_engine::compositor::CpuCompositorConfig;
use zynko_engine::{Command, CpuCompositor, Engine, EngineConfig, FrameRate, InputId, testsrc};
use zynko_link::{HubLink, LinkConfig, LinkEvent, StreamAdapter, StreamSettings};
use zynko_ndi::{Ndi, ProgramSink};
use zynko_pairing::CameraIdentity;
use zynko_stream_in::{StreamConfig, StreamInput};

pub use channel::{CHANNEL_PRESETS, ChannelEdit};
use sources::{ExtraInput, Feed, LookOut};
pub use state::*;
pub use thumbs::Thumbnail;
use thumbs::{ThumbSink, ThumbSlot};
use zynko_capture::device::WiredCamera;
pub use zynko_link::{VOICE_FRAME, VOICE_RATE};

/// The input number the built-in test pattern uses.
pub const TEST_PATTERN: u32 = 99;

/// Size of the pictures the screens draw for Program and each input.
pub const THUMB_SIZE: (u32, u32) = (640, 360);

/// Which picture a screen wants.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Picture {
    Program,
    Input(u32),
}

type Thumbs = Arc<Mutex<HashMap<Picture, ThumbSlot>>>;

/// A camera's sound as a mixer channel: muted until someone turns it on.
fn camera_mic(name: &str) -> ChannelSettings {
    ChannelSettings {
        mute: true,
        ..ChannelSettings::line(name)
    }
}

fn thumb_sink(thumbs: &Thumbs, which: Picture, fps: u32) -> ThumbSink {
    let slot = thumbs.lock().entry(which).or_default().clone();
    // Every frame: Preview and Program show these, and a cut or a mix only
    // looks smooth at the full frame rate.
    let _ = fps;
    ThumbSink::new(slot, THUMB_SIZE.0, THUMB_SIZE.1, 1)
}

#[derive(Clone, Debug)]
pub struct HubConfig {
    pub name: String,
    /// Control link port; each phone's picture arrives on port + camera.
    pub port: u16,
    /// Where the hub keeps its certificate and the phones it knows.
    pub data_dir: PathBuf,
    pub fps: u32,
    /// What a phone is asked for first; the hub steps it down if needed.
    pub stream: StreamSettings,
    pub program_size: (u32, u32),
    /// Add a moving test pattern as an input, so there is something to
    /// cut to with one phone.
    pub test_pattern: bool,
    /// The NDI name of the main output; also prefixes the camera outputs.
    pub program_name: String,
}

impl Default for HubConfig {
    fn default() -> Self {
        let home = std::env::var_os("HOME")
            .or_else(|| std::env::var_os("USERPROFILE"))
            .unwrap_or_else(|| ".".into());
        Self {
            name: "Zynko Hub".into(),
            port: 9700,
            data_dir: PathBuf::from(home).join(".zynko-hub"),
            fps: 30,
            stream: StreamSettings::default(),
            program_size: (1920, 1080),
            test_pattern: true,
            program_name: "Zynko Program".into(),
        }
    }
}

/// Things the hub tells its owner as they happen.
#[derive(Clone, Debug)]
pub enum HubEvent {
    PairRequest(PairRequest),
    CameraJoined {
        input: u32,
        name: String,
    },
    CameraLeft {
        input: u32,
        name: String,
    },
    /// A camera's picture size changed because it couldn't keep up (or
    /// can now do more).
    StreamChanged {
        input: u32,
        height: u32,
        bitrate_kbps: u32,
    },
    TalkFrom {
        input: u32,
        on: bool,
    },
    /// An operator's talkback voice, 16 kHz mono.
    Voice {
        input: u32,
        samples: Vec<i16>,
    },
    Problem(String),
}

#[derive(Debug)]
pub enum StartError {
    /// The NDI runtime isn't installed.
    Ndi(String),
    /// NDI is there, but the Program output couldn't start, most often
    /// because another hub on this computer already uses the name.
    Output(String),
    Link(String),
}

impl std::fmt::Display for StartError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Ndi(e) => write!(f, "NDI isn't available ({e}). Install NDI Tools."),
            Self::Output(name) => write!(
                f,
                "The Program output \"{name}\" couldn't start. Another Zynko hub may already be running on this computer; close it and try again."
            ),
            Self::Link(e) => write!(f, "The hub couldn't open its port ({e})."),
        }
    }
}

impl std::error::Error for StartError {}

struct Camera {
    device_id: String,
    name: String,
    stream: StreamInput,
    sound: SoundInput,
    adapter: StreamAdapter,
    last_frames: u64,
    last_samples: u64,
    last_at: Instant,
    fps: f32,
    sound_percent: f32,
    height: u32,
    status: Option<zynko_link::PhoneStatus>,
    talking: bool,
}

/// A running hub. Dropping it stops everything.
pub struct Hub {
    commands: Sender<HubCommand>,
    state: Arc<Mutex<HubState>>,
    link: Arc<HubLink>,
    stop: Arc<std::sync::atomic::AtomicBool>,
    worker: Option<JoinHandle<()>>,
    voice_seq: std::sync::atomic::AtomicU64,
    thumbs: Thumbs,
}

impl Hub {
    /// Start the hub. Returns it and the channel its events arrive on.
    pub fn start(config: HubConfig) -> Result<(Self, Receiver<HubEvent>), StartError> {
        let rate = match config.fps {
            25 => FrameRate::FPS_25,
            50 => FrameRate::FPS_50,
            60 => FrameRate::FPS_60,
            _ => FrameRate::FPS_30,
        };
        let ndi = Ndi::get().map_err(|e| StartError::Ndi(format!("{e:?}")))?;
        let engine = Arc::new(Engine::start(
            EngineConfig {
                rate,
                // A phone changing its picture size restarts its stream for
                // a second or two: keep showing its last picture meanwhile
                // instead of going to "no signal".
                hold: Duration::from_secs(5),
                ..Default::default()
            },
            Box::new(CpuCompositor::new(CpuCompositorConfig {
                program: config.program_size,
                preview: (config.program_size.0 / 2, config.program_size.1 / 2),
                multiview: None,
            })),
        ));
        let thumbs: Thumbs = Arc::default();
        engine.add_sink(Box::new(thumb_sink(&thumbs, Picture::Program, config.fps)));
        let program = ProgramSink::new(ndi.clone(), &config.program_name, rate)
            .map_err(|_| StartError::Output(config.program_name.clone()))?;
        let sound = Arc::new(SoundEngine::start(Preset::Preaching));
        sound.add_sink(Box::new(program.audio()));
        engine.add_sink(Box::new(program));

        let stop = Arc::new(std::sync::atomic::AtomicBool::new(false));
        if config.test_pattern {
            let bars = InputId(TEST_PATTERN);
            engine.add_input(bars);
            engine.add_input_sink(
                bars,
                Box::new(thumb_sink(
                    &thumbs,
                    Picture::Input(TEST_PATTERN),
                    config.fps,
                )),
            );
            let (eng, halt, fps) = (engine.clone(), stop.clone(), config.fps.max(1));
            std::thread::spawn(move || {
                let frames: Vec<_> = (0..8u64)
                    .map(|i| testsrc::pattern(1280, 720, i * 4, 9))
                    .collect();
                let mut i = 0usize;
                while !halt.load(std::sync::atomic::Ordering::Relaxed) {
                    eng.push_frame(bars, frames[i % frames.len()].clone());
                    i += 1;
                    std::thread::sleep(Duration::from_millis(1000 / fps as u64));
                }
            });
            engine.command(Command::SetPreview(bars));
            engine.command(Command::Cut);
        }

        let identity = load_identity(&config.data_dir, &config.name);
        let (link, link_events) = HubLink::start(LinkConfig {
            port: config.port,
            hub_name: config.name.clone(),
            identity,
            store: Some(config.data_dir.join("phones.json")),
            srt_base_port: config.port,
            stream: config.stream.clone(),
        })
        .map_err(|e| StartError::Link(format!("{e:?}")))?;
        let link = Arc::new(link);

        let (events_tx, events_rx) = channel();
        let (commands_tx, commands_rx) = channel();
        let state = Arc::new(Mutex::new(HubState {
            name: config.name.clone(),
            link_port: link.port(),
            addresses: local_addresses(),
            ..Default::default()
        }));

        let advert = Advertiser::advertise_zynko_hub(
            &HubAnnouncement {
                identity: DeviceIdentity {
                    id: format!("zynko-hub-{}", &link.fingerprint()[..8]),
                    name: config.name.clone(),
                },
            },
            link.port(),
        );
        if let Err(e) = &advert {
            let msg = format!(
                "The hub couldn't announce itself on the network ({e}). Type its address on the phone."
            );
            state.lock().problems.push(msg.clone());
            let _ = events_tx.send(HubEvent::Problem(msg));
        }

        let cameras: Arc<Mutex<HashMap<u32, Camera>>> = Arc::default();
        let extras: Arc<Mutex<HashMap<u32, ExtraInput>>> = Arc::default();
        engine.on_tally({
            let (link, cameras, extras) = (link.clone(), cameras.clone(), extras.clone());
            move |t| {
                for (n, cam) in cameras.lock().iter() {
                    let id = InputId(*n);
                    link.set_tally(&cam.device_id, t.live.contains(&id), t.next.contains(&id));
                }
                // NDI cameras get their tally too, for their own lights.
                for (n, x) in extras.lock().iter() {
                    if let Feed::Ndi(r) = &x.feed {
                        let id = InputId(*n);
                        r.set_tally(t.live.contains(&id), t.next.contains(&id));
                    }
                }
            }
        });
        let lookout = LookOut::start(ndi.clone());

        let config_dir = config.data_dir.clone();
        let config_program = config.program_size;
        let worker = Worker {
            config,
            rate,
            ndi,
            engine,
            sound,
            link: link.clone(),
            link_events,
            commands: commands_rx,
            events: events_tx,
            state: state.clone(),
            cameras,
            pending: Vec::new(),
            outputs: HashSet::new(),
            master_db: 0.0,
            talk_all: false,
            talkback: talkback::Talkback::new(link.clone()),
            black: false,
            _advert: advert.ok(),
            stop: stop.clone(),
            thumbs: thumbs.clone(),
            extras,
            lookout,
            tracking: tracking::Tracking::new(tracking::find_model(&config_dir), config_program),
            cards: Vec::new(),
            sound_devices: Vec::new(),
            devices_checked: None,
        };
        let worker = std::thread::Builder::new()
            .name("zynko-hub".into())
            .spawn(move || worker.run())
            .expect("hub thread");

        Ok((
            Self {
                commands: commands_tx,
                state,
                link,
                stop,
                worker: Some(worker),
                voice_seq: Default::default(),
                thumbs: thumbs.clone(),
            },
            events_rx,
        ))
    }

    pub fn command(&self, c: HubCommand) {
        let _ = self.commands.send(c);
    }

    /// Everything the screens show, as it stands now.
    pub fn state(&self) -> HubState {
        self.state.lock().clone()
    }

    /// The newest small picture of Program or an input, for a screen.
    pub fn thumbnail(&self, which: Picture) -> Option<Thumbnail> {
        self.thumbs
            .lock()
            .get(&which)
            .and_then(|s| s.lock().clone())
    }

    /// Send the hub operator's voice (16 kHz mono) to every camera.
    pub fn send_voice_all(&self, samples: &[i16]) {
        let seq = self
            .voice_seq
            .fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        self.link.send_voice_all(seq, samples);
    }

    /// Send the hub operator's voice to one phone.
    pub fn send_voice(&self, device_id: &str, samples: &[i16]) {
        let seq = self
            .voice_seq
            .fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        self.link.send_voice(device_id, seq, samples);
    }
}

impl Drop for Hub {
    fn drop(&mut self) {
        self.stop.store(true, std::sync::atomic::Ordering::Relaxed);
        if let Some(w) = self.worker.take() {
            let _ = w.join();
        }
    }
}

struct Worker {
    config: HubConfig,
    rate: FrameRate,
    ndi: Arc<Ndi>,
    engine: Arc<Engine>,
    sound: Arc<SoundEngine>,
    link: Arc<HubLink>,
    link_events: Receiver<LinkEvent>,
    commands: Receiver<HubCommand>,
    events: Sender<HubEvent>,
    state: Arc<Mutex<HubState>>,
    cameras: Arc<Mutex<HashMap<u32, Camera>>>,
    pending: Vec<PairRequest>,
    outputs: HashSet<u32>,
    master_db: f32,
    talk_all: bool,
    talkback: talkback::Talkback,
    black: bool,
    _advert: Option<Advertiser>,
    stop: Arc<std::sync::atomic::AtomicBool>,
    thumbs: Thumbs,
    extras: Arc<Mutex<HashMap<u32, ExtraInput>>>,
    lookout: LookOut,
    tracking: tracking::Tracking,
    cards: Vec<soundcards::OpenCard>,
    sound_devices: Vec<soundcards::SoundDevice>,
    devices_checked: Option<Instant>,
}

impl Worker {
    fn run(mut self) {
        let mut next_measure = Instant::now() + Duration::from_secs(1);
        while !self.stop.load(std::sync::atomic::Ordering::Relaxed) {
            while let Ok(ev) = self.link_events.try_recv() {
                self.on_link(ev);
            }
            while let Ok(c) = self.commands.try_recv() {
                self.on_command(c);
            }
            if self
                .devices_checked
                .is_none_or(|t| t.elapsed() >= Duration::from_secs(5))
            {
                self.devices_checked = Some(Instant::now());
                self.sound_devices = soundcards::list();
            }
            if Instant::now() >= next_measure {
                self.measure();
                next_measure += Duration::from_secs(1);
            }
            self.publish();
            std::thread::sleep(Duration::from_millis(50));
        }
    }

    fn input_of(&self, device_id: &str) -> Option<u32> {
        self.cameras
            .lock()
            .iter()
            .find(|(_, c)| c.device_id == device_id)
            .map(|(n, _)| *n)
    }

    fn on_link(&mut self, ev: LinkEvent) {
        match ev {
            LinkEvent::PairRequest {
                device_id,
                name,
                model,
                code,
            } => {
                let req = PairRequest {
                    device_id,
                    name,
                    model,
                    code,
                };
                self.pending.retain(|p| p.device_id != req.device_id);
                self.pending.push(req.clone());
                let _ = self.events.send(HubEvent::PairRequest(req));
            }
            LinkEvent::Connected {
                device_id,
                camera,
                name,
                srt_port,
                srt_passphrase,
            } => self.on_connected(device_id, camera, name, srt_port, srt_passphrase),
            LinkEvent::Status { device_id, status } => {
                if let Some(n) = self.input_of(&device_id)
                    && let Some(c) = self.cameras.lock().get_mut(&n)
                {
                    c.stream.set_turned(status.upside_down);
                    c.stream.set_mirrored(status.mirrored);
                    c.status = Some(status);
                }
            }
            LinkEvent::Talk { device_id, on } => {
                if let Some(n) = self.input_of(&device_id) {
                    if let Some(c) = self.cameras.lock().get_mut(&n) {
                        c.talking = on;
                    }
                    let _ = self.events.send(HubEvent::TalkFrom { input: n, on });
                }
            }
            LinkEvent::Voice { device_id, samples } => {
                if let Some(n) = self.input_of(&device_id) {
                    let _ = self.events.send(HubEvent::Voice {
                        input: n,
                        samples: samples.clone(),
                    });
                    self.talkback.heard(&device_id, samples);
                }
            }
            LinkEvent::Disconnected { device_id } => {
                self.talkback.forget(&device_id);
                let left = {
                    let mut cams = self.cameras.lock();
                    let n = cams
                        .iter()
                        .find(|(_, c)| c.device_id == device_id)
                        .map(|(n, _)| *n);
                    n.and_then(|n| cams.remove(&n).map(|c| (n, c)))
                };
                if let Some((n, cam)) = left {
                    // The input stays, so the engine holds the last picture
                    // and then shows black, as on a pulled cable.
                    self.sound.remove_input(cam.sound.id());
                    let _ = self.events.send(HubEvent::CameraLeft {
                        input: n,
                        name: cam.name,
                    });
                }
            }
        }
    }

    fn on_connected(
        &mut self,
        device_id: String,
        camera: u32,
        name: String,
        srt_port: u16,
        srt_passphrase: String,
    ) {
        self.pending.retain(|p| p.device_id != device_id);
        let input = InputId(camera);
        self.engine.add_input(input);
        // Each camera's NDI output is made once and kept across reconnects,
        // so vMix or OBS never loses the source.
        if self.outputs.insert(camera) {
            self.engine.add_input_sink(
                input,
                Box::new(thumb_sink(
                    &self.thumbs,
                    Picture::Input(camera),
                    self.config.fps,
                )),
            );
            match ProgramSink::new(self.ndi.clone(), &self.camera_output(camera), self.rate) {
                Ok(out) => self.engine.add_input_sink(input, Box::new(out)),
                Err(e) => self.problem(format!(
                    "CAM {camera} couldn't start its NDI output ({e:?})."
                )),
            }
        }
        // A phone that comes back replaces its old stream.
        if let Some(old) = self.cameras.lock().remove(&camera) {
            self.sound.remove_input(old.sound.id());
        }
        // A camera's own mic is for talkback: it starts muted, so Program
        // carries the sound desk only unless someone turns it on.
        let snd = self
            .sound
            .add_input_buffered(camera_mic(&name), 2, 48_000, NETWORK_BUFFER_MS);
        let s = &self.config.stream;
        let started = StreamInput::listen(
            StreamConfig {
                port: srt_port,
                passphrase: Some(srt_passphrase),
                width: s.width,
                height: s.height,
                ..Default::default()
            },
            {
                let engine = self.engine.clone();
                move |f| engine.push_frame(input, f)
            },
            {
                let snd = snd.clone();
                move |rate, planar| snd.push_at(rate, planar)
            },
        );
        match started {
            Ok(stream) => {
                self.cameras.lock().insert(
                    camera,
                    Camera {
                        device_id,
                        name: name.clone(),
                        stream,
                        sound: snd,
                        adapter: StreamAdapter::new(s),
                        last_frames: 0,
                        last_samples: 0,
                        last_at: Instant::now(),
                        fps: 0.0,
                        sound_percent: 0.0,
                        height: s.height,
                        status: None,
                        talking: false,
                    },
                );
                let _ = self.events.send(HubEvent::CameraJoined {
                    input: camera,
                    name,
                });
            }
            Err(e) => {
                self.sound.remove_input(snd.id());
                self.problem(format!(
                    "CAM {camera} ({name}) couldn't start receiving ({e}). Check that FFmpeg is installed."
                ));
            }
        }
    }

    fn on_command(&mut self, c: HubCommand) {
        match c {
            HubCommand::Preview { input } => {
                self.engine.command(Command::SetPreview(InputId(input)))
            }
            HubCommand::Cut => {
                self.black = false;
                self.engine.command(Command::Cut)
            }
            HubCommand::Auto { frames } => {
                self.black = false;
                self.engine.command(Command::Auto { frames })
            }
            HubCommand::FadeToBlack { frames } => {
                self.black = !self.black;
                self.engine.command(Command::FadeToBlack { frames })
            }
            HubCommand::AcceptPhone { device_id } => {
                self.link.accept(&device_id);
                self.pending.retain(|p| p.device_id != device_id);
            }
            HubCommand::RejectPhone { device_id } => {
                self.link.reject(&device_id);
                self.pending.retain(|p| p.device_id != device_id);
            }
            HubCommand::ForgetPhone { device_id } => {
                self.link.forget(&device_id);
            }
            HubCommand::Zoom { input, ratio } => {
                if let Some(c) = self.cameras.lock().get(&input) {
                    self.link.set_zoom(&c.device_id, ratio);
                }
            }
            HubCommand::Mirror { input, on } => {
                if let Some(c) = self.cameras.lock().get(&input) {
                    self.link.set_mirror(&c.device_id, on);
                }
            }
            HubCommand::TalkAll { on } => {
                self.talk_all = on;
                self.talkback.set_all(on);
            }
            HubCommand::Talk { input, on } => {
                let dev = self.cameras.lock().get(&input).map(|c| c.device_id.clone());
                if let Some(d) = dev {
                    self.talkback.set_one(&d, on);
                }
            }
            HubCommand::Fader { channel, db } => self.change_channel(channel, |s| s.fader_db = db),
            HubCommand::Mute { channel, on } => self.change_channel(channel, |s| s.mute = on),
            HubCommand::Preset { name } => match preset_named(&name) {
                Some(p) => self.sound.set_preset(p),
                None => self.problem(format!("There's no sound preset called {name}.")),
            },
            HubCommand::MasterDb { db } => {
                self.master_db = db;
                self.sound.set_master_db(db);
            }
            HubCommand::Track { input, set } => {
                if let Some(p) = self.tracking.set(&self.engine, input, set) {
                    self.problem(p);
                }
            }
            HubCommand::NamePerson {
                input,
                person,
                name,
            } => self.tracking.rename(input, person, name),
            HubCommand::AddSource { kind, key } => self.add_source(kind, key),
            HubCommand::AddSoundcard { name, layout } => {
                if self.cards.iter().any(|c| c.name == name) {
                    return;
                }
                match soundcards::open(&self.sound, &name, layout) {
                    Ok(card) => self.cards.push(card),
                    Err(e) => self.problem(e),
                }
            }
            HubCommand::RemoveSoundcard { name } => {
                if let Some(i) = self.cards.iter().position(|c| c.name == name) {
                    let card = self.cards.remove(i);
                    for id in &card.channels {
                        self.sound.remove_input(*id);
                    }
                }
            }
            HubCommand::RemoveInput { input } => self.remove_extra(input),
            HubCommand::Channel { channel, set } => {
                self.change_channel(channel, |s| channel::apply(s, &set))
            }
            HubCommand::ChannelPreset { channel, name } => {
                let mut ok = true;
                self.change_channel(channel, |s| ok = channel::channel_preset(s, &name));
                if !ok {
                    self.problem(format!("There's no channel preset called {name}."));
                }
            }
        }
    }

    /// "Zynko CAM 2"; with a Program called "Church Program", "Church CAM 2".
    fn camera_output(&self, n: u32) -> String {
        let base = self
            .config
            .program_name
            .strip_suffix(" Program")
            .unwrap_or(&self.config.program_name);
        format!("{base} CAM {n}")
    }

    fn add_source(&mut self, kind: InputKind, key: String) {
        if self
            .extras
            .lock()
            .values()
            .any(|x| x.kind == kind && x.key == key)
        {
            return;
        }
        let name = self
            .lookout
            .found
            .lock()
            .iter()
            .find(|a| a.kind == kind && a.key == key)
            .map(|a| a.name.clone())
            .unwrap_or_else(|| sources::ndi_short_name(&key));
        let n = sources::next_free(&self.extras.lock());
        let input = InputId(n);
        let frames: Arc<std::sync::atomic::AtomicU64> = Arc::default();
        let on_frame = {
            let (engine, frames) = (self.engine.clone(), frames.clone());
            move |f: zynko_engine::VideoFrame| {
                frames.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
                engine.push_frame(input, f);
            }
        };
        self.engine.add_input(input);
        let (feed, sound, height) = match kind {
            InputKind::Capture => {
                let Ok(index) = key.parse::<u32>() else {
                    return self.problem(format!("{name} isn't a capture device."));
                };
                match WiredCamera::open(index, on_frame) {
                    Ok(cam) => {
                        let h = cam.height;
                        (Feed::Wired(cam), None, h)
                    }
                    Err(e) => {
                        self.engine.command(Command::RemoveInput(input));
                        return self.problem(format!(
                            "{name} couldn't start ({e}). Check that no other app is using it."
                        ));
                    }
                }
            }
            InputKind::Ndi => {
                let snd =
                    self.sound
                        .add_input_buffered(camera_mic(&name), 2, 48_000, NETWORK_BUFFER_MS);
                let on_frame = on_frame;
                match zynko_ndi::Receiver::connect(
                    self.ndi.clone(),
                    &key,
                    &format!("{} input {n}", self.config.name),
                    move |v| on_frame(v.frame),
                    zynko_ndi::audio_into(snd.clone()),
                ) {
                    Ok(r) => (Feed::Ndi(Arc::new(r)), Some(snd), 0),
                    Err(e) => {
                        self.sound.remove_input(snd.id());
                        self.engine.command(Command::RemoveInput(input));
                        return self
                            .problem(format!("{name} couldn't be received over NDI ({e:?})."));
                    }
                }
            }
            _ => return,
        };
        // Its picture on the hub's screens and as its own NDI output.
        self.engine.add_input_sink(
            input,
            Box::new(thumb_sink(&self.thumbs, Picture::Input(n), self.config.fps)),
        );
        if self.outputs.insert(n)
            && let Ok(out) = ProgramSink::new(self.ndi.clone(), &self.camera_output(n), self.rate)
        {
            self.engine.add_input_sink(input, Box::new(out));
        }
        self.extras.lock().insert(
            n,
            ExtraInput {
                name: name.clone(),
                kind,
                key,
                feed,
                sound,
                frames,
                last_frames: 0,
                last_at: Instant::now(),
                fps: 0.0,
                height,
            },
        );
        let _ = self.events.send(HubEvent::CameraJoined { input: n, name });
    }

    fn remove_extra(&mut self, input: u32) {
        let gone = self.extras.lock().remove(&input);
        if let Some(x) = gone {
            if let Some(s) = &x.sound {
                self.sound.remove_input(s.id());
            }
            drop(x.feed);
            // The engine drops the input's outputs with it, so they are
            // made again if the number is used later.
            self.outputs.remove(&input);
            self.tracking.forget(input);
            self.engine.command(Command::RemoveInput(InputId(input)));
            let _ = self.events.send(HubEvent::CameraLeft {
                input,
                name: x.name,
            });
        }
    }

    fn change_channel(&self, id: u32, f: impl FnOnce(&mut ChannelSettings)) {
        if let Some(mut s) = self.sound.channel(id) {
            f(&mut s);
            self.sound.set_channel(id, s);
        }
    }

    fn problem(&self, msg: String) {
        let mut st = self.state.lock();
        st.problems.push(msg.clone());
        let n = st.problems.len();
        if n > 20 {
            st.problems.drain(..n - 20);
        }
        let _ = self.events.send(HubEvent::Problem(msg));
    }

    /// Once a second: what each camera really delivers, and ask phones that
    /// can't keep up for a smaller picture.
    fn measure(&mut self) {
        let live = self.engine.tally().live;
        let mut changed = Vec::new();
        for (n, c) in self.cameras.lock().iter_mut() {
            let secs = c.last_at.elapsed().as_secs_f32().max(0.1);
            let st = c.stream.stats();
            c.fps = (st.video_frames.saturating_sub(c.last_frames)) as f32 / secs;
            c.sound_percent = (st.audio_samples.saturating_sub(c.last_samples)) as f32
                / (secs * 48_000.0)
                * 100.0;
            c.last_frames = st.video_frames;
            c.last_samples = st.audio_samples;
            c.last_at = Instant::now();
            let on_air = live.contains(&InputId(*n));
            if let Some(next) = c.adapter.observe(c.fps, on_air) {
                c.height = next.height;
                c.stream.set_size(next.width, next.height);
                self.link.set_stream(&c.device_id, next.clone());
                changed.push((*n, next.height, next.bitrate_kbps));
            }
        }
        for x in self.extras.lock().values_mut() {
            let secs = x.last_at.elapsed().as_secs_f32().max(0.1);
            let f = x.frames.load(std::sync::atomic::Ordering::Relaxed);
            x.fps = f.saturating_sub(x.last_frames) as f32 / secs;
            x.last_frames = f;
            x.last_at = Instant::now();
        }
        for (input, height, bitrate_kbps) in changed {
            let _ = self.events.send(HubEvent::StreamChanged {
                input,
                height,
                bitrate_kbps,
            });
        }
    }

    /// Refresh the snapshot the screens read.
    fn publish(&self) {
        let tally = self.engine.tally();
        let stats = self.engine.stats();
        let reading = self.sound.reading();
        let ids = self.sound.input_ids();
        let cams = self.cameras.lock();

        let mut inputs: Vec<InputState> = cams
            .iter()
            .map(|(n, c)| {
                let id = InputId(*n);
                let st = c.status.as_ref();
                InputState {
                    id: *n,
                    name: c.name.clone(),
                    kind: InputKind::Phone,
                    connected: c.fps > 0.5,
                    live: tally.live.contains(&id),
                    next: tally.next.contains(&id),
                    fps: c.fps,
                    height: c.height,
                    sound_percent: c.sound_percent.min(100.0),
                    battery_percent: st.and_then(|s| s.battery_percent),
                    temperature_c: st.and_then(|s| s.temperature_c),
                    zoom: st.map(|s| s.zoom).unwrap_or(1.0),
                    zoom_min: st.map(|s| s.zoom_min).unwrap_or(1.0),
                    zoom_max: st.map(|s| s.zoom_max).unwrap_or(1.0),
                    talking: c.talking,
                    mirrored: c.status.as_ref().is_some_and(|s| s.mirrored),
                    tracking: self.tracking.state(*n),
                }
            })
            .collect();
        for (n, x) in self.extras.lock().iter() {
            let id = InputId(*n);
            inputs.push(InputState {
                id: *n,
                name: x.name.clone(),
                kind: x.kind,
                connected: x.fps > 0.5,
                live: tally.live.contains(&id),
                next: tally.next.contains(&id),
                fps: x.fps,
                height: x.height,
                sound_percent: 0.0,
                zoom: 1.0,
                zoom_min: 1.0,
                zoom_max: 1.0,
                tracking: self.tracking.state(*n),
                ..Default::default()
            });
        }
        if self.config.test_pattern {
            let id = InputId(TEST_PATTERN);
            inputs.push(InputState {
                id: TEST_PATTERN,
                name: "Test pattern".into(),
                kind: InputKind::TestPattern,
                connected: true,
                live: tally.live.contains(&id),
                next: tally.next.contains(&id),
                fps: self.config.fps as f32,
                height: 720,
                sound_percent: 0.0,
                zoom: 1.0,
                zoom_min: 1.0,
                zoom_max: 1.0,
                tracking: self.tracking.state(TEST_PATTERN),
                ..Default::default()
            });
        }
        inputs.sort_by_key(|i| i.id);

        let channels = ids
            .iter()
            .zip(reading.channels.iter())
            .map(|(id, m)| {
                let s = self.sound.channel(*id);
                let desk = self.cards.iter().any(|c| c.channels.contains(id));
                ChannelState {
                    id: *id,
                    source: if desk { "desk" } else { "camera" }.into(),
                    name: s.as_ref().map(|s| s.name.clone()).unwrap_or_default(),
                    input: cams
                        .iter()
                        .find(|(_, c)| c.sound.id() == *id)
                        .map(|(n, _)| *n)
                        .or_else(|| {
                            self.extras
                                .lock()
                                .iter()
                                .find(|(_, x)| x.sound.as_ref().is_some_and(|s| s.id() == *id))
                                .map(|(n, _)| *n)
                        }),
                    fader_db: s.as_ref().map(|s| s.fader_db).unwrap_or(0.0),
                    mute: s.as_ref().is_some_and(|s| s.mute),
                    gain_db: s.as_ref().map(|s| s.gain_db).unwrap_or(0.0),
                    high_pass_hz: s.as_ref().map(|s| s.high_pass_hz).unwrap_or(0.0),
                    low_db: s.as_ref().map(|s| s.low_db).unwrap_or(0.0),
                    mid_db: s.as_ref().map(|s| s.mid_db).unwrap_or(0.0),
                    mid_hz: s.as_ref().map(|s| s.mid_hz).unwrap_or(2500.0),
                    high_db: s.as_ref().map(|s| s.high_db).unwrap_or(0.0),
                    leveller: s.as_ref().is_some_and(|s| s.compressor.is_some()),
                    pan: s.as_ref().map(|s| s.pan).unwrap_or(0.0),
                    delay_ms: s.as_ref().map(|s| s.delay_ms).unwrap_or(0.0),
                    peak_db: m.peak_db,
                    rms_db: m.rms_db,
                    clipped: m.clipped,
                }
            })
            .collect();
        drop(cams);

        let mut st = self.state.lock();
        st.inputs = inputs;
        st.pairing = self.pending.clone();
        st.tracking_ready = self.tracking.has_model();
        st.soundcard_supported = soundcards::SUPPORTED;
        st.sound_devices = self
            .sound_devices
            .iter()
            .map(|d| soundcards::SoundDevice {
                in_use: self.cards.iter().any(|c| c.name == d.name),
                ..d.clone()
            })
            .collect();
        let added: Vec<(InputKind, String)> = self
            .extras
            .lock()
            .values()
            .map(|x| (x.kind, x.key.clone()))
            .collect();
        st.available = self
            .lookout
            .found
            .lock()
            .iter()
            .filter(|a| !added.contains(&(a.kind, a.key.clone())))
            .cloned()
            .collect();
        st.program = ProgramState {
            live: tally.live.first().map(|i| i.0),
            next: tally.next.first().map(|i| i.0),
            fps: self.config.fps as f32,
            frames: stats.frames,
            skipped: stats.skipped,
            black: self.black,
        };
        st.sound = SoundState {
            preset: reading
                .preset
                .map(|p| format!("{p:?}"))
                .unwrap_or_else(|| "Custom".into()),
            master_db: self.master_db,
            master_peak_db: reading.master.peak_db,
            master_rms_db: reading.master.rms_db,
            compression_db: reading.compression_db,
            channels,
            talk_all: self.talk_all,
            talkback_problem: self.talkback.problem(),
        };
    }
}

fn preset_named(name: &str) -> Option<Preset> {
    match name.to_ascii_lowercase().as_str() {
        "preaching" => Some(Preset::Preaching),
        "music" => Some(Preset::Music),
        "podcast" => Some(Preset::Podcast),
        "flat" => Some(Preset::Flat),
        _ => None,
    }
}

/// The hub keeps one certificate, so paired phones still trust it after a
/// restart.
pub fn load_identity(dir: &PathBuf, name: &str) -> CameraIdentity {
    let (cert, key) = (dir.join("hub-cert.der"), dir.join("hub-key.pem"));
    if let (Ok(c), Ok(k)) = (std::fs::read(&cert), std::fs::read_to_string(&key))
        && let Ok(id) = CameraIdentity::from_certificate_and_key_pem(c, k)
    {
        return id;
    }
    let id = CameraIdentity::generate(name).expect("hub certificate");
    let _ = std::fs::create_dir_all(dir);
    let _ = std::fs::write(&cert, id.cert_der());
    let _ = std::fs::write(&key, id.key_pem());
    id
}

/// This computer's IPv4 addresses that phones can type in.
pub fn local_addresses() -> Vec<String> {
    zynko_link::local_addresses()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn presets_by_name() {
        assert_eq!(preset_named("Music"), Some(Preset::Music));
        assert_eq!(preset_named("preaching"), Some(Preset::Preaching));
        assert_eq!(preset_named("loud"), None);
    }
}
