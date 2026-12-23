//! Video frames as the engine sees them: tightly packed BGRA, shared by `Arc`
//! so an input frame is never copied on its way to the compositor.

use std::sync::Arc;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct VideoFrame {
    pub width: u32,
    pub height: u32,
    /// Packed BGRA, `width * height * 4` bytes, rows top to bottom.
    pub data: Arc<Vec<u8>>,
}

impl VideoFrame {
    /// Wraps packed BGRA bytes; `None` if the size does not match.
    pub fn from_bgra(width: u32, height: u32, data: Vec<u8>) -> Option<Self> {
        (width > 0 && height > 0 && data.len() == width as usize * height as usize * 4).then(|| {
            Self {
                width,
                height,
                data: Arc::new(data),
            }
        })
    }

    /// A frame filled with one BGRA colour.
    pub fn solid(width: u32, height: u32, bgra: [u8; 4]) -> Self {
        let mut data = vec![0u8; width as usize * height as usize * 4];
        for px in data.chunks_exact_mut(4) {
            px.copy_from_slice(&bgra);
        }
        Self {
            width,
            height,
            data: Arc::new(data),
        }
    }

    pub fn stride(&self) -> usize {
        self.width as usize * 4
    }

    /// BGRA of one pixel (for tests and probes).
    pub fn pixel(&self, x: u32, y: u32) -> [u8; 4] {
        let i = y as usize * self.stride() + x as usize * 4;
        [
            self.data[i],
            self.data[i + 1],
            self.data[i + 2],
            self.data[i + 3],
        ]
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_wrong_sizes() {
        assert!(VideoFrame::from_bgra(2, 2, vec![0; 15]).is_none());
        assert!(VideoFrame::from_bgra(0, 2, vec![]).is_none());
        assert!(VideoFrame::from_bgra(2, 2, vec![0; 16]).is_some());
    }

    #[test]
    fn solid_fills_every_pixel() {
        let f = VideoFrame::solid(3, 2, [1, 2, 3, 255]);
        assert_eq!(f.pixel(2, 1), [1, 2, 3, 255]);
    }
}
