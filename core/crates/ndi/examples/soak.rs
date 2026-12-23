//! The phase 1 test: four 1080p sources through the engine, Program sent out
//! over NDI as "Zynko Program", and a receiver on the same computer counting
//! every frame that comes back. The switcher mixes between the sources every
//! few seconds and one source is framed by a moving crop, as auto tracking
//! would do. Open it in vMix, OBS or NDI Studio Monitor while it runs.
//!
//! cargo run --release -p zynko-ndi --example soak -- --seconds 60 [--rate 25|30|50|60] [--gpu]

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use zynko_audio::{ChannelSettings, Preset, SoundEngine};
use zynko_engine::compositor::CpuCompositorConfig;
use zynko_engine::{
    Command, Compositor, CpuCompositor, Crop, Engine, EngineConfig, FrameRate, InputId, testsrc,
};
use zynko_ndi::{Finder, Ndi, NdiOutput, ProgramSink, Receiver};

fn arg(name: &str) -> Option<String> {
    let args: Vec<String> = std::env::args().collect();
    args.iter()
        .position(|a| a == name)
        .and_then(|i| args.get(i + 1).cloned())
}

fn main() {
    let seconds: u64 = arg("--seconds").and_then(|s| s.parse().ok()).unwrap_or(60);
    let rate = match arg("--rate").as_deref() {
        Some("25") => FrameRate::FPS_25,
        Some("50") => FrameRate::FPS_50,
        Some("60") => FrameRate::FPS_60,
        _ => FrameRate::FPS_30,
    };
    let fps = rate.num as f64 / rate.den as f64;
    start_ref();
    let ndi = Ndi::get().expect("NDI runtime");
    println!("{}; {seconds} s at {fps:.2} fps", ndi.version());

    let config = CpuCompositorConfig {
        program: (1920, 1080),
        preview: (960, 540),
        multiview: Some((1280, 720)),
    };
    let compositor: Box<dyn Compositor> = if std::env::args().any(|a| a == "--gpu") {
        gpu(config)
    } else {
        Box::new(CpuCompositor::new(config))
    };
    let engine = Arc::new(Engine::start(
        EngineConfig {
            rate,
            ..Default::default()
        },
        compositor,
    ));
    let program = ProgramSink::new(ndi.clone(), "Zynko Program", rate).expect("NDI sender");
    // Sound: a 1 kHz tone from a "soundcard" whose clock runs 200 ppm
    // fast and delivers 256 samples at a time, mixed and sent on Program.
    let sound = SoundEngine::start(Preset::Flat);
    sound.add_sink(Box::new(program.audio()));
    engine.add_sink(Box::new(program));
    let tone_in = sound.add_input(ChannelSettings::line("Soundcard"), 1, 48_000);
    let tone_watch = tone_in.clone();

    // Four cameras, each sending at the output rate from its own thread.
    let inputs: Vec<InputId> = (1..=4).map(InputId).collect();
    let running = Arc::new(AtomicBool::new(true));
    let mut feeders = Vec::new();
    for (n, &id) in inputs.iter().enumerate() {
        engine.add_input(id);
        let (engine, running) = (engine.clone(), running.clone());
        let frames: Vec<_> = (0..16u64)
            .map(|i| testsrc::pattern(1920, 1080, i * 3, n as u32))
            .collect();
        feeders.push(std::thread::spawn(move || {
            let period = Duration::from_secs_f64(1.0 / fps);
            let start = Instant::now();
            let mut i = 0u64;
            while running.load(Ordering::Relaxed) {
                engine.push_frame(id, frames[i as usize % frames.len()].clone());
                i += 1;
                let next = start + period.mul_f64(i as f64);
                std::thread::sleep(next.saturating_duration_since(Instant::now()));
            }
        }));
    }
    feeders.push(std::thread::spawn({
        let running = running.clone();
        move || {
            let src_rate = 48_000.0 * (1.0 + 200e-6);
            let chunk = 256usize;
            let start = Instant::now();
            let (mut phase, mut sent) = (0.0f64, 0u64);
            while running.load(Ordering::Relaxed) {
                let block: Vec<f32> = (0..chunk)
                    .map(|_| {
                        phase += 1000.0 / src_rate;
                        (0.25 * (phase * std::f64::consts::TAU).sin()) as f32
                    })
                    .collect();
                tone_in.push(&[&block]);
                sent += chunk as u64;
                let next = start + Duration::from_secs_f64(sent as f64 / src_rate);
                std::thread::sleep(next.saturating_duration_since(Instant::now()));
            }
        }
    }));
    // --feeds: every camera also goes out as its own NDI source.
    let feeds = std::env::args().any(|a| a == "--feeds");
    if feeds {
        for (n, &id) in inputs.iter().enumerate() {
            let out = NdiOutput::new(ndi.clone(), &format!("Zynko CAM {}", n + 1), rate)
                .expect("camera NDI sender");
            engine.add_input_sink(id, Box::new(out));
        }
    }
    engine.command(Command::SetPreview(inputs[0]));
    engine.command(Command::Cut);
    engine.command(Command::SetPreview(inputs[1]));

    // Receive Program back, as vMix or OBS would.
    let finder = Finder::new(ndi.clone(), None).expect("finder");
    let found = Instant::now();
    let source = loop {
        if let Some(s) = finder
            .sources(500)
            .into_iter()
            .find(|s| s.name.ends_with("(Zynko Program)"))
        {
            break s.name;
        }
        assert!(
            found.elapsed() < Duration::from_secs(10),
            "Program never appeared on the network"
        );
    };
    println!("receiving {source}");
    let arrivals: Arc<Mutex<Vec<Instant>>> = Arc::default();
    // (samples received, biggest step between neighbouring samples after 2 s)
    let heard: Arc<Mutex<(u64, f32, Option<f32>)>> = Arc::new(Mutex::new((0, 0.0, None)));
    let receiver = Receiver::connect(
        ndi.clone(),
        &source,
        "Zynko Soak Test",
        {
            let arrivals = arrivals.clone();
            move |v| {
                assert_eq!((v.frame.width, v.frame.height), (1920, 1080));
                arrivals.lock().unwrap().push(Instant::now());
            }
        },
        {
            let heard = heard.clone();
            move |a| {
                let mut h = heard.lock().unwrap();
                if a.sample_rate != 48_000 || a.channels.len() != 2 {
                    h.1 = f32::INFINITY;
                    return;
                }
                let settled = start_ref().elapsed() > Duration::from_secs(2);
                for &x in &a.channels[0] {
                    if let Some(prev) = h.2
                        && settled
                    {
                        h.1 = h.1.max((x - prev).abs());
                    }
                    h.2 = Some(x);
                }
                h.0 += a.channels[0].len() as u64;
            }
        },
    )
    .expect("receiver");

    let cam2_frames = Arc::new(std::sync::atomic::AtomicU64::new(0));
    let _cam2 = if feeds {
        let found = Instant::now();
        let name = loop {
            if let Some(s) = finder
                .sources(500)
                .into_iter()
                .find(|s| s.name.ends_with("(Zynko CAM 2)"))
            {
                break s.name;
            }
            assert!(
                found.elapsed() < Duration::from_secs(10),
                "CAM 2 never appeared on the network"
            );
        };
        println!("receiving {name}");
        let count = cam2_frames.clone();
        Some(
            Receiver::connect(
                ndi.clone(),
                &name,
                "Zynko Soak Test CAM 2",
                move |v| {
                    assert_eq!((v.frame.width, v.frame.height), (1920, 1080));
                    count.fetch_add(1, Ordering::Relaxed);
                },
                |_| {},
            )
            .expect("CAM 2 receiver"),
        )
    } else {
        None
    };

    // Mix every 4 s; move the crop on input 2 every frame.
    let start = Instant::now();
    let mut next_mix = start + Duration::from_secs(4);
    let mut next_report = start + Duration::from_secs(10);
    while start.elapsed() < Duration::from_secs(seconds) {
        let t = start.elapsed().as_secs_f32();
        engine.set_crop(
            inputs[1],
            Crop {
                x: 0.25 + 0.2 * (t * 0.5).sin(),
                y: 0.2,
                w: 0.5,
                h: 0.5,
            },
        );
        if Instant::now() >= next_mix {
            engine.command(Command::Auto {
                frames: (fps * 0.5) as u32,
            });
            next_mix += Duration::from_secs(4);
        }
        if Instant::now() >= next_report {
            let s = engine.stats();
            println!(
                "{:>4.0} s: rendered {}, clock skipped {}, output skipped {}, render avg {:.1} ms max {:.1} ms, received {}",
                start.elapsed().as_secs_f32(),
                s.frames,
                s.skipped,
                s.output_dropped,
                s.avg_render_ms,
                s.max_render_ms,
                arrivals.lock().unwrap().len()
            );
            next_report += Duration::from_secs(10);
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    // Read the sound gaps before the test sources stop (stopping them is a gap).
    let sound_gaps = tone_watch.underruns();
    running.store(false, Ordering::Relaxed);
    for f in feeders {
        f.join().unwrap();
    }
    std::thread::sleep(Duration::from_millis(500));

    let stats = engine.stats();
    let rx = receiver.stats();
    let times = arrivals.lock().unwrap().clone();
    // Skip the first second while the receiver connects.
    let settled: Vec<_> = times
        .iter()
        .filter(|t| t.duration_since(start) > Duration::from_secs(1))
        .collect();
    let period = 1000.0 / fps;
    let mut late = 0;
    let mut worst = 0.0f64;
    for pair in settled.windows(2) {
        let gap = pair[1].duration_since(*pair[0]).as_secs_f64() * 1000.0;
        worst = worst.max(gap);
        if gap > period * 1.9 {
            late += 1;
        }
    }
    let span = settled
        .last()
        .zip(settled.first())
        .map(|(l, f)| l.duration_since(**f).as_secs_f64())
        .unwrap_or(0.0);
    let expected = (span * fps).round() as i64 + 1;
    println!();
    println!(
        "Engine: {} frames rendered, {} skipped by the clock, {} skipped by the NDI output, render avg {:.1} ms, max {:.1} ms",
        stats.frames, stats.skipped, stats.output_dropped, stats.avg_render_ms, stats.max_render_ms
    );
    println!(
        "NDI receiver: {} frames, {} dropped by NDI",
        rx.video_frames, rx.dropped_video_frames
    );
    println!(
        "Arrivals after the first second: {} of about {expected} expected; {late} gaps longer than two frames; longest gap {worst:.1} ms (one frame is {period:.1} ms)",
        settled.len()
    );
    let (samples, worst_step, _) = *heard.lock().unwrap();
    let snd = sound.stats();
    let heard_secs = samples as f64 / 48_000.0;
    let run_secs = start.elapsed().as_secs_f64();
    println!(
        "Sound: {} blocks mixed, {} late; soundcard gaps {}; {heard_secs:.1} s of sound received in {run_secs:.1} s ({} dropped by NDI); biggest jump between samples {worst_step:.3} (a clean 1 kHz tone at this level is about 0.03)",
        snd.blocks, snd.late_blocks, sound_gaps, rx.dropped_audio_frames
    );
    let cam2 = cam2_frames.load(Ordering::Relaxed);
    let feeds_ok = if feeds {
        let expected_cam = (run_secs - 2.0) * fps;
        println!(
            "Camera 2's own NDI feed: {cam2} frames received (about {expected_cam:.0} or more expected)"
        );
        cam2 as f64 >= expected_cam
    } else {
        true
    };
    let sound_ok = snd.late_blocks == 0
        && sound_gaps == 0
        && rx.dropped_audio_frames == 0
        && worst_step < 0.06
        && (run_secs - heard_secs) < 3.0;
    let ok = stats.skipped == 0
        && stats.output_dropped == 0
        && rx.dropped_video_frames == 0
        && late == 0
        && sound_ok
        && feeds_ok;
    println!(
        "{}",
        if ok {
            "PASS: no dropped frames, sound continuous"
        } else {
            "FAIL: frames or sound were dropped"
        }
    );
    if !ok {
        std::process::exit(1);
    }
}

fn start_ref() -> &'static Instant {
    static START: std::sync::OnceLock<Instant> = std::sync::OnceLock::new();
    START.get_or_init(Instant::now)
}

#[cfg(feature = "gpu")]
fn gpu(config: CpuCompositorConfig) -> Box<dyn Compositor> {
    Box::new(zynko_engine::GpuCompositor::new(config).expect("a GPU adapter"))
}

#[cfg(not(feature = "gpu"))]
fn gpu(_: CpuCompositorConfig) -> Box<dyn Compositor> {
    panic!("build with --features gpu to use the GPU compositor");
}
