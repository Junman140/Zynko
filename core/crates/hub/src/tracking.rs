//! Auto tracking on the hub: finds people in a camera's own picture, keeps
//! each one's ID, and moves that camera's crop so Program follows them.
//!
//! One worker per tracked camera reads the newest frame about 8 times a
//! second, runs the person model and updates the tracker. Between
//! detections the crop keeps gliding toward its target on every frame.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use zynko_engine::plan::Crop;
use zynko_engine::{Engine, InputId, Tick, VideoFrame, VideoSink};
use zynko_tracking::detect::PersonDetector;
use zynko_tracking::{AutoTracker, CropRect, ShotPreset, TrackerConfig, TrackingMode};

/// How a camera is followed.
#[derive(Clone, Copy, Debug, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Follow {
    /// No tracking: the whole picture.
    #[default]
    Off,
    /// Whoever is most active, switching with a short pause.
    Speaker,
    /// Everyone on stage in one frame.
    Group,
    /// One chosen person, by their tracking ID.
    Person,
}

#[derive(Clone, Copy, Debug, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Shot {
    #[default]
    Auto,
    Close,
    Medium,
    Wide,
}

/// A camera's tracking settings, as the screens set them.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct TrackSettings {
    pub follow: Follow,
    #[serde(default)]
    pub person: Option<u64>,
    #[serde(default)]
    pub shot: Shot,
    /// 0 calm to 1 quick.
    #[serde(default = "half")]
    pub movement: f32,
}

fn half() -> f32 {
    0.5
}

impl Default for TrackSettings {
    fn default() -> Self {
        Self {
            follow: Follow::Off,
            person: None,
            shot: Shot::Auto,
            movement: 0.5,
        }
    }
}

/// One person the tracker sees, for the screens.
#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
pub struct PersonState {
    pub id: u64,
    pub label: String,
    /// 0..1 box in the camera's picture.
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
    pub followed: bool,
    pub holding: bool,
}

/// What tracking is doing on one camera.
#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
pub struct TrackState {
    pub settings: TrackSettings,
    pub people: Vec<PersonState>,
    /// The part of the picture sent to Program, 0..1.
    pub frame: [f32; 4],
    /// Plain words: "Following Pastor", "Looking for people", "Lost, holding".
    pub status: String,
    /// Detections a second, so the operator can see it keeps up.
    pub rate: f32,
}

/// Finds the person model: beside the app in `models/`, in the hub's data
/// folder, in ZYNKO_PERSON_MODEL, or the developer copy on the ThinkPad.
pub fn find_model(data_dir: &Path) -> Option<PathBuf> {
    let mut c: Vec<PathBuf> = Vec::new();
    if let Some(p) = std::env::var_os("ZYNKO_PERSON_MODEL") {
        c.push(PathBuf::from(p));
    }
    if let Ok(exe) = std::env::current_exe()
        && let Some(dir) = exe.parent()
    {
        c.push(dir.join("models").join("yolox_nano.onnx"));
        c.push(dir.join("data").join("models").join("yolox_nano.onnx"));
    }
    c.push(data_dir.join("models").join("yolox_nano.onnx"));
    c.push(data_dir.join("yolox_nano.onnx"));
    if let Some(home) = std::env::var_os("HOME").or_else(|| std::env::var_os("USERPROFILE")) {
        c.push(PathBuf::from(home).join("Public/zynko-models/yolox-nano/yolox_nano.onnx"));
    }
    c.into_iter().find(|p| p.is_file())
}

/// Keeps the newest frame of an input for the worker.
pub struct LatestFrame(pub Arc<Mutex<Option<VideoFrame>>>);

impl VideoSink for LatestFrame {
    fn send(&mut self, frame: &VideoFrame, _tick: &Tick) {
        *self.0.lock() = Some(frame.clone());
    }
}

struct Worker {
    settings: Arc<Mutex<TrackSettings>>,
    state: Arc<Mutex<TrackState>>,
    labels: Arc<Mutex<HashMap<u64, String>>>,
    stop: Arc<AtomicBool>,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl Drop for Worker {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

pub struct Tracking {
    model: Option<PathBuf>,
    program: (u32, u32),
    frames: HashMap<u32, Arc<Mutex<Option<VideoFrame>>>>,
    workers: HashMap<u32, Worker>,
}

impl Tracking {
    pub fn new(model: Option<PathBuf>, program: (u32, u32)) -> Self {
        Self {
            model,
            program,
            frames: HashMap::new(),
            workers: HashMap::new(),
        }
    }

    pub fn has_model(&self) -> bool {
        self.model.is_some()
    }

    /// Change a camera's tracking. Returns a problem in plain words, if any.
    pub fn set(
        &mut self,
        engine: &Arc<Engine>,
        input: u32,
        settings: TrackSettings,
    ) -> Option<String> {
        if settings.follow == Follow::Off {
            self.workers.remove(&input);
            engine.set_crop(InputId(input), Crop::FULL);
            return None;
        }
        if let Some(w) = self.workers.get(&input) {
            *w.settings.lock() = settings;
            return None;
        }
        let Some(model) = self.model.clone() else {
            return Some(
                "Auto tracking needs the person model (yolox_nano.onnx) in a models folder beside the hub app."
                    .into(),
            );
        };
        let latest = self
            .frames
            .entry(input)
            .or_insert_with(|| {
                let slot: Arc<Mutex<Option<VideoFrame>>> = Arc::default();
                engine.add_input_sink(InputId(input), Box::new(LatestFrame(slot.clone())));
                slot
            })
            .clone();
        let settings = Arc::new(Mutex::new(settings));
        let state: Arc<Mutex<TrackState>> = Arc::default();
        let labels: Arc<Mutex<HashMap<u64, String>>> = Arc::default();
        let stop = Arc::new(AtomicBool::new(false));
        let thread = std::thread::Builder::new()
            .name(format!("zynko-track {input}"))
            .spawn({
                let (engine, settings, state, labels, stop) = (
                    engine.clone(),
                    settings.clone(),
                    state.clone(),
                    labels.clone(),
                    stop.clone(),
                );
                let program = self.program;
                move || {
                    run(
                        engine, input, model, latest, settings, state, labels, stop, program,
                    )
                }
            })
            .expect("tracking thread");
        self.workers.insert(
            input,
            Worker {
                settings,
                state,
                labels,
                stop,
                thread: Some(thread),
            },
        );
        None
    }

    pub fn rename(&self, input: u32, person: u64, name: String) {
        if let Some(w) = self.workers.get(&input) {
            w.labels.lock().insert(person, name);
        }
    }

    /// The engine forgets an input's sinks when it is removed.
    pub fn forget(&mut self, input: u32) {
        self.workers.remove(&input);
        self.frames.remove(&input);
    }

    pub fn state(&self, input: u32) -> Option<TrackState> {
        self.workers.get(&input).map(|w| w.state.lock().clone())
    }
}

/// The engine crop for a tracker window, keeping Program's shape.
pub fn to_crop(c: CropRect, src: (u32, u32), program: (u32, u32)) -> Crop {
    match c.source_window(src.0, src.1, program.0, program.1) {
        Some(r) => Crop {
            x: r.x as f32 / src.0 as f32,
            y: r.y as f32 / src.1 as f32,
            w: r.w as f32 / src.0 as f32,
            h: r.h as f32 / src.1 as f32,
        }
        .clamped(),
        None => Crop::FULL,
    }
}

#[allow(clippy::too_many_arguments)]
fn run(
    engine: Arc<Engine>,
    input: u32,
    model: PathBuf,
    latest: Arc<Mutex<Option<VideoFrame>>>,
    settings: Arc<Mutex<TrackSettings>>,
    state: Arc<Mutex<TrackState>>,
    labels: Arc<Mutex<HashMap<u64, String>>>,
    stop: Arc<AtomicBool>,
    program: (u32, u32),
) {
    state.lock().status = "Loading the person model…".into();
    let mut detector = match zynko_tracking::yolox::YoloxDetector::load(&model, 416) {
        Ok(d) => d,
        Err(e) => {
            state.lock().status = e;
            return;
        }
    };
    let mut tracker = AutoTracker::new(TrackerConfig::default());
    let start = Instant::now();
    let now_ms = || start.elapsed().as_millis() as u64;
    let mut last_detect = Instant::now() - Duration::from_secs(1);
    let mut detections = 0u32;
    let mut rate_since = Instant::now();
    let mut rate = 0.0f32;
    let mut src = (1920u32, 1080u32);
    while !stop.load(Ordering::Relaxed) {
        let s = settings.lock().clone();
        tracker.set_mode(match s.follow {
            Follow::Speaker => TrackingMode::AutoSpeaker,
            Follow::Group | Follow::Off => TrackingMode::GroupFrame,
            Follow::Person => match s.person {
                Some(id) => TrackingMode::FollowSelected(id),
                None => TrackingMode::AutoSpeaker,
            },
        });
        tracker.set_shot_override(match s.shot {
            Shot::Auto => ShotPreset::Auto,
            Shot::Close => ShotPreset::Close,
            Shot::Medium => ShotPreset::Medium,
            Shot::Wide => ShotPreset::Wide,
        });
        tracker.config.smoothing_speed = 0.04 + s.movement.clamp(0.0, 1.0) * 0.26;
        for (id, name) in labels.lock().drain() {
            tracker.set_label(id, name);
        }

        if last_detect.elapsed() >= Duration::from_millis(120) {
            let frame = latest.lock().clone();
            if let Some(f) = frame {
                last_detect = Instant::now();
                src = (f.width, f.height);
                let t0 = Instant::now();
                if let Ok(found) = detector.detect(&f.data, f.width, f.height) {
                    let delay = t0.elapsed().as_secs_f32() * 1000.0;
                    let snap = tracker.update(&found, now_ms(), f.width, Some(delay));
                    detections += 1;
                    let mut st = state.lock();
                    st.settings = s.clone();
                    st.people = snap
                        .people
                        .iter()
                        .map(|p| PersonState {
                            id: p.id,
                            label: p.label.clone(),
                            x: p.smooth.x,
                            y: p.smooth.y,
                            w: p.smooth.w,
                            h: p.smooth.h,
                            followed: snap.focused_id == Some(p.id),
                            holding: p.status == zynko_tracking::TrackStatus::Holding,
                        })
                        .collect();
                    st.status = match snap.tally {
                        zynko_tracking::TallyStatus::Tracking if s.follow == Follow::Group => {
                            format!("Framing {} people", st.people.len())
                        }
                        zynko_tracking::TallyStatus::Tracking => {
                            if snap.target_label.is_empty() {
                                "Following".into()
                            } else {
                                format!("Following {}", snap.target_label)
                            }
                        }
                        zynko_tracking::TallyStatus::Holding => {
                            "Lost them, holding the shot".into()
                        }
                        zynko_tracking::TallyStatus::Lost => "Looking for people".into(),
                    };
                }
            }
        }
        if rate_since.elapsed() >= Duration::from_secs(2) {
            rate = detections as f32 / rate_since.elapsed().as_secs_f32();
            detections = 0;
            rate_since = Instant::now();
        }
        let crop = tracker.tick(now_ms());
        let c = to_crop(crop, src, program);
        engine.set_crop(InputId(input), c);
        {
            let mut st = state.lock();
            st.frame = [c.x, c.y, c.w, c.h];
            st.rate = rate;
            st.settings = s;
        }
        std::thread::sleep(Duration::from_millis(33));
    }
    engine.set_crop(InputId(input), Crop::FULL);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn crop_keeps_program_shape() {
        // A 16:9 camera at zoom 2 into a 16:9 Program: half the width and height.
        let c = to_crop(
            CropRect {
                cx: 0.5,
                cy: 0.5,
                zoom: 2.0,
            },
            (1920, 1080),
            (1920, 1080),
        );
        assert!((c.w - 0.5).abs() < 0.01 && (c.h - 0.5).abs() < 0.01);
        assert!((c.x - 0.25).abs() < 0.01);
        // A portrait phone picture into 16:9: full width, a band of the height.
        let p = to_crop(CropRect::default(), (1080, 1920), (1920, 1080));
        assert!((p.w - 1.0).abs() < 0.01 && p.h < 0.4);
    }

    #[test]
    fn settings_read_with_defaults() {
        let s: TrackSettings = serde_json::from_str(r#"{"follow":"group"}"#).unwrap();
        assert_eq!(s.follow, Follow::Group);
        assert_eq!(s.shot, Shot::Auto);
        assert_eq!(s.movement, 0.5);
    }
}
