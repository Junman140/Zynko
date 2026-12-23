//! Opening a capture card or webcam and feeding its frames to the hub.

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::thread::JoinHandle;

use nokhwa::Camera;
use nokhwa::pixel_format::RgbFormat;
use nokhwa::utils::{ApiBackend, CameraIndex, FrameFormat, RequestedFormat, RequestedFormatType};
use zynko_engine::VideoFrame;

use crate::convert::{Matrix, nv12_to_bgra, rgb_to_bgra, yuyv_to_bgra};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeviceInfo {
    /// Pass this to [`WiredCamera::open`].
    pub index: u32,
    pub name: String,
    pub description: String,
}

/// Every capture card and webcam the computer can see.
pub fn list() -> Vec<DeviceInfo> {
    nokhwa::query(ApiBackend::Auto)
        .map(|cams| {
            cams.into_iter()
                .filter_map(|c| match c.index() {
                    CameraIndex::Index(i) => Some(DeviceInfo {
                        index: *i,
                        name: c.human_name(),
                        description: c.description().to_string(),
                    }),
                    CameraIndex::String(_) => None,
                })
                .collect()
        })
        .unwrap_or_default()
}

#[derive(Debug)]
pub struct CaptureError(pub String);

impl std::fmt::Display for CaptureError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "the capture device could not start: {}", self.0)
    }
}

impl std::error::Error for CaptureError {}

/// A running capture card or webcam. Frames flow to the callback until it
/// is dropped.
pub struct WiredCamera {
    stop: Arc<AtomicBool>,
    frames: Arc<AtomicU64>,
    thread: Option<JoinHandle<()>>,
    pub width: u32,
    pub height: u32,
    pub fps: u32,
}

impl WiredCamera {
    /// Opens device `index` at its highest frame rate (a capture card's
    /// signal rate) and calls `on_frame` from its own thread.
    pub fn open(
        index: u32,
        mut on_frame: impl FnMut(VideoFrame) + Send + 'static,
    ) -> Result<Self, CaptureError> {
        let requested = RequestedFormat::new::<RgbFormat>(RequestedFormatType::AbsoluteHighestFrameRate);
        // Open once here to learn the format and fail early, then hand the
        // camera to the capture thread.
        let (tx, rx) = std::sync::mpsc::channel::<Result<(u32, u32, u32), String>>();
        let stop = Arc::new(AtomicBool::new(false));
        let frames = Arc::new(AtomicU64::new(0));
        let thread = std::thread::Builder::new()
            .name(format!("zynko-capture {index}"))
            .spawn({
                let (stop, frames) = (stop.clone(), frames.clone());
                move || {
                    let mut camera = match Camera::new(CameraIndex::Index(index), requested)
                        .and_then(|mut c| c.open_stream().map(|_| c))
                    {
                        Ok(c) => c,
                        Err(e) => {
                            let _ = tx.send(Err(e.to_string()));
                            return;
                        }
                    };
                    let fmt = camera.camera_format();
                    let _ = tx.send(Ok((fmt.width(), fmt.height(), fmt.frame_rate())));
                    while !stop.load(Ordering::Relaxed) {
                        let Ok(buf) = camera.frame() else {
                            continue;
                        };
                        let res = buf.resolution();
                        let (w, h) = (res.width(), res.height());
                        let m = Matrix::for_height(h);
                        let frame = match buf.source_frame_format() {
                            FrameFormat::YUYV => yuyv_to_bgra(w, h, buf.buffer(), m),
                            FrameFormat::NV12 => nv12_to_bgra(w, h, buf.buffer(), m),
                            FrameFormat::RAWRGB => rgb_to_bgra(w, h, buf.buffer()),
                            FrameFormat::MJPEG => {
                                let mut d = zune_jpeg::JpegDecoder::new(buf.buffer());
                                d.decode().ok().and_then(|rgb| rgb_to_bgra(w, h, &rgb))
                            }
                            _ => None,
                        };
                        if let Some(f) = frame {
                            frames.fetch_add(1, Ordering::Relaxed);
                            on_frame(f);
                        }
                    }
                    let _ = camera.stop_stream();
                }
            })
            .map_err(|e| CaptureError(e.to_string()))?;
        match rx.recv() {
            Ok(Ok((width, height, fps))) => Ok(Self {
                stop,
                frames,
                thread: Some(thread),
                width,
                height,
                fps,
            }),
            Ok(Err(e)) => {
                let _ = thread.join();
                Err(CaptureError(e))
            }
            Err(_) => Err(CaptureError("the capture thread ended".into())),
        }
    }

    pub fn frames(&self) -> u64 {
        self.frames.load(Ordering::Relaxed)
    }
}

impl Drop for WiredCamera {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}
