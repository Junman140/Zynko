//! Sending video and sound as an NDI source.

use std::sync::Arc;

use parking_lot::Mutex;
use zynko_engine::{FrameRate, VideoFrame};

use crate::{Ndi, NdiError, c_string, sys};

#[derive(Clone, Debug)]
pub struct SenderOptions {
    /// Shown in vMix, OBS and NDI Studio Monitor after the computer's name.
    pub name: String,
    /// Let NDI pace video. Leave off when the hub's own clock paces it.
    pub clock_video: bool,
    /// The frames carry no transparency, so receivers can skip alpha.
    pub opaque: bool,
}

/// One NDI source. Video is sent without a copy: NDI reads the frame while
/// we keep it alive until the next frame replaces it.
pub struct Sender {
    ndi: Arc<Ndi>,
    instance: sys::Instance,
    opaque: bool,
    in_flight: Mutex<Option<Arc<Vec<u8>>>>,
}

// NDI sender instances may be used from any thread.
unsafe impl Send for Sender {}
unsafe impl Sync for Sender {}

impl Sender {
    pub fn new(ndi: Arc<Ndi>, options: &SenderOptions) -> Result<Self, NdiError> {
        let name = c_string(&options.name)?;
        let create = sys::SendCreate {
            name: name.as_ptr(),
            groups: std::ptr::null(),
            clock_video: options.clock_video,
            clock_audio: false,
        };
        let instance = unsafe { (ndi.api.send_create)(&create) };
        if instance.is_null() {
            return Err(NdiError::Create("sender"));
        }
        Ok(Self {
            ndi,
            instance,
            opaque: options.opaque,
            in_flight: Mutex::new(None),
        })
    }

    pub fn send_video(&self, frame: &VideoFrame, rate: FrameRate) {
        let video = sys::VideoFrameV2 {
            xres: frame.width as i32,
            yres: frame.height as i32,
            fourcc: if self.opaque {
                sys::FOURCC_BGRX
            } else {
                sys::FOURCC_BGRA
            },
            frame_rate_n: rate.num as i32,
            frame_rate_d: rate.den as i32,
            picture_aspect_ratio: frame.width as f32 / frame.height as f32,
            data: frame.data.as_ptr() as *mut u8,
            line_stride_in_bytes: frame.stride() as i32,
            ..Default::default()
        };
        let mut held = self.in_flight.lock();
        // NDI reads this buffer until the next call; the previous one is
        // free once this call returns, so it is dropped after.
        unsafe { (self.ndi.api.send_video_async_v2)(self.instance, &video) };
        *held = Some(frame.data.clone());
    }

    /// Sends one block of sound, one slice per channel, all the same length.
    pub fn send_audio(&self, sample_rate: u32, channels: &[&[f32]]) {
        let Some(samples) = channels.first().map(|c| c.len()) else {
            return;
        };
        if samples == 0 || channels.iter().any(|c| c.len() != samples) {
            return;
        }
        let mut planar = Vec::with_capacity(samples * channels.len());
        for c in channels {
            planar.extend_from_slice(c);
        }
        let audio = sys::AudioFrameV3 {
            sample_rate: sample_rate as i32,
            no_channels: channels.len() as i32,
            no_samples: samples as i32,
            data: planar.as_mut_ptr() as *mut u8,
            channel_stride_in_bytes: (samples * 4) as i32,
            ..Default::default()
        };
        // Audio is sent synchronously, so the buffer may go after the call.
        unsafe { (self.ndi.api.send_audio_v3)(self.instance, &audio) };
    }

    /// Whether any receiver shows this source on program or preview.
    pub fn tally(&self) -> sys::Tally {
        let mut tally = sys::Tally::default();
        unsafe { (self.ndi.api.send_get_tally)(self.instance, &mut tally, 0) };
        tally
    }

    /// How many receivers are connected right now.
    pub fn connections(&self) -> u32 {
        unsafe { (self.ndi.api.send_get_no_connections)(self.instance, 0) }.max(0) as u32
    }
}

impl Drop for Sender {
    fn drop(&mut self) {
        // Wait for NDI to finish with the last frame before freeing it.
        unsafe { (self.ndi.api.send_video_async_v2)(self.instance, std::ptr::null()) };
        unsafe { (self.ndi.api.send_destroy)(self.instance) };
        self.in_flight.lock().take();
    }
}
