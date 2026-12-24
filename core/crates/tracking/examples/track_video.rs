//! Runs person detection and auto tracking over a video file and prints, a
//! few times a second of video, who was found and where the virtual camera
//! points. For checking that tracking follows real, moving people.
//!
//! cargo run --release -p zynko-tracking --features onnx --example track_video -- \
//!     yolox_nano.onnx walkers.avi group|speaker [seconds]

use std::io::Read;
use std::process::{Command, Stdio};

use zynko_tracking::detect::PersonDetector;
use zynko_tracking::yolox::YoloxDetector;
use zynko_tracking::{AutoTracker, TrackerConfig, TrackingMode};

const W: u32 = 1280;
const H: u32 = 720;
const FPS: u64 = 10;

fn main() -> Result<(), String> {
    let a: Vec<String> = std::env::args().collect();
    if a.len() < 4 {
        return Err("usage: track_video <model.onnx> <video> group|speaker [seconds]".into());
    }
    let seconds: u64 = a.get(4).and_then(|s| s.parse().ok()).unwrap_or(20);
    let mut detector = YoloxDetector::load(std::path::Path::new(&a[1]), 416)?;
    let mut tracker = AutoTracker::new(TrackerConfig::default());
    tracker.set_mode(if a[3] == "speaker" {
        TrackingMode::AutoSpeaker
    } else {
        TrackingMode::GroupFrame
    });
    let vf = format!(
        "fps={FPS},scale={W}:{H}:force_original_aspect_ratio=decrease,pad={W}:{H}:(ow-iw)/2:(oh-ih)/2,format=bgra"
    );
    let mut child = Command::new("ffmpeg")
        .args([
            "-v",
            "error",
            "-i",
            &a[2],
            "-t",
            &seconds.to_string(),
            "-an",
            "-vf",
            &vf,
        ])
        .args(["-f", "rawvideo", "pipe:1"])
        .stdout(Stdio::piped())
        .spawn()
        .map_err(|e| e.to_string())?;
    let mut out = child.stdout.take().unwrap();
    let mut frame = vec![0u8; (W * H * 4) as usize];
    let (mut n, mut total_ms) = (0u64, 0f64);
    while out.read_exact(&mut frame).is_ok() {
        let now = n * 1000 / FPS;
        let t = std::time::Instant::now();
        let found = detector.detect(&frame, W, H)?;
        let ms = t.elapsed().as_secs_f64() * 1000.0;
        total_ms += ms;
        let snap = tracker.update(&found, now, W, Some(ms as f32));
        // The virtual camera moves smoothly between detections.
        let mut crop = tracker.tick(now);
        for k in 1..3 {
            crop = tracker.tick(now + k * 33);
        }
        if n % 5 == 0 {
            println!(
                "{:>5.1}s  found {:>2}  tracked {:>2}  focus {:?}  camera centre ({:.2}, {:.2}) zoom {:.2}  detect {:.0} ms",
                now as f64 / 1000.0,
                found.len(),
                snap.people.len(),
                snap.focused_id,
                crop.cx,
                crop.cy,
                crop.zoom,
                ms
            );
        }
        n += 1;
    }
    let _ = child.wait();
    println!(
        "{n} frames, average detection {:.0} ms",
        total_ms / n.max(1) as f64
    );
    Ok(())
}
