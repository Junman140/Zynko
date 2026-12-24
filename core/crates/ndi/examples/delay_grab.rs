//! Saves a frame from an NDI source every half second, named by the time it
//! arrived (Unix milliseconds), for measuring camera delay against a clock
//! that the camera is filming.
//!
//! cargo run --release -p zynko-ndi --example delay_grab -- "<source>" <dir> [seconds]

use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use zynko_ndi::{Finder, Ndi, Receiver};

fn main() {
    let mut args = std::env::args().skip(1);
    let want = args.next().expect("source name (or part of it)");
    let dir = args.next().unwrap_or_else(|| "/tmp/zdelay".into());
    let seconds: u64 = args.next().and_then(|s| s.parse().ok()).unwrap_or(30);
    std::fs::create_dir_all(&dir).expect("output folder");
    let ndi = Ndi::get().expect("NDI runtime");
    let finder = Finder::new(ndi.clone(), None).expect("finder");
    let start = Instant::now();
    let source = loop {
        if let Some(s) = finder
            .sources(1000)
            .into_iter()
            .find(|s| s.name.contains(&want))
        {
            break s.name;
        }
        if start.elapsed() > Duration::from_secs(15) {
            eprintln!("No NDI source matching {want:?}");
            std::process::exit(1);
        }
    };
    println!("Receiving {source}");
    let last: Arc<Mutex<Option<(u128, zynko_engine::VideoFrame)>>> = Arc::default();
    let rx = Receiver::connect(
        ndi,
        &source,
        "Zynko delay check",
        {
            let last = last.clone();
            move |v| {
                let ms = SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .unwrap()
                    .as_millis();
                *last.lock().unwrap() = Some((ms, v.frame));
            }
        },
        |_| {},
    )
    .expect("receiver");
    let end = Instant::now() + Duration::from_secs(seconds);
    let mut saved = 0;
    while Instant::now() < end {
        std::thread::sleep(Duration::from_millis(500));
        if let Some((ms, f)) = last.lock().unwrap().take() {
            let mut ppm = format!("P6\n{} {}\n255\n", f.width, f.height).into_bytes();
            for px in f.data.chunks_exact(4) {
                ppm.extend_from_slice(&[px[2], px[1], px[0]]);
            }
            std::fs::write(format!("{dir}/{ms}.ppm"), ppm).expect("write frame");
            saved += 1;
        }
    }
    let st = rx.stats();
    println!(
        "Saved {saved} frames; received {} video frames",
        st.video_frames
    );
}
