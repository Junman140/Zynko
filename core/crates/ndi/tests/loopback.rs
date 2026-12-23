//! Sends a picture and sound out over NDI and receives them back on the same
//! computer. Skips when no NDI runtime is installed.

use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use zynko_engine::{FrameRate, VideoFrame};
use zynko_ndi::{Finder, Ndi, Receiver, Sender, SenderOptions};

#[test]
fn video_and_sound_come_back() {
    let ndi = match Ndi::get() {
        Ok(ndi) => ndi,
        Err(e) => {
            eprintln!("skipping NDI loopback: {e}");
            return;
        }
    };
    eprintln!("{} from {}", ndi.version(), ndi.library_path().display());

    let name = format!("Zynko Loopback {}", std::process::id());
    let sender = Sender::new(
        ndi.clone(),
        &SenderOptions {
            name: name.clone(),
            clock_video: false,
            opaque: true,
        },
    )
    .expect("sender");

    let finder = Finder::new(ndi.clone(), None).expect("finder");
    let started = Instant::now();
    let full_name = loop {
        if let Some(s) = finder
            .sources(500)
            .into_iter()
            .find(|s| s.name.ends_with(&format!("({name})")))
        {
            break s.name;
        }
        assert!(
            started.elapsed() < Duration::from_secs(10),
            "source never appeared"
        );
    };
    eprintln!("found {full_name}");

    let frames: Arc<Mutex<Vec<VideoFrame>>> = Arc::default();
    let sound: Arc<Mutex<Vec<f32>>> = Arc::default();
    let receiver = Receiver::connect(
        ndi.clone(),
        &full_name,
        "Zynko Loopback Test",
        {
            let frames = frames.clone();
            move |v| frames.lock().unwrap().push(v.frame)
        },
        {
            let sound = sound.clone();
            move |a| sound.lock().unwrap().extend_from_slice(&a.channels[0])
        },
    )
    .expect("receiver");

    let picture = VideoFrame::solid(640, 360, [30, 60, 200, 255]);
    let tone: Vec<f32> = (0..1600).map(|i| (i as f32 * 0.05).sin() * 0.5).collect();
    let started = Instant::now();
    while frames.lock().unwrap().len() < 10 || sound.lock().unwrap().len() < 1600 * 5 {
        sender.send_video(&picture, FrameRate::FPS_30);
        sender.send_audio(48_000, &[&tone, &tone]);
        std::thread::sleep(Duration::from_millis(33));
        assert!(
            started.elapsed() < Duration::from_secs(15),
            "nothing came back"
        );
    }
    receiver.set_tally(true, false);
    std::thread::sleep(Duration::from_millis(300));
    let tally = sender.tally();

    let got = frames.lock().unwrap();
    let f = got.last().unwrap();
    assert_eq!((f.width, f.height), (640, 360));
    let [b, g, r, a] = f.pixel(320, 180);
    // NDI compresses, so allow a little drift.
    assert!(
        b.abs_diff(30) < 8 && g.abs_diff(60) < 8 && r.abs_diff(200) < 8,
        "{b} {g} {r}"
    );
    assert_eq!(a, 255);
    let heard = sound.lock().unwrap();
    assert!(
        heard.iter().any(|s| s.abs() > 0.3),
        "sound came back silent"
    );
    assert!(tally.on_program, "tally reached the sender");
    let stats = receiver.stats();
    eprintln!(
        "received {} video frames, {} dropped; {} connections",
        stats.video_frames,
        stats.dropped_video_frames,
        sender.connections()
    );
}
