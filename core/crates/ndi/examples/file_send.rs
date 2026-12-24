//! Sends a video file, looping, as an NDI source: a stand-in camera for
//! testing auto tracking and switching without a phone.
//!
//! cargo run --release -p zynko-ndi --example file_send -- <file> ["NDI name"]

use std::io::Read;
use std::process::{Command, Stdio};

use zynko_engine::{FrameRate, VideoFrame};
use zynko_ndi::{Ndi, Sender, SenderOptions};

const W: u32 = 1280;
const H: u32 = 720;

fn main() {
    let mut args = std::env::args().skip(1);
    let file = args.next().expect("video file");
    let name = args.next().unwrap_or_else(|| "Zynko Test Camera".into());
    let ndi = Ndi::get().expect("NDI runtime");
    let sender = Sender::new(
        ndi,
        &SenderOptions {
            name: name.clone(),
            clock_video: true,
            opaque: true,
        },
    )
    .expect("NDI sender");
    println!("Sending {file} as NDI \"{name}\"");
    let vf = format!(
        "fps=25,scale={W}:{H}:force_original_aspect_ratio=decrease,pad={W}:{H}:(ow-iw)/2:(oh-ih)/2,format=bgra"
    );
    let mut child = Command::new("ffmpeg")
        .args([
            "-hide_banner",
            "-loglevel",
            "error",
            "-re",
            "-stream_loop",
            "-1",
            "-i",
        ])
        .arg(&file)
        .args(["-an", "-vf", &vf, "-f", "rawvideo", "pipe:1"])
        .stdout(Stdio::piped())
        .spawn()
        .expect("ffmpeg");
    let mut out = child.stdout.take().unwrap();
    let size = (W * H * 4) as usize;
    loop {
        let mut data = vec![0u8; size];
        if out.read_exact(&mut data).is_err() {
            break;
        }
        if let Some(f) = VideoFrame::from_bgra(W, H, data) {
            sender.send_video(&f, FrameRate::FPS_25);
        }
    }
    let _ = child.wait();
}
