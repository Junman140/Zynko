//! A real SRT stream from FFmpeg (standing in for the phone) arrives as
//! frames and sound. Skipped when ffmpeg is not installed.

use std::process::{Command, Stdio};
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use zynko_stream_in::{StreamConfig, StreamInput};

fn have_ffmpeg() -> bool {
    Command::new("ffmpeg")
        .arg("-version")
        .stdout(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

#[test]
fn phone_like_stream_arrives_and_reconnects() {
    if !have_ffmpeg() {
        eprintln!("ffmpeg not installed; skipping");
        return;
    }
    let port = 9790;
    let frames = Arc::new(AtomicU64::new(0));
    let loud = Arc::new(AtomicU64::new(0));
    let input = StreamInput::listen(
        StreamConfig {
            port,
            width: 640,
            height: 360,
            ..Default::default()
        },
        {
            let frames = frames.clone();
            move |f| {
                assert_eq!((f.width, f.height), (640, 360));
                frames.fetch_add(1, Ordering::Relaxed);
            }
        },
        {
            let loud = loud.clone();
            move |rate, ch| {
                assert_eq!(rate, 48_000);
                if ch[0].iter().any(|x| x.abs() > 0.05) {
                    loud.fetch_add(1, Ordering::Relaxed);
                }
            }
        },
    )
    .expect("listen");
    std::thread::sleep(Duration::from_millis(500));
    let send = |secs: u32| {
        Command::new("ffmpeg")
            .args([
                "-hide_banner",
                "-loglevel",
                "error",
                "-re",
                "-f",
                "lavfi",
                "-i",
                "testsrc2=size=1280x720:rate=30",
                "-f",
                "lavfi",
                "-i",
                "sine=frequency=1000:sample_rate=48000",
                "-t",
                &secs.to_string(),
                "-c:v",
                "libx264",
                "-preset",
                "ultrafast",
                "-tune",
                "zerolatency",
                "-g",
                "30",
                "-c:a",
                "aac",
                "-b:a",
                "128k",
                "-f",
                "mpegts",
                &format!("srt://127.0.0.1:{port}?mode=caller&latency=120000"),
            ])
            .status()
            .expect("run ffmpeg sender")
    };
    let start = Instant::now();
    assert!(send(4).success());
    std::thread::sleep(Duration::from_millis(800));
    let first = input.stats();
    // The camera comes back: the hub must take it again.
    assert!(send(3).success());
    std::thread::sleep(Duration::from_millis(800));
    let s = input.stats();
    eprintln!("{first:?} then {s:?} in {:?}", start.elapsed());
    // 4 s at 30 fps: all but the last few frames as the sender hangs up.
    assert!(first.video_frames >= 110, "first session frames: {first:?}");
    assert!(
        s.video_frames >= first.video_frames + 60,
        "second session: {s:?}"
    );
    assert_eq!(s.sessions, 2);
    assert!(s.audio_samples > 48_000 * 5, "sound: {s:?}");
    assert!(loud.load(Ordering::Relaxed) > 300, "the tone came through");
}
