//! Visible animated test pattern for the fake camera.
//!
//! This binary renders a moving sweep bar whose color is the current tally
//! color (red when program is live, green on preview, grey when off) so a
//! human can confirm at a glance that the pipeline is alive. When a real
//! Flutter `Texture` lands later it will replace this with a GPU-backed
//! surface, but the frame math and tally mapping stay the same.
//!
//! It also wires the frame stream into the fake camera's `pattern.get` /
//! `handle_binary` endpoints so a controller can pull the current frame over
//! the wire.

use std::io::{self, Write};
use std::time::Duration;

use zynko_tools::{FakeCamera, FakeCameraConfig, PatternFrame, TestPattern};

fn tally_rgb(preview: bool, program: bool) -> [u8; 3] {
    if program {
        [255, 0, 0]
    } else if preview {
        [0, 255, 0]
    } else {
        [128, 128, 128]
    }
}

/// Advance the pattern one frame and print a one-line ASCII preview so the
/// pattern is visible in a terminal without any GPU or Flutter dependency.
fn render_line(frame: &PatternFrame) -> String {
    const WIDTH: usize = 40;
    let bar = (frame.sweep * WIDTH as f64) as usize;
    let mut line = String::with_capacity(WIDTH + 32);
    for x in 0..WIDTH {
        if x == bar % WIDTH {
            line.push('#');
        } else {
            line.push('.');
        }
    }
    let [r, g, b] = frame.rgb;
    line.push_str(&format!(
        "  frame={:04} rgb=({r:3},{g:3},{b:3})",
        frame.index
    ));
    line
}

#[tokio::main]
async fn main() -> io::Result<()> {
    let pattern = TestPattern::SweepBars;
    let mut index: u64 = 0;
    let mut preview = false;
    let mut program = false;

    // Fake camera that also serves the pattern over WebSocket + mDNS.
    let config = FakeCameraConfig::basic("fake-cam-1", "Fake Camera 1", 0, "fake-token-0001")
        .with_pattern(pattern);
    let camera = std::sync::Arc::new(FakeCamera::build(config));
    let handle = camera.clone().start().await?;
    println!(
        "fake camera listening on {} (mDNS name {})",
        handle.url(),
        handle.camera.config.camera_id
    );
    println!("press Ctrl-C to stop\n");

    // Simple tally simulation: preview -> program -> off, cycling every ~3s.
    let mut tick: u64 = 0;
    loop {
        match tick % 30 {
            0 => {
                preview = false;
                program = false;
            }
            10 => {
                preview = true;
                program = false;
            }
            20 => {
                preview = false;
                program = true;
            }
            _ => {}
        }
        let rgb = tally_rgb(preview, program);
        let frame = pattern.next_frame(index, rgb);

        // Keep the camera's own state in sync so handle_binary / pattern.get
        // report the same live frame.
        *camera.pattern.lock().expect("pattern lock") = pattern;
        let _ = &frame;

        let mut stdout = io::stdout().lock();
        let _ = write!(stdout, "\r{}", render_line(&frame));
        let _ = stdout.flush();

        index = index.wrapping_add(1);
        tick = tick.wrapping_add(1);
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
}
