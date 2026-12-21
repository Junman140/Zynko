//! Auto tracking (virtual PTZ) for hub inputs.
//!
//! One tracker per NDI receive handle. A detector (the phone's ML Kit/Vision
//! boxes, or a hub-side model) submits person boxes; the program output then
//! crops and scales that input so the person stays framed. Detection rate and
//! output rate are independent: the camera window is advanced on every
//! program frame.

use std::collections::HashMap;
use std::sync::{Mutex, OnceLock};
use std::time::Instant;

use zynko_tracking::{
    AutoTracker, NormalizedBox, PersonDetection, PixelRect, ShotPreset, TallyStatus, TrackStatus,
    TrackerConfig, TrackingMode,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AutoTrackMode {
    /// Follow the biggest (closest) person; widen when a second person walks in.
    SinglePerson,
    /// Keep everyone in the shot.
    Group,
    /// Lock on one person by id (falls back to Group when they leave).
    FollowPerson,
    /// Follow whoever is most active, with a cooldown so it doesn't flicker.
    AutoSpeaker,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AutoTrackShot {
    Auto,
    Close,
    Medium,
    Wide,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AutoTrackTally {
    Tracking,
    Holding,
    Lost,
}

/// One person box in normalized `[0, 1]` frame coordinates.
#[derive(Clone, Copy, Debug)]
pub struct AutoTrackDetection {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
    pub confidence: f32,
}

/// Operator settings. `max_zoom` should not exceed source width / program
/// width if the shot must stay sharp (2.0 for 4K into 1080p).
#[derive(Clone, Copy, Debug)]
pub struct AutoTrackSettings {
    pub smoothing_speed: f32,
    pub dead_zone: f32,
    pub hold_ms: u32,
    pub max_zoom: f32,
    pub headroom: bool,
    pub group_padding: f32,
    pub min_confidence: f32,
}

impl Default for AutoTrackSettings {
    fn default() -> Self {
        let c = TrackerConfig::default();
        Self {
            smoothing_speed: c.smoothing_speed,
            dead_zone: c.dead_zone,
            hold_ms: c.hold_duration_ms as u32,
            max_zoom: 2.0,
            headroom: c.rule_of_thirds_headroom,
            group_padding: c.group_padding,
            min_confidence: c.min_confidence,
        }
    }
}

#[derive(Clone, Debug)]
pub struct AutoTrackPerson {
    pub id: u64,
    pub label: String,
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
    pub active: bool,
    pub walking: bool,
}

#[derive(Clone, Debug)]
pub struct AutoTrackStatus {
    pub enabled: bool,
    pub mode: AutoTrackMode,
    pub tally: AutoTrackTally,
    pub shot: AutoTrackShot,
    pub focused_id: Option<u64>,
    pub target_label: String,
    pub crop_cx: f32,
    pub crop_cy: f32,
    pub crop_zoom: f32,
    pub ptz_pan: i32,
    pub ptz_tilt: i32,
    pub ptz_zoom: i32,
    pub people: Vec<AutoTrackPerson>,
    pub detection_frames: u64,
    pub avg_detection_delay_ms: f32,
}

struct Session {
    tracker: AutoTracker,
    epoch: Instant,
    last: Option<AutoTrackStatus>,
}

impl Session {
    fn now_ms(&self) -> u64 {
        self.epoch.elapsed().as_millis() as u64
    }
}

fn sessions() -> &'static Mutex<HashMap<u64, Session>> {
    static SESSIONS: OnceLock<Mutex<HashMap<u64, Session>>> = OnceLock::new();
    SESSIONS.get_or_init(|| Mutex::new(HashMap::new()))
}

fn with_session<T>(
    input_handle: u64,
    f: impl FnOnce(&mut Session) -> Result<T, String>,
) -> Result<T, String> {
    let mut map = sessions()
        .lock()
        .map_err(|_| "Auto tracking state is poisoned".to_string())?;
    let session = map
        .get_mut(&input_handle)
        .ok_or_else(|| format!("Auto tracking is off for input {input_handle}"))?;
    f(session)
}

fn config_from(settings: &AutoTrackSettings) -> Result<TrackerConfig, String> {
    let finite = [
        settings.smoothing_speed,
        settings.dead_zone,
        settings.max_zoom,
        settings.group_padding,
        settings.min_confidence,
    ];
    if finite.iter().any(|v| !v.is_finite()) {
        return Err("Auto tracking settings must be finite numbers".to_string());
    }
    if !(1.0..=4.0).contains(&settings.max_zoom) {
        return Err("Max zoom must be between 1.0 and 4.0".to_string());
    }
    Ok(TrackerConfig {
        smoothing_speed: settings.smoothing_speed.clamp(0.02, 1.0),
        dead_zone: settings.dead_zone.clamp(0.0, 0.4),
        hold_duration_ms: u64::from(settings.hold_ms.min(30_000)),
        max_zoom: settings.max_zoom,
        rule_of_thirds_headroom: settings.headroom,
        group_padding: settings.group_padding.clamp(0.0, 1.0),
        min_confidence: settings.min_confidence.clamp(0.0, 1.0),
        ..TrackerConfig::default()
    })
}

/// Turns auto tracking on for one input (or updates its settings).
#[flutter_rust_bridge::frb(sync)]
pub fn auto_track_enable(input_handle: u64, settings: AutoTrackSettings) -> Result<(), String> {
    let config = config_from(&settings)?;
    let mut map = sessions()
        .lock()
        .map_err(|_| "Auto tracking state is poisoned".to_string())?;
    match map.get_mut(&input_handle) {
        Some(session) => session.tracker.config = config,
        None => {
            let mut tracker = AutoTracker::new(config);
            tracker.set_mode(TrackingMode::SinglePerson);
            map.insert(
                input_handle,
                Session {
                    tracker,
                    epoch: Instant::now(),
                    last: None,
                },
            );
        }
    }
    Ok(())
}

/// Turns auto tracking off; the input goes back to the full frame.
#[flutter_rust_bridge::frb(sync)]
pub fn auto_track_disable(input_handle: u64) -> Result<(), String> {
    stop_worker(input_handle);
    sessions()
        .lock()
        .map_err(|_| "Auto tracking state is poisoned".to_string())?
        .remove(&input_handle);
    Ok(())
}

#[flutter_rust_bridge::frb(sync)]
pub fn auto_track_is_enabled(input_handle: u64) -> bool {
    sessions()
        .lock()
        .map(|map| map.contains_key(&input_handle))
        .unwrap_or(false)
}

#[flutter_rust_bridge::frb(sync)]
pub fn auto_track_set_mode(
    input_handle: u64,
    mode: AutoTrackMode,
    person_id: Option<u64>,
) -> Result<(), String> {
    let mode = match mode {
        AutoTrackMode::SinglePerson => TrackingMode::SinglePerson,
        AutoTrackMode::Group => TrackingMode::GroupFrame,
        AutoTrackMode::AutoSpeaker => TrackingMode::AutoSpeaker,
        AutoTrackMode::FollowPerson => TrackingMode::FollowSelected(
            person_id.ok_or_else(|| "Pick a person to follow".to_string())?,
        ),
    };
    with_session(input_handle, |s| {
        s.tracker.set_mode(mode);
        Ok(())
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn auto_track_set_shot(input_handle: u64, shot: AutoTrackShot) -> Result<(), String> {
    let shot = match shot {
        AutoTrackShot::Auto => ShotPreset::Auto,
        AutoTrackShot::Close => ShotPreset::Close,
        AutoTrackShot::Medium => ShotPreset::Medium,
        AutoTrackShot::Wide => ShotPreset::Wide,
    };
    with_session(input_handle, |s| {
        s.tracker.set_shot_override(shot);
        Ok(())
    })
}

/// Names a tracked person (for example "Pastor") so the operator can pick them.
#[flutter_rust_bridge::frb(sync)]
pub fn auto_track_set_label(
    input_handle: u64,
    person_id: u64,
    label: String,
) -> Result<(), String> {
    let label = label.trim().to_string();
    if label.is_empty() || label.chars().count() > 40 {
        return Err("Label must be 1 to 40 characters".to_string());
    }
    with_session(input_handle, |s| {
        s.tracker.set_label(person_id, label);
        Ok(())
    })
}

/// Forgets all people and ids (for example between services).
#[flutter_rust_bridge::frb(sync)]
pub fn auto_track_reset(input_handle: u64) -> Result<(), String> {
    with_session(input_handle, |s| {
        s.tracker.reset_ids();
        s.last = None;
        Ok(())
    })
}

/// Feeds one detector frame. Call it at the detector's own rate (5 to 30 per
/// second); an empty list means "nobody seen in this frame".
#[flutter_rust_bridge::frb(sync)]
pub fn auto_track_submit_detections(
    input_handle: u64,
    detections: Vec<AutoTrackDetection>,
    frame_width: u32,
    detection_delay_ms: Option<f32>,
) -> Result<AutoTrackStatus, String> {
    if detections.len() > 64 {
        return Err("Too many detections in one frame (max 64)".to_string());
    }
    let boxes: Vec<PersonDetection> = detections
        .iter()
        .filter(|d| {
            [d.x, d.y, d.w, d.h, d.confidence]
                .iter()
                .all(|v| v.is_finite())
        })
        .map(|d| PersonDetection {
            bbox: NormalizedBox::new(
                d.x.clamp(0.0, 1.0),
                d.y.clamp(0.0, 1.0),
                d.w.clamp(0.0, 1.0),
                d.h.clamp(0.0, 1.0),
            ),
            confidence: d.confidence,
        })
        .collect();
    let delay = detection_delay_ms.filter(|v| v.is_finite());
    submit_boxes(input_handle, &boxes, frame_width, delay)
}

fn submit_boxes(
    input_handle: u64,
    boxes: &[PersonDetection],
    frame_width: u32,
    delay: Option<f32>,
) -> Result<AutoTrackStatus, String> {
    with_session(input_handle, |s| {
        let now = s.now_ms();
        let snap = s.tracker.update(boxes, now, frame_width.max(1), delay);
        let status = AutoTrackStatus {
            enabled: true,
            mode: mode_of(s.tracker.mode),
            tally: match snap.tally {
                TallyStatus::Tracking => AutoTrackTally::Tracking,
                TallyStatus::Holding => AutoTrackTally::Holding,
                TallyStatus::Lost => AutoTrackTally::Lost,
            },
            shot: match snap.active_shot {
                ShotPreset::Auto => AutoTrackShot::Auto,
                ShotPreset::Close => AutoTrackShot::Close,
                ShotPreset::Medium => AutoTrackShot::Medium,
                ShotPreset::Wide => AutoTrackShot::Wide,
            },
            focused_id: snap.focused_id,
            target_label: snap.target_label,
            crop_cx: snap.crop.cx,
            crop_cy: snap.crop.cy,
            crop_zoom: snap.crop.zoom,
            ptz_pan: i32::from(snap.ptz.pan),
            ptz_tilt: i32::from(snap.ptz.tilt),
            ptz_zoom: i32::from(snap.ptz.zoom),
            people: snap
                .people
                .iter()
                .map(|p| AutoTrackPerson {
                    id: p.id,
                    label: p.label.clone(),
                    x: p.smooth.x,
                    y: p.smooth.y,
                    w: p.smooth.w,
                    h: p.smooth.h,
                    active: p.status == TrackStatus::Active,
                    walking: p.walking,
                })
                .collect(),
            detection_frames: snap.metrics.detection_frames,
            avg_detection_delay_ms: snap.metrics.avg_detection_delay_ms,
        };
        s.last = Some(status.clone());
        Ok(status)
    })
}

/// Last status for an input, or `None` when tracking is off.
#[flutter_rust_bridge::frb(sync)]
pub fn auto_track_status(input_handle: u64) -> Option<AutoTrackStatus> {
    let map = sessions().lock().ok()?;
    let session = map.get(&input_handle)?;
    Some(session.last.clone().unwrap_or_else(|| AutoTrackStatus {
        enabled: true,
        mode: mode_of(session.tracker.mode),
        tally: AutoTrackTally::Lost,
        shot: AutoTrackShot::Wide,
        focused_id: None,
        target_label: "NONE".to_string(),
        crop_cx: 0.5,
        crop_cy: 0.5,
        crop_zoom: 1.0,
        ptz_pan: 0,
        ptz_tilt: 0,
        ptz_zoom: -100,
        people: Vec::new(),
        detection_frames: 0,
        avg_detection_delay_ms: 0.0,
    }))
}

fn mode_of(mode: TrackingMode) -> AutoTrackMode {
    match mode {
        TrackingMode::SinglePerson => AutoTrackMode::SinglePerson,
        TrackingMode::GroupFrame => AutoTrackMode::Group,
        TrackingMode::FollowSelected(_) => AutoTrackMode::FollowPerson,
        TrackingMode::AutoSpeaker => AutoTrackMode::AutoSpeaker,
    }
}

/// Program-output hook: advances the input's virtual camera one frame and
/// returns the source window to cut, or `None` when tracking is off.
pub(crate) fn program_window(
    input_handle: u64,
    source_w: u32,
    source_h: u32,
    output_w: u32,
    output_h: u32,
) -> Option<PixelRect> {
    let mut map = sessions().lock().ok()?;
    let session = map.get_mut(&input_handle)?;
    let now = session.now_ms();
    let crop = session.tracker.tick(now);
    crop.source_window(source_w, source_h, output_w, output_h)
}

// ---------------------------------------------------------------------------
// Hub-side person detector

type StopFlag = std::sync::Arc<std::sync::atomic::AtomicBool>;

fn workers() -> &'static Mutex<HashMap<u64, StopFlag>> {
    static WORKERS: OnceLock<Mutex<HashMap<u64, StopFlag>>> = OnceLock::new();
    WORKERS.get_or_init(|| Mutex::new(HashMap::new()))
}

fn stop_worker(input_handle: u64) {
    if let Ok(mut map) = workers().lock()
        && let Some(flag) = map.remove(&input_handle)
    {
        flag.store(true, std::sync::atomic::Ordering::Relaxed);
    }
}

/// One decoded frame for the detector: BGRA pixels, size and frame number.
pub(crate) struct DetectorFrame {
    pub data: Vec<u8>,
    pub width: u32,
    pub height: u32,
    pub frame_number: u64,
}

/// Runs `detector` on the newest frame of an input about `per_second` times a
/// second until tracking is turned off for that input or the worker is stopped.
pub(crate) fn spawn_worker(
    input_handle: u64,
    mut detector: Box<dyn zynko_tracking::detect::PersonDetector>,
    mut next_frame: impl FnMut() -> Option<DetectorFrame> + Send + 'static,
    per_second: u32,
) -> Result<(), String> {
    if !auto_track_is_enabled(input_handle) {
        return Err("Turn auto tracking on for this input first".to_string());
    }
    stop_worker(input_handle);
    let stop: StopFlag = Default::default();
    workers()
        .lock()
        .map_err(|_| "Detector registry is poisoned".to_string())?
        .insert(input_handle, stop.clone());
    let interval = std::time::Duration::from_millis(1_000 / u64::from(per_second.clamp(1, 30)));
    std::thread::Builder::new()
        .name(format!("zynko-detect-{input_handle}"))
        .spawn(move || {
            let mut last_frame = None;
            while !stop.load(std::sync::atomic::Ordering::Relaxed) {
                let started = Instant::now();
                if let Some(frame) = next_frame()
                    && last_frame != Some(frame.frame_number)
                {
                    last_frame = Some(frame.frame_number);
                    if let Ok(people) = detector.detect(&frame.data, frame.width, frame.height) {
                        let delay = started.elapsed().as_secs_f32() * 1_000.0;
                        if submit_boxes(input_handle, &people, frame.width, Some(delay)).is_err() {
                            break; // tracking was turned off
                        }
                    }
                }
                if let Some(rest) = interval.checked_sub(started.elapsed()) {
                    std::thread::sleep(rest);
                }
            }
        })
        .map_err(|e| format!("Could not start the detector: {e}"))?;
    Ok(())
}

/// Where the hub looks for the person model when no path is given:
/// `ZYNKO_PERSON_MODEL`, then `models/yolox_nano.onnx` beside the hub app.
fn default_model_path() -> Option<std::path::PathBuf> {
    if let Ok(path) = std::env::var("ZYNKO_PERSON_MODEL")
        && !path.trim().is_empty()
    {
        return Some(path.into());
    }
    let exe = std::env::current_exe().ok()?;
    let candidate = exe.parent()?.join("models").join("yolox_nano.onnx");
    candidate.exists().then_some(candidate)
}

/// True when this build can find people on the hub PC.
#[flutter_rust_bridge::frb(sync)]
pub fn auto_track_hub_detector_available() -> bool {
    cfg!(any(
        target_os = "linux",
        target_os = "windows",
        target_os = "macos"
    )) && default_model_path().is_some_and(|p| p.exists())
}

/// Starts finding people on the hub PC for one input (auto tracking must be
/// on). `model_path` defaults to the bundled YOLOX-nano model.
pub fn auto_track_start_hub_detector(
    input_handle: u64,
    model_path: Option<String>,
    detections_per_second: u32,
) -> Result<(), String> {
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        let path = match model_path {
            Some(p) => std::path::PathBuf::from(p),
            None => default_model_path().ok_or_else(|| {
                "Person model not found. Put yolox_nano.onnx in a models folder beside the hub, \
                 or set ZYNKO_PERSON_MODEL"
                    .to_string()
            })?,
        };
        let detector = zynko_tracking::yolox::YoloxDetector::load(&path, 416)?;
        spawn_worker(
            input_handle,
            Box::new(detector),
            move || {
                crate::ndi_native::desktop::latest_frame(input_handle)
                    .ok()
                    .flatten()
                    .map(|f| DetectorFrame {
                        data: f.data,
                        width: f.width,
                        height: f.height,
                        frame_number: f.frame_number,
                    })
            },
            detections_per_second,
        )
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        let _ = (input_handle, model_path, detections_per_second);
        Err("The hub detector runs on desktop builds only".to_string())
    }
}

/// Stops the hub detector for an input (tracking stays on).
#[flutter_rust_bridge::frb(sync)]
pub fn auto_track_stop_hub_detector(input_handle: u64) {
    stop_worker(input_handle);
}

#[flutter_rust_bridge::frb(sync)]
pub fn auto_track_hub_detector_running(input_handle: u64) -> bool {
    workers()
        .lock()
        .map(|map| map.contains_key(&input_handle))
        .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn person(x: f32) -> AutoTrackDetection {
        AutoTrackDetection {
            x,
            y: 0.2,
            w: 0.12,
            h: 0.5,
            confidence: 0.9,
        }
    }

    #[test]
    fn enable_track_and_disable_one_input() {
        let handle = 9_001;
        assert!(program_window(handle, 1920, 1080, 1920, 1080).is_none());
        auto_track_enable(handle, AutoTrackSettings::default()).unwrap();
        auto_track_set_shot(handle, AutoTrackShot::Close).unwrap();
        let status =
            auto_track_submit_detections(handle, vec![person(0.8)], 1920, Some(20.0)).unwrap();
        assert_eq!(status.tally, AutoTrackTally::Tracking);
        assert_eq!(status.people.len(), 1);
        assert_eq!(status.focused_id, Some(1));

        let window = program_window(handle, 3840, 2160, 1920, 1080).unwrap();
        assert!(window.w < 3840, "zoomed in");
        let expected_h = f64::from(window.w) * 1080.0 / 1920.0;
        assert!(
            (f64::from(window.h) - expected_h).abs() <= 1.0,
            "16:9 window"
        );
        assert!(window.x + window.w <= 3840 && window.y + window.h <= 2160);

        auto_track_set_label(handle, 1, "Pastor".into()).unwrap();
        auto_track_set_mode(handle, AutoTrackMode::FollowPerson, Some(1)).unwrap();
        let status = auto_track_submit_detections(handle, vec![person(0.79)], 1920, None).unwrap();
        assert_eq!(status.mode, AutoTrackMode::FollowPerson);
        assert_eq!(status.target_label, "P1 (Pastor)");

        auto_track_disable(handle).unwrap();
        assert!(!auto_track_is_enabled(handle));
        assert!(program_window(handle, 1920, 1080, 1920, 1080).is_none());
    }

    #[test]
    fn rejects_bad_input() {
        let handle = 9_002;
        assert!(auto_track_set_shot(handle, AutoTrackShot::Wide).is_err());
        let bad = AutoTrackSettings {
            max_zoom: 9.0,
            ..Default::default()
        };
        assert!(auto_track_enable(handle, bad).is_err());
        auto_track_enable(handle, AutoTrackSettings::default()).unwrap();
        assert!(auto_track_set_mode(handle, AutoTrackMode::FollowPerson, None).is_err());
        assert!(auto_track_set_label(handle, 1, "  ".into()).is_err());
        let nan = AutoTrackDetection {
            x: f32::NAN,
            ..person(0.5)
        };
        let status = auto_track_submit_detections(handle, vec![nan], 1920, None).unwrap();
        assert!(status.people.is_empty());
        auto_track_disable(handle).unwrap();
    }

    struct FakeDetector;
    impl zynko_tracking::detect::PersonDetector for FakeDetector {
        fn detect(&mut self, _: &[u8], _: u32, _: u32) -> Result<Vec<PersonDetection>, String> {
            Ok(vec![PersonDetection {
                bbox: NormalizedBox::new(0.6, 0.2, 0.12, 0.5),
                confidence: 0.9,
            }])
        }
    }

    #[test]
    fn worker_feeds_the_tracker_until_tracking_is_turned_off() {
        let handle = 9_003;
        assert!(
            spawn_worker(handle, Box::new(FakeDetector), || None, 10).is_err(),
            "needs tracking on"
        );
        auto_track_enable(handle, AutoTrackSettings::default()).unwrap();
        let mut n = 0;
        spawn_worker(
            handle,
            Box::new(FakeDetector),
            move || {
                n += 1;
                Some(DetectorFrame {
                    data: vec![0; 16],
                    width: 2,
                    height: 2,
                    frame_number: n,
                })
            },
            30,
        )
        .unwrap();
        assert!(auto_track_hub_detector_running(handle));
        let deadline = Instant::now() + std::time::Duration::from_secs(3);
        loop {
            let status = auto_track_status(handle).unwrap();
            if status.detection_frames >= 3 {
                assert_eq!(status.people.len(), 1);
                assert_eq!(status.tally, AutoTrackTally::Tracking);
                break;
            }
            assert!(Instant::now() < deadline, "detector never reported");
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
        auto_track_disable(handle).unwrap();
        assert!(!auto_track_hub_detector_running(handle));
    }
}
