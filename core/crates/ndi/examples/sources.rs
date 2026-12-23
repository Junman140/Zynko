//! Lists the NDI sources this computer can see.
//!
//! cargo run --release -p zynko-ndi --example sources -- [seconds]

use zynko_ndi::{Finder, Ndi};

fn main() {
    let seconds: u32 = std::env::args()
        .nth(1)
        .and_then(|s| s.parse().ok())
        .unwrap_or(5);
    let ndi = Ndi::get().expect("NDI runtime");
    let finder = Finder::new(ndi, None).expect("finder");
    let mut seen = Vec::new();
    for _ in 0..seconds {
        for s in finder.sources(1000) {
            if !seen.contains(&s) {
                println!("{}  {}", s.name, s.url.as_deref().unwrap_or(""));
                seen.push(s);
            }
        }
    }
    if seen.is_empty() {
        println!("No NDI sources found.");
    }
}
