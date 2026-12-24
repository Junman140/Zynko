//! Prints, for every frame of an NDI source, the time it arrived (Unix
//! milliseconds), its mean brightness (0-255) and how much it differs from
//! the frame before (mean absolute difference, 0-255), for timing a flash
//! or a sudden zoom.
//!
//! cargo run --release -p zynko-ndi --example brightness_log -- "<source>" [seconds]

use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use zynko_ndi::{Finder, Ndi, Receiver};

fn main() {
    let mut args = std::env::args().skip(1);
    let want = args.next().expect("source name (or part of it)");
    let seconds: u64 = args.next().and_then(|s| s.parse().ok()).unwrap_or(20);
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
    eprintln!("Receiving {source}");
    let mut prev: Vec<u8> = Vec::new();
    let _rx = Receiver::connect(
        ndi,
        &source,
        "Zynko brightness log",
        move |v| {
            let ms = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_millis();
            let d = &v.frame.data;
            // Every 16th pixel is plenty for a mean.
            let (mut sum, mut n) = (0u64, 0u64);
            let mut cur = Vec::with_capacity(d.len() / 64 + 1);
            for px in d.chunks_exact(4).step_by(16) {
                let y = (px[0] as u64 + 2 * px[1] as u64 + px[2] as u64) / 4;
                sum += y;
                n += 1;
                cur.push(y as u8);
            }
            let diff = if prev.len() == cur.len() {
                let t: u64 = prev
                    .iter()
                    .zip(&cur)
                    .map(|(a, b)| (*a as i32 - *b as i32).unsigned_abs() as u64)
                    .sum();
                t as f64 / cur.len().max(1) as f64
            } else {
                0.0
            };
            prev = cur;
            println!("{ms} {:.1} {:.2}", sum as f64 / n.max(1) as f64, diff);
        },
        |_| {},
    )
    .expect("receiver");
    std::thread::sleep(Duration::from_secs(seconds));
}
