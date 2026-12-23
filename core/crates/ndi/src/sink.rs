//! Program as an NDI source, paced by the hub's frame clock.

use std::sync::Arc;

use zynko_engine::{FrameRate, Tick, VideoFrame, VideoSink};

use crate::{Ndi, NdiError, Sender, SenderOptions};

pub struct ProgramSink {
    sender: Sender,
    rate: FrameRate,
}

impl ProgramSink {
    /// Shows up in vMix and OBS as "COMPUTER (name)".
    pub fn new(ndi: Arc<Ndi>, name: &str, rate: FrameRate) -> Result<Self, NdiError> {
        let sender = Sender::new(
            ndi,
            &SenderOptions {
                name: name.to_string(),
                clock_video: false,
                opaque: true,
            },
        )?;
        Ok(Self { sender, rate })
    }

    pub fn sender(&self) -> &Sender {
        &self.sender
    }
}

impl VideoSink for ProgramSink {
    fn send(&mut self, program: &VideoFrame, _tick: &Tick) {
        self.sender.send_video(program, self.rate);
    }
}
