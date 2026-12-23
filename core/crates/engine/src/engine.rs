//! The engine: one real-time render thread that waits on the frame clock,
//! applies commands, composes the frame and hands Program to every sink.
//! Nothing on this thread waits for the UI, and nothing waits for an output:
//! each sink runs on its own thread, so a slow NDI encoder or recorder can
//! drop its own frame without ever delaying Program.

use std::collections::HashMap;
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use crossbeam_channel::{Receiver, Sender, TrySendError, bounded, unbounded};
use parking_lot::Mutex;

use crate::InputId;
use crate::clock::{FrameClock, FrameRate, SystemTimeSource, Tick, TimeSource};
use crate::compositor::{Compositor, RenderedViews};
use crate::frame::VideoFrame;
use crate::plan::{Crop, Plan};
use crate::store::InputStore;
use crate::switcher::{Command, Switcher, Tally};

/// Where Program goes: the NDI sender, a screen output, a recorder.
pub trait VideoSink: Send {
    fn send(&mut self, program: &VideoFrame, tick: &Tick);
}

type TallyListener = Box<dyn FnMut(&Tally) + Send>;

#[derive(Clone, Copy, Debug)]
pub struct EngineConfig {
    pub rate: FrameRate,
    /// A source with no frame for this long counts as held, not fresh.
    pub stale_after: Duration,
    /// After this long with no frame an input shows the "no signal" slate.
    pub hold: Duration,
}

impl Default for EngineConfig {
    fn default() -> Self {
        Self {
            rate: FrameRate::FPS_30,
            stale_after: Duration::from_millis(200),
            hold: Duration::from_secs(1),
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct EngineStats {
    pub frames: u64,
    /// Frames the clock had to skip because a render ran over.
    pub skipped: u64,
    pub last_render_ms: f32,
    pub max_render_ms: f32,
    pub avg_render_ms: f32,
    /// Frames an output was still too busy to take, summed over outputs.
    pub output_dropped: u64,
}

/// One sink on its own thread, fed one frame at a time.
struct Output {
    tx: Option<Sender<(VideoFrame, Tick)>>,
    dropped: Arc<AtomicU64>,
    thread: Option<JoinHandle<()>>,
}

impl Output {
    fn start(mut sink: Box<dyn VideoSink>) -> Self {
        // One frame waiting is enough: a sink that falls further behind
        // should skip, not build up delay.
        let (tx, rx) = bounded::<(VideoFrame, Tick)>(1);
        let thread = std::thread::Builder::new()
            .name("zynko-output".into())
            .spawn(move || {
                for (frame, tick) in rx {
                    sink.send(&frame, &tick);
                }
            })
            .expect("output thread starts");
        Self {
            tx: Some(tx),
            dropped: Arc::new(AtomicU64::new(0)),
            thread: Some(thread),
        }
    }

    fn offer(&self, frame: &VideoFrame, tick: Tick) {
        if let Some(tx) = &self.tx
            && let Err(TrySendError::Full(_)) = tx.try_send((frame.clone(), tick))
        {
            self.dropped.fetch_add(1, Ordering::Relaxed);
        }
    }
}

impl Drop for Output {
    fn drop(&mut self) {
        self.tx.take();
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

enum Msg {
    Command(Command),
    AddInput(InputId),
    RemoveInput(InputId),
    SetCrop(InputId, Crop),
    AddSink(Box<dyn VideoSink>),
    AddInputSink(InputId, Box<dyn VideoSink>),
    OnTally(TallyListener),
    SetRate(FrameRate),
    Stop,
}

struct Shared {
    store: InputStore,
    stats: Mutex<EngineStats>,
    views: Mutex<Option<RenderedViews>>,
    tally: Mutex<Tally>,
}

pub struct Engine {
    tx: Sender<Msg>,
    shared: Arc<Shared>,
    time: SystemTimeSource,
    thread: Option<JoinHandle<()>>,
}

impl Engine {
    pub fn start(config: EngineConfig, compositor: Box<dyn Compositor>) -> Self {
        let (tx, rx) = unbounded();
        let shared = Arc::new(Shared {
            store: InputStore::new(config.stale_after, config.hold),
            stats: Mutex::new(EngineStats::default()),
            views: Mutex::new(None),
            tally: Mutex::new(Tally::default()),
        });
        let time = SystemTimeSource::new();
        let thread = std::thread::Builder::new()
            .name("zynko-render".into())
            .spawn({
                let shared = shared.clone();
                move || render_loop(config.rate, time, compositor, rx, shared)
            })
            .expect("render thread starts");
        Self {
            tx,
            shared,
            time,
            thread: Some(thread),
        }
    }

    fn post(&self, msg: Msg) {
        // The render thread only stops when the engine is dropped.
        let _ = self.tx.send(msg);
    }

    pub fn command(&self, command: Command) {
        self.post(Msg::Command(command));
    }

    pub fn add_input(&self, input: InputId) {
        self.post(Msg::AddInput(input));
    }

    pub fn remove_input(&self, input: InputId) {
        self.shared.store.remove(input);
        self.post(Msg::RemoveInput(input));
    }

    /// Sets an input's framing (auto tracking sends this every frame it moves).
    pub fn set_crop(&self, input: InputId, crop: Crop) {
        self.post(Msg::SetCrop(input, crop));
    }

    pub fn add_sink(&self, sink: Box<dyn VideoSink>) {
        self.post(Msg::AddSink(sink));
    }

    /// Sends one input's own picture, untouched by the switcher, to `sink`
    /// on every frame of the hub clock: the newest frame, the last one held
    /// through a dropout, or black once the input is lost. So vMix or OBS
    /// get every camera as a steady, frame-locked source of its own.
    pub fn add_input_sink(&self, input: InputId, sink: Box<dyn VideoSink>) {
        self.post(Msg::AddInputSink(input, sink));
    }

    /// Called on the render thread whenever who is live or next changes.
    pub fn on_tally(&self, listener: impl FnMut(&Tally) + Send + 'static) {
        self.post(Msg::OnTally(Box::new(listener)));
    }

    pub fn set_rate(&self, rate: FrameRate) {
        self.post(Msg::SetRate(rate));
    }

    /// Input threads call this with every new frame.
    pub fn push_frame(&self, input: InputId, frame: VideoFrame) {
        self.shared.store.push(input, frame, self.time.now());
    }

    pub fn stats(&self) -> EngineStats {
        *self.shared.stats.lock()
    }

    /// The newest Program, Preview and multiview, for the screens.
    pub fn latest_views(&self) -> Option<RenderedViews> {
        self.shared.views.lock().clone()
    }

    pub fn tally(&self) -> Tally {
        self.shared.tally.lock().clone()
    }

    pub fn frames_received(&self, input: InputId) -> u64 {
        self.shared.store.received(input)
    }
}

impl Drop for Engine {
    fn drop(&mut self) {
        let _ = self.tx.send(Msg::Stop);
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

fn render_loop(
    rate: FrameRate,
    time: SystemTimeSource,
    mut compositor: Box<dyn Compositor>,
    rx: Receiver<Msg>,
    shared: Arc<Shared>,
) {
    let mut clock = FrameClock::new(rate, time);
    compositor.set_rate(rate);
    let mut switcher = Switcher::new();
    let mut inputs: Vec<InputId> = Vec::new();
    let mut crops: HashMap<InputId, Crop> = HashMap::new();
    let mut outputs: Vec<Output> = Vec::new();
    let mut input_outputs: Vec<(InputId, Output)> = Vec::new();
    let mut black: Option<VideoFrame> = None;
    let mut listeners: Vec<TallyListener> = Vec::new();
    let mut last_tally = Tally::default();
    let mut total_ms = 0.0f64;

    loop {
        let tick = clock.wait();
        while let Ok(msg) = rx.try_recv() {
            match msg {
                Msg::Command(c) => switcher.apply(c),
                Msg::AddInput(id) => {
                    if !inputs.contains(&id) {
                        inputs.push(id);
                    }
                }
                Msg::RemoveInput(id) => {
                    inputs.retain(|i| *i != id);
                    input_outputs.retain(|(i, _)| *i != id);
                    crops.remove(&id);
                    switcher.apply(Command::RemoveInput(id));
                }
                Msg::SetCrop(id, crop) => {
                    crops.insert(id, crop);
                }
                Msg::AddSink(sink) => outputs.push(Output::start(sink)),
                Msg::AddInputSink(id, sink) => input_outputs.push((id, Output::start(sink))),
                Msg::OnTally(listener) => listeners.push(listener),
                Msg::SetRate(r) => {
                    clock.set_rate(r);
                    compositor.set_rate(r);
                }
                Msg::Stop => return,
            }
        }

        let started = Instant::now();
        let now = clock.time().now();
        let plan = Plan::build(&switcher, &inputs, &crops);
        let views = compositor.render(&plan, &|id| shared.store.sample(id, now));
        for output in &outputs {
            output.offer(&views.program, tick);
        }
        for (id, output) in &input_outputs {
            match shared.store.sample(*id, now).frame() {
                Some(frame) => output.offer(frame, tick),
                None => {
                    let (w, h) = (views.program.width, views.program.height);
                    let slate =
                        black.get_or_insert_with(|| VideoFrame::solid(w, h, [0, 0, 0, 255]));
                    output.offer(slate, tick);
                }
            }
        }
        let render_ms = started.elapsed().as_secs_f32() * 1000.0;

        {
            let mut stats = shared.stats.lock();
            stats.frames += 1;
            stats.skipped += tick.skipped;
            stats.last_render_ms = render_ms;
            stats.max_render_ms = stats.max_render_ms.max(render_ms);
            total_ms += render_ms as f64;
            stats.avg_render_ms = (total_ms / stats.frames as f64) as f32;
            stats.output_dropped = outputs
                .iter()
                .chain(input_outputs.iter().map(|(_, o)| o))
                .map(|o| o.dropped.load(Ordering::Relaxed))
                .sum();
        }
        *shared.views.lock() = Some(views);

        let tally = switcher.tally();
        if tally != last_tally {
            for listener in &mut listeners {
                listener(&tally);
            }
            *shared.tally.lock() = tally.clone();
            last_tally = tally;
        }

        // Skipped frames still pass time, so a mix keeps its real length.
        for _ in 0..=tick.skipped {
            switcher.tick();
        }
    }
}
