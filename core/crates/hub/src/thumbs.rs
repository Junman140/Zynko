//! Small pictures of Program and each input for the hub's screens.
//!
//! Every few frames a sink shrinks the picture to a thumbnail (RGBA, ready
//! for a screen to draw) and keeps the newest one.

use std::sync::Arc;

use parking_lot::Mutex;
use zynko_engine::{Tick, VideoFrame, VideoSink};

/// One small picture, packed RGBA, rows top to bottom.
#[derive(Clone, Debug)]
pub struct Thumbnail {
    pub width: u32,
    pub height: u32,
    pub rgba: Arc<Vec<u8>>,
    /// Increases with every new picture, so a screen can skip repaints.
    pub serial: u64,
}

pub type ThumbSlot = Arc<Mutex<Option<Thumbnail>>>;

pub struct ThumbSink {
    slot: ThumbSlot,
    width: u32,
    height: u32,
    every: u64,
    serial: u64,
}

impl ThumbSink {
    /// Keep a `width`×`height` picture, refreshed every `every` frames.
    pub fn new(slot: ThumbSlot, width: u32, height: u32, every: u64) -> Self {
        Self {
            slot,
            width,
            height,
            every: every.max(1),
            serial: 0,
        }
    }
}

impl VideoSink for ThumbSink {
    fn send(&mut self, frame: &VideoFrame, tick: &Tick) {
        if !tick.index.is_multiple_of(self.every) || frame.width == 0 || frame.height == 0 {
            return;
        }
        self.serial += 1;
        let rgba = shrink(frame, self.width, self.height);
        *self.slot.lock() = Some(Thumbnail {
            width: self.width,
            height: self.height,
            rgba: Arc::new(rgba),
            serial: self.serial,
        });
    }
}

/// Nearest-pixel shrink from BGRA to RGBA. Good enough for a monitor tile
/// and cheap: about 80 000 pixels a call at 384×216.
pub fn shrink(frame: &VideoFrame, w: u32, h: u32) -> Vec<u8> {
    let (sw, sh) = (frame.width as usize, frame.height as usize);
    let (w, h) = (w as usize, h as usize);
    let src = &frame.data;
    let mut out = vec![0u8; w * h * 4];
    for y in 0..h {
        let sy = (y * sh / h).min(sh - 1);
        let row = sy * sw * 4;
        for x in 0..w {
            let sx = (x * sw / w).min(sw - 1);
            let i = row + sx * 4;
            let o = (y * w + x) * 4;
            if i + 3 < src.len() {
                out[o] = src[i + 2];
                out[o + 1] = src[i + 1];
                out[o + 2] = src[i];
                out[o + 3] = 255;
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shrinks_and_swaps_to_rgba() {
        // 4×2 BGRA: left half blue, right half red.
        let mut data = Vec::new();
        for _y in 0..2 {
            for x in 0..4 {
                data.extend_from_slice(if x < 2 {
                    &[255, 0, 0, 255]
                } else {
                    &[0, 0, 255, 255]
                });
            }
        }
        let f = VideoFrame {
            width: 4,
            height: 2,
            data: Arc::new(data),
        };
        let t = shrink(&f, 2, 1);
        assert_eq!(&t[0..4], &[0, 0, 255, 255]); // blue as RGBA
        assert_eq!(&t[4..8], &[255, 0, 0, 255]); // red as RGBA
    }
}
