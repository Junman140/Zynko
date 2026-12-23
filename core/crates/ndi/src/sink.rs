//! Program as an NDI source: picture paced by the hub's frame clock, and
//! the stream mix from the sound engine on the same source.

use std::sync::Arc;

use zynko_audio::{AudioSink, SAMPLE_RATE, SoundInput};
use zynko_engine::{FrameRate, Tick, VideoFrame, VideoSink};

use crate::{AudioBlock, Ndi, NdiError, Sender, SenderOptions};

/// A video feed as an NDI source, paced by the hub's frame clock: Program,
/// or one camera's own feed through `Engine::add_input_sink`.
pub struct ProgramSink {
    sender: Arc<Sender>,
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
        Ok(Self {
            sender: Arc::new(sender),
            rate,
        })
    }

    pub fn sender(&self) -> &Sender {
        &self.sender
    }

    /// The same NDI source, for the sound engine: add it with
    /// `SoundEngine::add_sink` so Program carries the stream mix.
    pub fn audio(&self) -> NdiAudioSink {
        NdiAudioSink(self.sender.clone())
    }
}

impl VideoSink for ProgramSink {
    fn send(&mut self, program: &VideoFrame, _tick: &Tick) {
        self.sender.send_video(program, self.rate);
    }
}

/// Sends the stream mix as 48 kHz stereo on an NDI source.
pub struct NdiAudioSink(Arc<Sender>);

impl AudioSink for NdiAudioSink {
    fn send(&mut self, left: &[f32], right: &[f32]) {
        self.0.send_audio(SAMPLE_RATE, &[left, right]);
    }
}

/// For `Receiver::connect`'s sound callback: puts an NDI source's sound
/// into a mixer channel.
pub fn audio_into(input: SoundInput) -> impl FnMut(AudioBlock) + Send + 'static {
    move |block: AudioBlock| {
        let planar: Vec<&[f32]> = block.channels.iter().take(2).map(|c| &c[..]).collect();
        input.push_at(block.sample_rate, &planar);
    }
}
