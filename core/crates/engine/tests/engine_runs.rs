//! The engine runs on its own clock with live sources and finishes a mix.

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use zynko_engine::compositor::CpuCompositorConfig;
use zynko_engine::{
    Command, CpuCompositor, Engine, EngineConfig, FrameRate, InputId, Tally, Tick, VideoFrame,
    VideoSink, testsrc,
};

struct Counter(Arc<AtomicU64>);

impl VideoSink for Counter {
    fn send(&mut self, program: &VideoFrame, _tick: &Tick) {
        assert_eq!((program.width, program.height), (320, 180));
        self.0.fetch_add(1, Ordering::Relaxed);
    }
}

#[test]
fn renders_on_time_and_finishes_a_mix() {
    let engine = Arc::new(Engine::start(
        EngineConfig {
            rate: FrameRate::FPS_30,
            ..Default::default()
        },
        Box::new(CpuCompositor::new(CpuCompositorConfig {
            program: (320, 180),
            preview: (160, 90),
            multiview: Some((320, 180)),
        })),
    ));
    let sent = Arc::new(AtomicU64::new(0));
    engine.add_sink(Box::new(Counter(sent.clone())));
    let tallies: Arc<Mutex<Vec<Tally>>> = Arc::default();
    engine.on_tally({
        let tallies = tallies.clone();
        move |t| tallies.lock().unwrap().push(t.clone())
    });

    let (a, b) = (InputId(1), InputId(2));
    for id in [a, b] {
        engine.add_input(id);
    }
    let feeders: Vec<_> = [a, b]
        .into_iter()
        .enumerate()
        .map(|(n, id)| {
            let engine = engine.clone();
            std::thread::spawn(move || {
                for i in 0..60u64 {
                    engine.push_frame(id, testsrc::pattern(320, 180, i, n as u32));
                    std::thread::sleep(Duration::from_millis(33));
                }
            })
        })
        .collect();

    engine.command(Command::SetPreview(a));
    engine.command(Command::Cut);
    engine.command(Command::SetPreview(b));
    std::thread::sleep(Duration::from_millis(300));
    engine.command(Command::Auto { frames: 15 }); // half a second
    std::thread::sleep(Duration::from_millis(900));

    let tally = engine.tally();
    assert_eq!(tally.live, vec![b], "mix finished on B");
    assert_eq!(tally.next, vec![a]);
    assert!(
        tallies.lock().unwrap().iter().any(|t| t.live == vec![a, b]),
        "both live during the mix"
    );

    for f in feeders {
        f.join().unwrap();
    }
    let stats = engine.stats();
    let frames = sent.load(Ordering::Relaxed);
    assert!(frames >= 50, "rendered {frames} frames in about 2 s");
    assert_eq!(stats.frames, frames);
    let views = engine.latest_views().expect("views published");
    assert!(views.multiview.is_some());
}

struct Recorder(Arc<Mutex<Vec<(u32, u32, u8)>>>);

impl VideoSink for Recorder {
    fn send(&mut self, frame: &VideoFrame, _tick: &Tick) {
        // Record the size and the first pixel's blue byte.
        self.0
            .lock()
            .unwrap()
            .push((frame.width, frame.height, frame.data[0]));
    }
}

#[test]
fn each_input_has_its_own_steady_output() {
    let engine = Arc::new(Engine::start(
        EngineConfig {
            rate: FrameRate::FPS_30,
            ..Default::default()
        },
        Box::new(CpuCompositor::new(CpuCompositorConfig {
            program: (320, 180),
            preview: (160, 90),
            multiview: None,
        })),
    ));
    let cam = InputId(7);
    engine.add_input(cam);
    let got: Arc<Mutex<Vec<(u32, u32, u8)>>> = Arc::default();
    engine.add_input_sink(cam, Box::new(Recorder(got.clone())));
    // The camera sends 640x360 at 10 fps for 1 s, then stops.
    for _ in 0..10 {
        engine.push_frame(cam, VideoFrame::solid(640, 360, [200, 0, 0, 255]));
        std::thread::sleep(Duration::from_millis(100));
    }
    std::thread::sleep(Duration::from_millis(2500));
    let frames = got.lock().unwrap().clone();
    drop(engine);
    // Sent on every hub frame (about 30 a second for 3.5 s), not at the
    // camera's 10 fps.
    assert!(frames.len() > 90, "{} frames", frames.len());
    let cam_frames = frames.iter().filter(|f| f.0 == 640 && f.2 == 200).count();
    assert!(
        cam_frames > 25,
        "camera picture kept on every tick: {cam_frames}"
    );
    // Once the input is lost it carries black, not nothing.
    let last = frames.last().unwrap();
    assert_eq!(last.2, 0, "black after the camera is lost");
}
