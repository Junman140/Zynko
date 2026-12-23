//! Receiving an NDI source as a hub input, on its own thread.

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread::JoinHandle;

use zynko_engine::VideoFrame;

use crate::{Ndi, NdiError, c_string, sys};

/// One block of received sound, one Vec per channel.
#[derive(Clone, Debug)]
pub struct AudioBlock {
    pub sample_rate: u32,
    pub channels: Vec<Vec<f32>>,
    /// When the sender made it, in 100 ns units, if it said.
    pub timestamp: Option<i64>,
}

#[derive(Clone, Debug)]
pub struct ReceivedVideo {
    pub frame: VideoFrame,
    pub rate: (u32, u32),
    pub timestamp: Option<i64>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ReceiverStats {
    pub video_frames: i64,
    pub dropped_video_frames: i64,
    pub audio_frames: i64,
    pub dropped_audio_frames: i64,
    pub connected: bool,
}

struct Inner {
    ndi: Arc<Ndi>,
    instance: sys::Instance,
}

// NDI receiver instances may be used from any thread.
unsafe impl Send for Inner {}
unsafe impl Sync for Inner {}

impl Drop for Inner {
    fn drop(&mut self) {
        unsafe { (self.ndi.api.recv_destroy)(self.instance) };
    }
}

pub struct Receiver {
    inner: Arc<Inner>,
    stop: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
}

impl Receiver {
    /// Connects to the source called `source` (its full NDI name) and calls
    /// `on_video` and `on_audio` from the receiver's thread.
    pub fn connect(
        ndi: Arc<Ndi>,
        source: &str,
        receiver_name: &str,
        mut on_video: impl FnMut(ReceivedVideo) + Send + 'static,
        mut on_audio: impl FnMut(AudioBlock) + Send + 'static,
    ) -> Result<Self, NdiError> {
        let source_name = c_string(source)?;
        let recv_name = c_string(receiver_name)?;
        let create = sys::RecvCreateV3 {
            source: sys::Source {
                name: source_name.as_ptr(),
                url: std::ptr::null(),
            },
            // Ask NDI for BGRA, the engine's format; it converts on its side.
            color_format: sys::COLOR_BGRX_BGRA,
            bandwidth: sys::BANDWIDTH_HIGHEST,
            allow_video_fields: false,
            recv_name: recv_name.as_ptr(),
        };
        let instance = unsafe { (ndi.api.recv_create_v3)(&create) };
        if instance.is_null() {
            return Err(NdiError::Create("receiver"));
        }
        let inner = Arc::new(Inner { ndi, instance });
        let stop = Arc::new(AtomicBool::new(false));
        let thread = std::thread::Builder::new()
            .name(format!("zynko-ndi-in {source}"))
            .spawn({
                let inner = inner.clone();
                let stop = stop.clone();
                move || {
                    while !stop.load(Ordering::Relaxed) {
                        capture(&inner, &mut on_video, &mut on_audio);
                    }
                }
            })
            .expect("receiver thread starts");
        Ok(Self {
            inner,
            stop,
            thread: Some(thread),
        })
    }

    /// Tells the source whether it is live or next, so a camera's own tally
    /// light (and Zynko's phone app) can show it.
    pub fn set_tally(&self, on_program: bool, on_preview: bool) {
        let tally = sys::Tally {
            on_program,
            on_preview,
        };
        unsafe { (self.inner.ndi.api.recv_set_tally)(self.inner.instance, &tally) };
    }

    pub fn stats(&self) -> ReceiverStats {
        let mut total = sys::RecvPerformance::default();
        let mut dropped = sys::RecvPerformance::default();
        let api = &self.inner.ndi.api;
        unsafe { (api.recv_get_performance)(self.inner.instance, &mut total, &mut dropped) };
        let connected = unsafe { (api.recv_get_no_connections)(self.inner.instance) } > 0;
        ReceiverStats {
            video_frames: total.video_frames,
            dropped_video_frames: dropped.video_frames,
            audio_frames: total.audio_frames,
            dropped_audio_frames: dropped.audio_frames,
            connected,
        }
    }
}

impl Drop for Receiver {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

fn timestamp(t: i64) -> Option<i64> {
    (t != i64::MAX && t != 0).then_some(t)
}

/// Waits up to 100 ms for one frame and hands it on.
fn capture(
    inner: &Inner,
    on_video: &mut impl FnMut(ReceivedVideo),
    on_audio: &mut impl FnMut(AudioBlock),
) {
    let api = &inner.ndi.api;
    let mut video = sys::VideoFrameV2::default();
    let mut audio = sys::AudioFrameV3::default();
    let mut meta = sys::MetadataFrame::default();
    let kind =
        unsafe { (api.recv_capture_v3)(inner.instance, &mut video, &mut audio, &mut meta, 100) };
    match kind {
        sys::FRAME_VIDEO => {
            if let Some(frame) = copy_bgra(&video) {
                on_video(ReceivedVideo {
                    frame,
                    rate: (video.frame_rate_n as u32, video.frame_rate_d.max(1) as u32),
                    timestamp: timestamp(video.timestamp),
                });
            }
            unsafe { (api.recv_free_video_v2)(inner.instance, &video) };
        }
        sys::FRAME_AUDIO => {
            if let Some(block) = copy_audio(&audio) {
                on_audio(block);
            }
            unsafe { (api.recv_free_audio_v3)(inner.instance, &audio) };
        }
        sys::FRAME_METADATA => unsafe { (api.recv_free_metadata)(inner.instance, &meta) },
        sys::FRAME_ERROR => std::thread::sleep(std::time::Duration::from_millis(100)),
        _ => {}
    }
}

fn copy_bgra(v: &sys::VideoFrameV2) -> Option<VideoFrame> {
    if v.data.is_null() || v.xres <= 0 || v.yres <= 0 {
        return None;
    }
    if v.fourcc != sys::FOURCC_BGRA && v.fourcc != sys::FOURCC_BGRX {
        return None;
    }
    let (w, h) = (v.xres as usize, v.yres as usize);
    let row = w * 4;
    let stride = v.line_stride_in_bytes.max(row as i32) as usize;
    let mut data = vec![0u8; row * h];
    for (y, dst) in data.chunks_exact_mut(row).enumerate() {
        let src = unsafe { std::slice::from_raw_parts(v.data.add(y * stride), row) };
        dst.copy_from_slice(src);
    }
    if v.fourcc == sys::FOURCC_BGRX {
        for px in data.chunks_exact_mut(4) {
            px[3] = 255;
        }
    }
    VideoFrame::from_bgra(w as u32, h as u32, data)
}

fn copy_audio(a: &sys::AudioFrameV3) -> Option<AudioBlock> {
    if a.data.is_null() || a.no_channels <= 0 || a.no_samples <= 0 || a.fourcc != sys::FOURCC_FLTP {
        return None;
    }
    let samples = a.no_samples as usize;
    let stride = a.channel_stride_in_bytes as usize;
    let channels = (0..a.no_channels as usize)
        .map(|c| {
            let start = unsafe { a.data.add(c * stride) } as *const f32;
            unsafe { std::slice::from_raw_parts(start, samples) }.to_vec()
        })
        .collect();
    Some(AudioBlock {
        sample_rate: a.sample_rate as u32,
        channels,
        timestamp: timestamp(a.timestamp),
    })
}
