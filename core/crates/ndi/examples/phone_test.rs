//! Live test with a real camera: the first NDI source whose name contains
//! the filter (a phone running the Zynko camera app) becomes input 1, next
//! to three test sources. The switcher cuts between the phone and a test
//! source every few seconds and tells the phone when it is live, and
//! Program goes out over NDI as "Zynko Program" for vMix or OBS.
//!
//! The phone's sound goes through the mixer (Preaching preset) and out on
//! Program with the picture; `--record mix.wav` also records the mix.
//!
//! cargo run --release -p zynko-ndi --example phone_test -- --source V2419 --seconds 60

use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use parking_lot::Mutex;
use zynko_audio::{ChannelSettings, Preset, SoundEngine, WavSink};
use zynko_engine::compositor::CpuCompositorConfig;
use zynko_engine::{
    Command, CpuCompositor, Engine, EngineConfig, FrameRate, InputId, Tally, testsrc,
};
use zynko_ndi::{Finder, Ndi, ProgramSink, Receiver, audio_into};

fn arg(name: &str) -> Option<String> {
    let args: Vec<String> = std::env::args().collect();
    args.iter()
        .position(|a| a == name)
        .and_then(|i| args.get(i + 1).cloned())
}

fn main() {
    let filter = arg("--source").unwrap_or_default().to_lowercase();
    let seconds: u64 = arg("--seconds").and_then(|s| s.parse().ok()).unwrap_or(60);
    let rate = FrameRate::FPS_30;
    let ndi = Ndi::get().expect("NDI runtime");

    // Find the phone.
    let finder = Finder::new(ndi.clone(), None).expect("finder");
    let started = Instant::now();
    let phone = loop {
        let sources = finder.sources(1000);
        if let Some(s) = sources.iter().find(|s| {
            s.name.to_lowercase().contains(&filter) && !s.name.contains("(Zynko Program)")
        }) {
            break s.name.clone();
        }
        if started.elapsed() > Duration::from_secs(20) {
            println!("No NDI source matching {filter:?}. Seen:");
            for s in sources {
                println!("  {}", s.name);
            }
            std::process::exit(2);
        }
    };
    println!("camera 1 is {phone}");

    let engine = Arc::new(Engine::start(
        EngineConfig {
            rate,
            ..Default::default()
        },
        Box::new(CpuCompositor::new(CpuCompositorConfig {
            program: (1920, 1080),
            preview: (960, 540),
            multiview: Some((1280, 720)),
        })),
    ));
    let program = ProgramSink::new(ndi.clone(), "Zynko Program", rate).expect("NDI sender");
    let sound = SoundEngine::start(Preset::Preaching);
    sound.add_sink(Box::new(program.audio()));
    if let Some(path) = arg("--record") {
        sound.add_sink(Box::new(
            WavSink::create(path.as_ref()).expect("recording file"),
        ));
        println!("recording the mix to {path}");
    }
    engine.add_sink(Box::new(program));
    let phone_sound = sound.add_input(ChannelSettings::microphone("Phone 1"), 2, 48_000);

    let cam = InputId(1);
    engine.add_input(cam);
    let received = Arc::new(AtomicU64::new(0));
    let size = Arc::new(Mutex::new((0u32, 0u32, (0u32, 1u32))));
    let receiver = Arc::new(
        Receiver::connect(
            ndi.clone(),
            &phone,
            "Zynko Hub (test)",
            {
                let (engine, received, size) = (engine.clone(), received.clone(), size.clone());
                move |v| {
                    *size.lock() = (v.frame.width, v.frame.height, v.rate);
                    received.fetch_add(1, Ordering::Relaxed);
                    engine.push_frame(cam, v.frame);
                }
            },
            audio_into(phone_sound.clone()),
        )
        .expect("receiver"),
    );

    // The phone's tally follows the switcher: red when live, green when next.
    engine.on_tally({
        let receiver = receiver.clone();
        move |t: &Tally| receiver.set_tally(t.live.contains(&cam), t.next.contains(&cam))
    });

    // Three test sources beside the phone.
    let others: Vec<InputId> = (2..=4).map(InputId).collect();
    for (n, &id) in others.iter().enumerate() {
        engine.add_input(id);
        let engine = engine.clone();
        let frames: Vec<_> = (0..8u64)
            .map(|i| testsrc::pattern(1280, 720, i * 4, n as u32 + 1))
            .collect();
        std::thread::spawn(move || {
            let mut i = 0usize;
            loop {
                engine.push_frame(id, frames[i % frames.len()].clone());
                i += 1;
                std::thread::sleep(Duration::from_millis(33));
            }
        });
    }

    engine.command(Command::SetPreview(cam));
    engine.command(Command::Cut); // phone live first
    engine.command(Command::SetPreview(others[0]));

    let start = Instant::now();
    let mut next_switch = start + Duration::from_secs(5);
    let mut next_report = start + Duration::from_secs(5);
    let mut phone_live = true;
    let mut last_received = 0;
    while start.elapsed() < Duration::from_secs(seconds) {
        if Instant::now() >= next_switch {
            // Alternate a cut and a half-second mix.
            if phone_live {
                engine.command(Command::Cut);
            } else {
                engine.command(Command::Auto { frames: 15 });
            }
            phone_live = !phone_live;
            next_switch += Duration::from_secs(5);
        }
        if Instant::now() >= next_report {
            let s = engine.stats();
            let rx = receiver.stats();
            let now = received.load(Ordering::Relaxed);
            let (w, h, (n, d)) = *size.lock();
            println!(
                "{:>3.0} s: phone {}x{} at {:.2} fps, {} frames in the last 5 s ({} dropped by NDI); phone is {}; Program rendered {}, clock skipped {}, output skipped {}",
                start.elapsed().as_secs_f32(),
                w,
                h,
                n as f32 / d.max(1) as f32,
                now - last_received,
                rx.dropped_video_frames,
                if engine.tally().live.contains(&cam) {
                    "LIVE"
                } else {
                    "next"
                },
                s.frames,
                s.skipped,
                s.output_dropped
            );
            let m = sound.reading();
            let ch = m.channels.first().copied().unwrap_or_default();
            println!(
                "       sound: phone peak {:.0} dB, mix peak {:.0} dB / loudness {:.0} dB, compressing {:.1} dB, buffer {:.0} ms, gaps {}",
                ch.peak_db,
                m.master.peak_db,
                m.master.rms_db,
                m.compression_db,
                phone_sound.fill_ms(),
                phone_sound.underruns()
            );
            last_received = now;
            next_report += Duration::from_secs(5);
        }
        std::thread::sleep(Duration::from_millis(20));
    }
    let s = engine.stats();
    let rx = receiver.stats();
    println!();
    println!(
        "Phone: {} frames received, {} dropped by NDI. Program: {} frames, {} skipped by the clock, {} skipped by the NDI output.",
        received.load(Ordering::Relaxed),
        rx.dropped_video_frames,
        s.frames,
        s.skipped,
        s.output_dropped
    );
    let st = sound.stats();
    println!(
        "Sound: {} blocks mixed, {} started late, phone sound gaps {}, phone audio frames {} ({} dropped by NDI).",
        st.blocks,
        st.late_blocks,
        phone_sound.underruns(),
        rx.audio_frames,
        rx.dropped_audio_frames
    );
}
