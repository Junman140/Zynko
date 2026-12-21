//! Detector-agnostic single- and multi-person tracking, auto-framing, and
//! PTZ command generation for Zynko's live NDI switcher pipeline.

pub mod detect;
pub mod visca;
#[cfg(feature = "onnx")]
pub mod yolox;

use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashSet, VecDeque};

/// Normalized bounding box with coordinates in `[0.0, 1.0]`.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct NormalizedBox {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

impl NormalizedBox {
    pub fn new(x: f32, y: f32, w: f32, h: f32) -> Self {
        Self { x, y, w, h }
    }

    pub fn center(&self) -> (f32, f32) {
        (self.x + self.w * 0.5, self.y + self.h * 0.5)
    }

    pub fn area(&self) -> f32 {
        self.w.max(0.0) * self.h.max(0.0)
    }

    pub fn iou(&self, other: &Self) -> f32 {
        let x1 = self.x.max(other.x);
        let y1 = self.y.max(other.y);
        let x2 = (self.x + self.w).min(other.x + other.w);
        let y2 = (self.y + self.h).min(other.y + other.h);
        let inter = (x2 - x1).max(0.0) * (y2 - y1).max(0.0);
        if inter <= 0.0 {
            return 0.0;
        }
        let union = self.area() + other.area() - inter;
        if union > 0.0 { inter / union } else { 0.0 }
    }

    pub fn center_distance(&self, other: &Self) -> f32 {
        let (ax, ay) = self.center();
        let (bx, by) = other.center();
        (ax - bx).hypot(ay - by)
    }

    pub fn union(&self, other: &Self) -> Self {
        let min_x = self.x.min(other.x);
        let min_y = self.y.min(other.y);
        let max_x = (self.x + self.w).max(other.x + other.w);
        let max_y = (self.y + self.h).max(other.y + other.h);
        Self {
            x: min_x.clamp(0.0, 1.0),
            y: min_y.clamp(0.0, 1.0),
            w: (max_x - min_x).clamp(0.0, 1.0),
            h: (max_y - min_y).clamp(0.0, 1.0),
        }
    }
}

/// Raw person detection output from any detector backend (e.g. YOLO/ONNX, Vision, MLKit).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct PersonDetection {
    pub bbox: NormalizedBox,
    pub confidence: f32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum TrackStatus {
    Active,
    Holding,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum TallyStatus {
    Tracking,
    Holding,
    Lost,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum ShotPreset {
    Auto,
    Close,
    Medium,
    Wide,
}

impl ShotPreset {
    pub fn zoom_factor(self) -> f32 {
        match self {
            ShotPreset::Wide | ShotPreset::Auto => 1.0,
            ShotPreset::Medium => 1.55,
            ShotPreset::Close => 2.2,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum TrackingMode {
    /// Follow the single largest foreground speaker; auto-zoom out if 2+ people appear.
    SinglePerson,
    /// Frame all active/holding people together with padding.
    GroupFrame,
    /// Lock onto a specific persistent track ID (falls back to GroupFrame if lost past hold).
    FollowSelected(u64),
    /// Automatically follow the most active/foreground person with a cooldown.
    AutoSpeaker,
}

/// Virtual PTZ crop rectangle consumed by `video_compositor::crop_and_scale_bgra`.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct CropRect {
    pub cx: f32,
    pub cy: f32,
    pub zoom: f32,
}

/// Integer pixel window inside a source frame.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct PixelRect {
    pub x: u32,
    pub y: u32,
    pub w: u32,
    pub h: u32,
}

impl CropRect {
    /// Keeps zoom in `[1, max_zoom]` and moves the centre so the whole window
    /// stays inside the frame (no black edges at the frame borders).
    pub fn clamped(self, max_zoom: f32) -> Self {
        let zoom = if self.zoom.is_finite() {
            self.zoom.clamp(1.0, max_zoom.max(1.0))
        } else {
            1.0
        };
        let half = 0.5 / zoom;
        let fix = |v: f32| {
            if v.is_finite() {
                v.clamp(half, 1.0 - half)
            } else {
                0.5
            }
        };
        Self {
            cx: fix(self.cx),
            cy: fix(self.cy),
            zoom,
        }
    }

    /// Source pixels to cut out for an `output_w` x `output_h` program frame.
    /// At zoom 1 this is the largest window of the output's shape that fits
    /// the source; higher zoom shrinks it around `(cx, cy)`.
    pub fn source_window(
        &self,
        source_w: u32,
        source_h: u32,
        output_w: u32,
        output_h: u32,
    ) -> Option<PixelRect> {
        if source_w == 0 || source_h == 0 || output_w == 0 || output_h == 0 {
            return None;
        }
        let c = self.clamped(f32::MAX);
        let (sw, sh) = (source_w as f64, source_h as f64);
        let out_aspect = output_w as f64 / output_h as f64;
        let (base_w, base_h) = if sw / sh > out_aspect {
            (sh * out_aspect, sh)
        } else {
            (sw, sw / out_aspect)
        };
        let w = (base_w / f64::from(c.zoom)).round().clamp(1.0, sw);
        let h = (base_h / f64::from(c.zoom)).round().clamp(1.0, sh);
        let x = (f64::from(c.cx) * sw - w / 2.0).round().clamp(0.0, sw - w);
        let y = (f64::from(c.cy) * sh - h / 2.0).round().clamp(0.0, sh - h);
        Some(PixelRect {
            x: x as u32,
            y: y as u32,
            w: w as u32,
            h: h as u32,
        })
    }
}

impl Default for CropRect {
    fn default() -> Self {
        Self {
            cx: 0.5,
            cy: 0.5,
            zoom: 1.0,
        }
    }
}

/// Normalized Pan/Tilt/Zoom command values in `[-100, 100]` for real PTZ bridges
/// (VISCA over IP, ONVIF, HTTP/REST).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct PtzCommand {
    pub pan: i8,
    pub tilt: i8,
    pub zoom: i8,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PtzLogEntry {
    pub timestamp_ms: u64,
    pub command: PtzCommand,
    pub label: String,
}

/// Fixed-capacity ring buffer keeping the last `capacity` (default 20) PTZ commands.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PtzCommandLog {
    capacity: usize,
    entries: VecDeque<PtzLogEntry>,
}

impl Default for PtzCommandLog {
    fn default() -> Self {
        Self::new(20)
    }
}

impl PtzCommandLog {
    pub fn new(capacity: usize) -> Self {
        Self {
            capacity: capacity.max(1),
            entries: VecDeque::with_capacity(capacity.max(1)),
        }
    }

    pub fn push(&mut self, timestamp_ms: u64, command: PtzCommand, label: impl Into<String>) {
        if self.entries.len() == self.capacity {
            self.entries.pop_back();
        }
        self.entries.push_front(PtzLogEntry {
            timestamp_ms,
            command,
            label: label.into(),
        });
    }

    pub fn entries(&self) -> impl Iterator<Item = &PtzLogEntry> {
        self.entries.iter()
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    pub fn clear(&mut self) {
        self.entries.clear();
    }

    pub fn export_text(&self) -> String {
        if self.entries.is_empty() {
            return "No commands logged yet.".to_string();
        }
        self.entries
            .iter()
            .map(|e| {
                format!(
                    "{}ms | PAN {:+} | TILT {:+} | ZOOM {:+} | {}",
                    e.timestamp_ms, e.command.pan, e.command.tilt, e.command.zoom, e.label
                )
            })
            .collect::<Vec<_>>()
            .join("\n")
    }
}

/// Tunable parameters for tracking, smoothing, and shot rules.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct TrackerConfig {
    /// Minimum detector confidence to accept a person box (`[0.0, 1.0]`).
    pub min_confidence: f32,
    /// EMA smoothing speed factor (`[0.02, 1.0]`; higher = faster response).
    pub smoothing_speed: f32,
    /// Center dead zone fraction (`[0.0, 0.4]`) ignoring minor jitter.
    pub dead_zone: f32,
    /// Milliseconds to coast/hold a lost person ID before dropping and widening.
    pub hold_duration_ms: u64,
    /// Milliseconds standing still before auto-zooming to Close.
    pub still_zoom_in_ms: u64,
    /// Cooldown in milliseconds before AutoSpeaker switches targets.
    pub auto_speaker_cooldown_ms: u64,
    /// Padding fraction added around the union bounding box in GroupFrame mode.
    pub group_padding: f32,
    /// Maximum number of concurrent people to track.
    pub max_people: usize,
    /// Keep tracked speaker framed with rule-of-thirds headroom.
    pub rule_of_thirds_headroom: bool,
    /// Fallback from FollowSelected to GroupFrame when the selected ID expires.
    pub fallback_to_group: bool,
    /// Number of trail center points retained per tracked person.
    pub max_trail_len: usize,
    /// Max normalized centroid distance allowed for matching without IoU overlap.
    pub max_match_distance: f32,
    /// Normalized centroid shift per detection frame considered "walking".
    pub walking_threshold: f32,
    /// Minimum time (ms) without walking movement before marking a person still.
    pub still_debounce_ms: u64,
    /// Largest virtual zoom. Keep it at or below source width / output width
    /// (for example 2.0 for a 4K source feeding a 1080p program) to stay sharp.
    pub max_zoom: f32,
}

impl Default for TrackerConfig {
    fn default() -> Self {
        Self {
            min_confidence: 0.4,
            smoothing_speed: 0.13,
            dead_zone: 0.08,
            hold_duration_ms: 2_000,
            still_zoom_in_ms: 10_000,
            auto_speaker_cooldown_ms: 2_500,
            group_padding: 0.18,
            max_people: 10,
            rule_of_thirds_headroom: true,
            fallback_to_group: true,
            max_trail_len: 26,
            max_match_distance: 0.22,
            walking_threshold: 0.02,
            still_debounce_ms: 1_200,
            max_zoom: 2.2,
        }
    }
}

/// Persistent tracked person state.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TrackedPerson {
    pub id: u64,
    pub label: String,
    pub raw: NormalizedBox,
    pub smooth: NormalizedBox,
    pub confidence: f32,
    pub status: TrackStatus,
    pub walking: bool,
    pub activity: f32,
    pub last_seen_ms: u64,
    pub last_move_ms: u64,
    pub hits: u64,
    pub trail: VecDeque<(f32, f32)>,
}

/// Cumulative tracking diagnostics (for Test Mode and operator telemetry).
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct TrackingMetrics {
    pub active_people: usize,
    pub peak_people: usize,
    pub total_ids: u64,
    pub lost_events: u64,
    pub focus_switches: u64,
    pub max_jump_px: f32,
    pub detection_frames: u64,
    pub avg_detection_delay_ms: f32,
    delay_sum_ms: f64,
}

/// Output snapshot produced on every tracker update tick.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TrackingSnapshot {
    pub tally: TallyStatus,
    pub active_shot: ShotPreset,
    pub focused_id: Option<u64>,
    pub target_label: String,
    pub crop: CropRect,
    pub ptz: PtzCommand,
    pub group_box: Option<NormalizedBox>,
    pub people: Vec<TrackedPerson>,
    pub metrics: TrackingMetrics,
}

/// Core tracking, ID association, auto-framing, and PTZ engine.
pub struct AutoTracker {
    pub config: TrackerConfig,
    pub mode: TrackingMode,
    pub shot_override: ShotPreset,
    pub command_log: PtzCommandLog,
    next_id: u64,
    tracks: BTreeMap<u64, TrackedPerson>,
    custom_labels: BTreeMap<u64, String>,
    cam: CropRect,
    target_cam: CropRect,
    last_focus_id: Option<FocusKey>,
    last_auto_switch_ms: u64,
    was_tracking: bool,
    metrics: TrackingMetrics,
    last_cam_ms: Option<u64>,
    last_tally: TallyStatus,
}

/// Smoothing speeds are defined per 33 ms (about one 30 fps frame), so camera
/// motion looks the same whether detections arrive at 5, 15 or 60 per second.
pub const REFERENCE_FRAME_MS: u64 = 33;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum FocusKey {
    Group,
    Person(u64),
}

impl AutoTracker {
    pub fn new(config: TrackerConfig) -> Self {
        Self {
            config,
            mode: TrackingMode::GroupFrame,
            shot_override: ShotPreset::Auto,
            command_log: PtzCommandLog::default(),
            next_id: 1,
            tracks: BTreeMap::new(),
            custom_labels: BTreeMap::new(),
            cam: CropRect::default(),
            target_cam: CropRect::default(),
            last_focus_id: None,
            last_auto_switch_ms: 0,
            was_tracking: false,
            metrics: TrackingMetrics::default(),
            last_cam_ms: None,
            last_tally: TallyStatus::Lost,
        }
    }

    /// Current (smoothed) virtual camera window.
    pub fn crop(&self) -> CropRect {
        self.cam
    }

    /// Advances only the virtual camera toward its target. Call this once per
    /// output frame between detector updates so pans stay smooth when the
    /// detector runs slower than the program frame rate.
    pub fn tick(&mut self, now_ms: u64) -> CropRect {
        self.advance_camera(now_ms, self.last_tally == TallyStatus::Lost);
        self.cam
    }

    fn advance_camera(&mut self, now_ms: u64, lost: bool) {
        let dt = match self.last_cam_ms {
            Some(previous) => now_ms.saturating_sub(previous),
            None => REFERENCE_FRAME_MS,
        };
        self.last_cam_ms = Some(now_ms);
        if dt == 0 {
            return;
        }
        let speed = self.config.smoothing_speed.clamp(0.02, 1.0);
        let pos_speed = if lost {
            (speed * 0.45).max(0.02)
        } else {
            speed
        };
        let zoom_speed = (speed * 0.65).clamp(0.02, 1.0);
        let k = dt as f32 / REFERENCE_FRAME_MS as f32;
        let a_pos = 1.0 - (1.0 - pos_speed).powf(k);
        let a_zoom = 1.0 - (1.0 - zoom_speed).powf(k);
        self.cam.cx = lerp(self.cam.cx, self.target_cam.cx, a_pos);
        self.cam.cy = lerp(self.cam.cy, self.target_cam.cy, a_pos);
        self.cam.zoom = lerp(self.cam.zoom, self.target_cam.zoom, a_zoom);
        self.cam = self.cam.clamped(self.config.max_zoom);
    }

    pub fn set_mode(&mut self, mode: TrackingMode) {
        self.mode = mode;
    }

    pub fn set_shot_override(&mut self, shot: ShotPreset) {
        self.shot_override = shot;
    }

    pub fn set_label(&mut self, track_id: u64, label: impl Into<String>) {
        let label = label.into();
        self.custom_labels.insert(track_id, label.clone());
        if let Some(track) = self.tracks.get_mut(&track_id) {
            track.label = label;
        }
    }

    pub fn reset_ids(&mut self) {
        self.tracks.clear();
        self.custom_labels.clear();
        self.next_id = 1;
        self.last_focus_id = None;
        self.was_tracking = false;
        if matches!(self.mode, TrackingMode::FollowSelected(_)) && self.config.fallback_to_group {
            self.mode = TrackingMode::GroupFrame;
        }
        self.metrics = TrackingMetrics::default();
    }

    pub fn reset_metrics(&mut self) {
        let active_people = self
            .tracks
            .values()
            .filter(|t| t.status == TrackStatus::Active)
            .count();
        self.metrics = TrackingMetrics {
            active_people,
            total_ids: self.tracks.len() as u64,
            ..TrackingMetrics::default()
        };
    }

    /// Processes a batch of person detections at `now_ms`, updating persistent IDs,
    /// smoothing, framing rules, virtual PTZ crop, and hardware PTZ commands.
    pub fn update(
        &mut self,
        detections: &[PersonDetection],
        now_ms: u64,
        frame_width_px: u32,
        detection_delay_ms: Option<f32>,
    ) -> TrackingSnapshot {
        if let Some(delay) = detection_delay_ms {
            self.metrics.detection_frames += 1;
            self.metrics.delay_sum_ms += f64::from(delay.max(0.0));
            self.metrics.avg_detection_delay_ms =
                (self.metrics.delay_sum_ms / self.metrics.detection_frames as f64) as f32;
        }

        let mut filtered: Vec<PersonDetection> = detections
            .iter()
            .copied()
            .filter(|d| d.confidence >= self.config.min_confidence && d.bbox.area() > 0.0)
            .collect();
        filtered.sort_by(|a, b| {
            b.bbox
                .area()
                .partial_cmp(&a.bbox.area())
                .unwrap_or(std::cmp::Ordering::Equal)
        });
        filtered.truncate(self.config.max_people.max(1));

        self.associate_detections(&filtered, now_ms, frame_width_px);
        self.smooth_tracks();

        let group_box = self.compute_group_box();
        let (tally, active_shot, focused_id, target_label) = self.update_framing(now_ms, group_box);

        self.last_tally = tally;
        self.advance_camera(now_ms, tally == TallyStatus::Lost);

        let ptz = self.compute_ptz(tally);
        if tally != TallyStatus::Lost || (self.cam.zoom - 1.0).abs() > 0.05 {
            self.command_log.push(now_ms, ptz, target_label.clone());
        }

        let active_count = self
            .tracks
            .values()
            .filter(|t| t.status == TrackStatus::Active)
            .count();
        self.metrics.active_people = active_count;
        if active_count > self.metrics.peak_people {
            self.metrics.peak_people = active_count;
        }

        TrackingSnapshot {
            tally,
            active_shot,
            focused_id,
            target_label,
            crop: self.cam,
            ptz,
            group_box,
            people: self.tracks.values().cloned().collect(),
            metrics: self.metrics,
        }
    }

    fn associate_detections(
        &mut self,
        detections: &[PersonDetection],
        now_ms: u64,
        frame_width_px: u32,
    ) {
        let mut pairs: Vec<(u64, usize, f32)> = Vec::new();
        for track in self.tracks.values() {
            for (di, det) in detections.iter().enumerate() {
                let iou = track.raw.iou(&det.bbox);
                let dist = track.raw.center_distance(&det.bbox);
                if iou > 0.1 || dist < self.config.max_match_distance {
                    let score =
                        iou * 2.0 + (self.config.max_match_distance + 0.06 - dist).max(0.0) * 3.0;
                    pairs.push((track.id, di, score));
                }
            }
        }
        pairs.sort_by(|a, b| b.2.partial_cmp(&a.2).unwrap_or(std::cmp::Ordering::Equal));

        let mut matched_tracks = HashSet::new();
        let mut matched_dets = HashSet::new();
        let fw = frame_width_px.max(1) as f32;

        for (track_id, di, _) in pairs {
            if matched_tracks.contains(&track_id) || matched_dets.contains(&di) {
                continue;
            }
            matched_tracks.insert(track_id);
            matched_dets.insert(di);

            if let Some(track) = self.tracks.get_mut(&track_id) {
                let det = detections[di];
                let norm_move = track.raw.center_distance(&det.bbox);
                let jump_px = norm_move * fw;
                if jump_px > self.metrics.max_jump_px {
                    self.metrics.max_jump_px = jump_px;
                }

                track.activity = track.activity * 0.78 + norm_move * 18.0;
                if norm_move > self.config.walking_threshold {
                    track.last_move_ms = now_ms;
                    track.walking = true;
                } else if now_ms.saturating_sub(track.last_move_ms) > self.config.still_debounce_ms
                {
                    track.walking = false;
                }

                track.raw = det.bbox;
                track.confidence = det.confidence;
                track.last_seen_ms = now_ms;
                track.status = TrackStatus::Active;
                track.hits += 1;
            }
        }

        for (di, det) in detections.iter().enumerate() {
            if matched_dets.contains(&di) {
                continue;
            }
            let id = self.next_id;
            self.next_id += 1;
            let label = self
                .custom_labels
                .get(&id)
                .cloned()
                .unwrap_or_else(|| format!("Person {id}"));
            self.tracks.insert(
                id,
                TrackedPerson {
                    id,
                    label,
                    raw: det.bbox,
                    smooth: det.bbox,
                    confidence: det.confidence,
                    status: TrackStatus::Active,
                    walking: false,
                    activity: 0.0,
                    last_seen_ms: now_ms,
                    last_move_ms: now_ms,
                    hits: 1,
                    trail: VecDeque::with_capacity(self.config.max_trail_len.max(1)),
                },
            );
            self.metrics.total_ids += 1;
        }

        let hold_ms = self.config.hold_duration_ms;
        let mut expired = Vec::new();
        for (id, track) in &mut self.tracks {
            if matched_tracks.contains(id) || track.last_seen_ms == now_ms {
                continue;
            }
            if now_ms.saturating_sub(track.last_seen_ms) <= hold_ms {
                track.status = TrackStatus::Holding;
                track.activity *= 0.85;
            } else {
                expired.push(*id);
            }
        }
        for id in expired {
            self.tracks.remove(&id);
            if matches!(self.mode, TrackingMode::FollowSelected(sel) if sel == id)
                && self.config.fallback_to_group
            {
                self.mode = TrackingMode::GroupFrame;
            }
        }
    }

    fn smooth_tracks(&mut self) {
        let speed = self.config.smoothing_speed.clamp(0.02, 1.0);
        let move_thresh = self.config.dead_zone * 0.15;
        let max_trail = self.config.max_trail_len;

        for track in self.tracks.values_mut() {
            let (rcx, rcy) = track.raw.center();
            let (scx, scy) = track.smooth.center();
            if (rcx - scx).abs() > move_thresh || (rcy - scy).abs() > move_thresh {
                track.smooth.x = lerp(track.smooth.x, track.raw.x, speed);
                track.smooth.y = lerp(track.smooth.y, track.raw.y, speed);
            }
            let size_speed = (speed * 0.85).clamp(0.02, 1.0);
            track.smooth.w = lerp(track.smooth.w, track.raw.w, size_speed);
            track.smooth.h = lerp(track.smooth.h, track.raw.h, size_speed);

            if track.status == TrackStatus::Active && max_trail > 0 {
                if track.trail.len() == max_trail {
                    track.trail.pop_front();
                }
                track.trail.push_back(track.smooth.center());
            }
        }
    }

    fn compute_group_box(&self) -> Option<NormalizedBox> {
        let mut iter = self.tracks.values();
        let first = iter.next()?.smooth;
        Some(iter.fold(first, |acc, t| acc.union(&t.smooth)))
    }

    fn update_framing(
        &mut self,
        now_ms: u64,
        group_box: Option<NormalizedBox>,
    ) -> (TallyStatus, ShotPreset, Option<u64>, String) {
        let Some(ub) = group_box else {
            if self.was_tracking {
                self.metrics.lost_events += 1;
                self.was_tracking = false;
            }
            self.target_cam = CropRect {
                cx: 0.5,
                cy: 0.5,
                zoom: if self.shot_override == ShotPreset::Auto {
                    1.0
                } else {
                    self.shot_override.zoom_factor()
                },
            };
            return (
                TallyStatus::Lost,
                ShotPreset::Wide,
                None,
                "NONE".to_string(),
            );
        };

        self.was_tracking = true;
        let active_count = self
            .tracks
            .values()
            .filter(|t| t.status == TrackStatus::Active)
            .count();

        let focus_track_id = match self.mode {
            TrackingMode::SinglePerson => self
                .tracks
                .values()
                .filter(|t| t.status == TrackStatus::Active)
                .max_by(|a, b| {
                    a.smooth
                        .area()
                        .partial_cmp(&b.smooth.area())
                        .unwrap_or(std::cmp::Ordering::Equal)
                })
                .or_else(|| self.tracks.values().next())
                .map(|t| t.id),
            TrackingMode::GroupFrame => None,
            TrackingMode::FollowSelected(id) => {
                if self.tracks.contains_key(&id) {
                    Some(id)
                } else if self.config.fallback_to_group {
                    None
                } else {
                    self.tracks.keys().next().copied()
                }
            }
            TrackingMode::AutoSpeaker => self.pick_auto_speaker(now_ms),
        };

        if let Some(fid) = focus_track_id
            && let Some(track) = self.tracks.get(&fid)
        {
            let tally = if track.status == TrackStatus::Active {
                TallyStatus::Tracking
            } else {
                TallyStatus::Holding
            };
            let still_ms = now_ms.saturating_sub(track.last_move_ms);
            let shot = if self.shot_override != ShotPreset::Auto {
                self.shot_override
            } else if matches!(self.mode, TrackingMode::SinglePerson) && active_count >= 2 {
                ShotPreset::Wide
            } else if track.walking {
                if matches!(self.mode, TrackingMode::SinglePerson) {
                    ShotPreset::Wide
                } else {
                    ShotPreset::Medium
                }
            } else if still_ms >= self.config.still_zoom_in_ms {
                ShotPreset::Close
            } else {
                ShotPreset::Medium
            };

            let (cx, _) = track.smooth.center();
            let cy = if self.config.rule_of_thirds_headroom {
                track.smooth.y + track.smooth.h * 0.38
            } else {
                track.smooth.y + track.smooth.h * 0.5
            };
            let label = format!("P{fid} ({})", track.label);
            self.target_cam = CropRect {
                cx: cx.clamp(0.0, 1.0),
                cy: cy.clamp(0.0, 1.0),
                zoom: shot.zoom_factor().min(self.config.max_zoom.max(1.0)),
            };
            self.record_focus_change(FocusKey::Person(fid));
            return (tally, shot, Some(fid), label);
        }

        // GroupFrame fallback/primary
        let tally = if active_count > 0 {
            TallyStatus::Tracking
        } else {
            TallyStatus::Holding
        };
        let pad_w = ub.w * (1.0 + self.config.group_padding * 2.0);
        let pad_h = ub.h * (1.0 + self.config.group_padding * 2.0);
        let auto_zoom = (1.0 / pad_w.max(0.05))
            .min(1.0 / pad_h.max(0.05))
            .clamp(1.0, self.config.max_zoom.max(1.0));
        let zoom = if self.shot_override == ShotPreset::Auto {
            auto_zoom
        } else {
            self.shot_override
                .zoom_factor()
                .min(self.config.max_zoom.max(1.0))
        };
        let shot = if zoom > 1.85 {
            ShotPreset::Close
        } else if zoom > 1.28 {
            ShotPreset::Medium
        } else {
            ShotPreset::Wide
        };
        self.target_cam = CropRect {
            cx: (ub.x + ub.w * 0.5).clamp(0.0, 1.0),
            cy: (ub.y + ub.h * 0.46).clamp(0.0, 1.0),
            zoom,
        };
        self.record_focus_change(FocusKey::Group);
        (tally, shot, None, format!("GROUP ({active_count})"))
    }

    fn pick_auto_speaker(&mut self, now_ms: u64) -> Option<u64> {
        let best = self
            .tracks
            .values()
            .filter(|t| t.status == TrackStatus::Active)
            .max_by(|a, b| {
                let sa = a.activity * 1.4 + a.smooth.area() * 2.5;
                let sb = b.activity * 1.4 + b.smooth.area() * 2.5;
                sa.partial_cmp(&sb).unwrap_or(std::cmp::Ordering::Equal)
            })
            .or_else(|| self.tracks.values().next())
            .map(|t| t.id)?;

        if let Some(FocusKey::Person(current)) = self.last_focus_id
            && self.tracks.contains_key(&current)
            && current != best
            && now_ms.saturating_sub(self.last_auto_switch_ms)
                < self.config.auto_speaker_cooldown_ms
        {
            return Some(current);
        }

        self.last_auto_switch_ms = now_ms;
        Some(best)
    }

    fn record_focus_change(&mut self, next: FocusKey) {
        if let Some(prev) = self.last_focus_id
            && prev != next
        {
            self.metrics.focus_switches += 1;
        }
        self.last_focus_id = Some(next);
    }

    fn compute_ptz(&self, tally: TallyStatus) -> PtzCommand {
        let (mut pan, mut tilt) = (0_i8, 0_i8);
        if tally != TallyStatus::Lost {
            let dz_half = self.config.dead_zone * 0.5;
            let dx = self.target_cam.cx - 0.5;
            let dy = self.target_cam.cy - 0.5;
            if dx.abs() >= dz_half {
                pan = (dx * 200.0).round().clamp(-100.0, 100.0) as i8;
            }
            if dy.abs() >= dz_half {
                tilt = (-dy * 200.0).round().clamp(-100.0, 100.0) as i8;
            }
        }
        let zoom_span = (self.config.max_zoom - 1.0).max(0.01);
        let zoom = (((self.cam.zoom - 1.0) / zoom_span) * 200.0 - 100.0)
            .round()
            .clamp(-100.0, 100.0) as i8;
        PtzCommand { pan, tilt, zoom }
    }
}

fn lerp(a: f32, b: f32, t: f32) -> f32 {
    a + (b - a) * t
}

#[cfg(test)]
mod tests {
    use super::*;

    fn det(x: f32, y: f32, w: f32, h: f32, confidence: f32) -> PersonDetection {
        PersonDetection {
            bbox: NormalizedBox::new(x, y, w, h),
            confidence,
        }
    }

    #[test]
    fn single_person_still_zooms_close_and_two_people_widen() {
        let mut tracker = AutoTracker::new(TrackerConfig {
            smoothing_speed: 1.0,
            ..Default::default()
        });
        tracker.set_mode(TrackingMode::SinglePerson);

        let speaker = [det(0.4, 0.2, 0.2, 0.5, 0.9)];
        let s1 = tracker.update(&speaker, 0, 1280, Some(15.0));
        assert_eq!(s1.tally, TallyStatus::Tracking);
        assert_eq!(s1.active_shot, ShotPreset::Medium);
        assert_eq!(s1.focused_id, Some(1));

        // Still for 10 seconds -> zooms to Close
        let s2 = tracker.update(&speaker, 10_500, 1280, Some(17.0));
        assert_eq!(s2.active_shot, ShotPreset::Close);
        assert!((s2.crop.zoom - 2.2).abs() < 0.01);

        // Second person appears -> switches to Wide
        let two = [det(0.2, 0.2, 0.2, 0.5, 0.9), det(0.6, 0.2, 0.2, 0.5, 0.85)];
        let s3 = tracker.update(&two, 11_000, 1280, Some(18.0));
        assert_eq!(s3.active_shot, ShotPreset::Wide);
        assert_eq!(s3.metrics.active_people, 2);
        assert_eq!(s3.metrics.peak_people, 2);
    }

    #[test]
    fn lost_person_holds_then_widens_and_increments_lost_metric() {
        let mut tracker = AutoTracker::new(TrackerConfig {
            hold_duration_ms: 2_000,
            smoothing_speed: 0.5,
            ..Default::default()
        });
        tracker.set_mode(TrackingMode::SinglePerson);

        tracker.update(&[det(0.6, 0.2, 0.2, 0.5, 0.95)], 0, 1280, None);

        // Disappears for 1.5s -> still Holding
        let hold = tracker.update(&[], 1_500, 1280, None);
        assert_eq!(hold.tally, TallyStatus::Holding);
        assert_eq!(hold.metrics.lost_events, 0);

        // Disappears past 2s -> Lost and returns toward Wide
        let lost = tracker.update(&[], 2_500, 1280, None);
        assert_eq!(lost.tally, TallyStatus::Lost);
        assert_eq!(lost.active_shot, ShotPreset::Wide);
        assert_eq!(lost.metrics.lost_events, 1);
        assert_eq!(lost.ptz.pan, 0);
        assert_eq!(lost.ptz.tilt, 0);
    }

    #[test]
    fn multi_person_keeps_persistent_ids_across_motion_and_brief_occlusion() {
        let mut tracker = AutoTracker::new(TrackerConfig::default());
        tracker.set_mode(TrackingMode::GroupFrame);

        let f0 = tracker.update(
            &[det(0.1, 0.2, 0.15, 0.5, 0.9), det(0.7, 0.2, 0.15, 0.5, 0.9)],
            0,
            1920,
            None,
        );
        assert_eq!(f0.people.len(), 2);
        let ids0: Vec<u64> = f0.people.iter().map(|p| p.id).collect();
        assert_eq!(ids0, vec![1, 2]);

        // Slight motion + P2 briefly occluded behind a lectern
        let f1 = tracker.update(&[det(0.14, 0.2, 0.15, 0.5, 0.92)], 500, 1920, None);
        assert_eq!(f1.people.len(), 2);
        assert_eq!(f1.people[0].status, TrackStatus::Active);
        assert_eq!(f1.people[1].status, TrackStatus::Holding);

        // P2 reappears -> keeps ID 2
        let f2 = tracker.update(
            &[
                det(0.16, 0.2, 0.15, 0.5, 0.9),
                det(0.72, 0.2, 0.15, 0.5, 0.9),
            ],
            1_000,
            1920,
            None,
        );
        assert_eq!(f2.metrics.total_ids, 2);
        assert_eq!(f2.people[1].id, 2);
        assert_eq!(f2.people[1].status, TrackStatus::Active);
    }

    #[test]
    fn follow_selected_falls_back_to_group_and_respects_custom_label() {
        let mut tracker = AutoTracker::new(TrackerConfig {
            hold_duration_ms: 1_000,
            fallback_to_group: true,
            ..Default::default()
        });
        tracker.update(
            &[det(0.1, 0.2, 0.15, 0.5, 0.9), det(0.7, 0.2, 0.15, 0.5, 0.9)],
            0,
            1280,
            None,
        );
        tracker.set_label(2, "Pastor");
        tracker.set_mode(TrackingMode::FollowSelected(2));

        let locked = tracker.update(
            &[det(0.1, 0.2, 0.15, 0.5, 0.9), det(0.7, 0.2, 0.15, 0.5, 0.9)],
            200,
            1280,
            None,
        );
        assert_eq!(locked.focused_id, Some(2));
        assert_eq!(locked.target_label, "P2 (Pastor)");

        // Person 2 disappears past hold -> auto-fallback to GroupFrame
        let fallback = tracker.update(&[det(0.1, 0.2, 0.15, 0.5, 0.9)], 1_500, 1280, None);
        assert_eq!(fallback.focused_id, None);
        assert!(fallback.target_label.starts_with("GROUP"));
        assert_eq!(tracker.mode, TrackingMode::GroupFrame);
    }

    #[test]
    fn auto_speaker_respects_cooldown_and_ptz_log_caps_at_20() {
        let mut tracker = AutoTracker::new(TrackerConfig {
            auto_speaker_cooldown_ms: 2_500,
            dead_zone: 0.1,
            ..Default::default()
        });
        tracker.set_mode(TrackingMode::AutoSpeaker);

        // Two people enter; P1 initially focused
        let f0 = tracker.update(
            &[det(0.1, 0.2, 0.2, 0.5, 0.9), det(0.7, 0.2, 0.18, 0.5, 0.9)],
            0,
            1280,
            None,
        );
        let initial = f0.focused_id.unwrap();

        // P2 moves sharply within cooldown -> focus must stay on initial
        let f1 = tracker.update(
            &[det(0.1, 0.2, 0.2, 0.5, 0.9), det(0.55, 0.2, 0.18, 0.5, 0.9)],
            500,
            1280,
            None,
        );
        assert_eq!(f1.focused_id, Some(initial));

        // After cooldown expires -> switches to P2
        let f2 = tracker.update(
            &[det(0.1, 0.2, 0.2, 0.5, 0.9), det(0.68, 0.2, 0.18, 0.5, 0.9)],
            3_000,
            1280,
            None,
        );
        assert_eq!(f2.focused_id, Some(2));
        assert!(f2.metrics.focus_switches >= 1);

        // Ring buffer caps at 20 entries and formats text
        for i in 0..30 {
            tracker.command_log.push(
                i * 100,
                PtzCommand {
                    pan: 10,
                    tilt: -5,
                    zoom: 25,
                },
                "TEST",
            );
        }
        assert_eq!(tracker.command_log.len(), 20);
        assert!(tracker.command_log.export_text().contains("PAN +10"));
    }

    #[test]
    fn crop_window_keeps_output_shape_and_stays_inside_frame() {
        let full = CropRect::default()
            .source_window(3840, 2160, 1920, 1080)
            .unwrap();
        assert_eq!(
            full,
            PixelRect {
                x: 0,
                y: 0,
                w: 3840,
                h: 2160
            }
        );

        // 2x zoom on someone at the far right edge: window is half size and
        // pushed back inside instead of showing black past the edge.
        let edge = CropRect {
            cx: 0.98,
            cy: 0.5,
            zoom: 2.0,
        }
        .source_window(3840, 2160, 1920, 1080)
        .unwrap();
        assert_eq!(
            edge,
            PixelRect {
                x: 1920,
                y: 540,
                w: 1920,
                h: 1080
            }
        );

        // A 4:3 phone feeding a 16:9 program is cut to 16:9, not stretched.
        let four_three = CropRect::default()
            .source_window(1440, 1080, 1920, 1080)
            .unwrap();
        assert_eq!((four_three.w, four_three.h), (1440, 810));
    }

    #[test]
    fn camera_motion_is_the_same_at_any_detector_rate() {
        let run = |step_ms: u64| {
            let mut tracker = AutoTracker::new(TrackerConfig::default());
            tracker.set_mode(TrackingMode::SinglePerson);
            let person = [det(0.7, 0.2, 0.15, 0.5, 0.9)];
            let mut t = 0;
            while t <= 1_000 {
                tracker.update(&person, t, 1920, None);
                t += step_ms;
            }
            tracker.crop().cx
        };
        let slow = run(100); // 10 detections per second
        let fast = run(20); // 50 detections per second
        assert!((slow - fast).abs() < 0.02, "slow {slow} fast {fast}");
    }

    #[test]
    fn tick_keeps_panning_between_detections_and_respects_max_zoom() {
        let mut tracker = AutoTracker::new(TrackerConfig {
            max_zoom: 1.5,
            ..Default::default()
        });
        tracker.set_mode(TrackingMode::SinglePerson);
        tracker.set_shot_override(ShotPreset::Close);
        tracker.update(&[det(0.75, 0.2, 0.1, 0.4, 0.9)], 0, 1920, None);
        let before = tracker.crop().cx;
        let after = tracker.tick(200).cx;
        assert!(after > before);
        assert!(tracker.tick(5_000).zoom <= 1.5 + 1e-4);
        let crop = tracker.crop();
        assert!(crop.cx <= 1.0 - 0.5 / crop.zoom + 1e-4);
    }

    #[test]
    fn low_confidence_and_empty_boxes_are_ignored() {
        let mut tracker = AutoTracker::new(TrackerConfig::default());
        let snap = tracker.update(
            &[det(0.1, 0.1, 0.2, 0.4, 0.1), det(0.5, 0.5, 0.0, 0.0, 0.99)],
            0,
            1280,
            None,
        );
        assert!(snap.people.is_empty());
        assert_eq!(snap.tally, TallyStatus::Lost);
    }
}
