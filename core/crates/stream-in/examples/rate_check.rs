//! Measures how much picture and sound a stream input delivers, against
//! real time, using FFmpeg as a stand-in phone (test pattern and a tone,
//! H.264 + AAC over SRT, sent in real time).
//!
//! cargo run --release -p zynko-stream-in --example rate_check -- 960x540 20

use std::process::{Command, Stdio};
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use zynko_stream_in::{StreamConfig, StreamInput};

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let size = args.get(1).cloned().unwrap_or_else(|| "960x540".into());
    let secs: u64 = args.get(2).and_then(|s| s.parse().ok()).unwrap_or(20);
    let (w, h) = size.split_once('x').unwrap();
    let (w, h): (u32, u32) = (w.parse().unwrap(), h.parse().unwrap());
    let port = 9798;
    let frames = Arc::new(AtomicU64::new(0));
    let samples = Arc::new(AtomicU64::new(0));
    let _input = StreamInput::listen(
        StreamConfig {
            port,
            width: w,
            height: h,
            ..Default::default()
        },
        {
            let frames = frames.clone();
            move |_| {
                frames.fetch_add(1, Ordering::Relaxed);
            }
        },
        {
            let samples = samples.clone();
            move |_, ch| {
                samples.fetch_add(ch[0].len() as u64, Ordering::Relaxed);
            }
        },
    )
    .expect("listen");
    std::thread::sleep(Duration::from_millis(500));
    let mut sender = Command::new("ffmpeg")
        .args(["-hide_banner", "-loglevel", "error", "-re"])
        .args([
            "-f",
            "lavfi",
            "-i",
            &format!("testsrc2=size={size}:rate=30"),
        ])
        .args(["-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000"])
        .args(["-t", &secs.to_string()])
        .args([
            "-c:v",
            "libx264",
            "-preset",
            "ultrafast",
            "-tune",
            "zerolatency",
            "-g",
            "30",
            "-b:v",
            "4M",
        ])
        .args(["-c:a", "aac", "-b:a", "128k", "-ac", "2"])
        .args([
            "-f",
            "mpegts",
            &format!("srt://127.0.0.1:{port}?mode=caller&latency=120000"),
        ])
        .stdin(Stdio::null())
        .spawn()
        .expect("ffmpeg sender");
    let start = Instant::now();
    let mut last = (0u64, 0u64, Instant::now());
    while start.elapsed() < Duration::from_secs(secs + 2) {
        std::thread::sleep(Duration::from_secs(5));
        let (f, s) = (
            frames.load(Ordering::Relaxed),
            samples.load(Ordering::Relaxed),
        );
        let dt = last.2.elapsed().as_secs_f64();
        println!(
            "{:>4.0} s: {:.1} fps, sound {:.0}% of real time",
            start.elapsed().as_secs_f32(),
            (f - last.0) as f64 / dt,
            (s - last.1) as f64 / dt / 48_000.0 * 100.0
        );
        last = (f, s, Instant::now());
    }
    let _ = sender.wait();
    println!(
        "Total: {} frames ({:.1} fps), sound {:.0}% of real time",
        frames.load(Ordering::Relaxed),
        frames.load(Ordering::Relaxed) as f64 / secs as f64,
        samples.load(Ordering::Relaxed) as f64 / (secs as f64 * 48_000.0) * 100.0
    );
}
