//! Synthetic test sources: a coloured field with a moving white block, so
//! motion, scaling and dropped frames are easy to see and to measure.

use crate::frame::VideoFrame;

/// Frame `index` of test source `seed` at `width` x `height`.
pub fn pattern(width: u32, height: u32, index: u64, seed: u32) -> VideoFrame {
    let hue = [
        [0x76, 0xD5, 0x2B],
        [0x4A, 0x3B, 0xFF],
        [0xE0, 0x90, 0x30],
        [0x30, 0xB0, 0xE0],
    ][seed as usize % 4];
    let mut data = vec![0u8; width as usize * height as usize * 4];
    let block = (height / 6).max(2);
    let travel = width.saturating_sub(block).max(1) as u64;
    let bx = ((index * 8) % travel) as u32;
    let by = height / 2 - block / 2;
    for (y, row) in data.chunks_exact_mut(width as usize * 4).enumerate() {
        let shade = 120 + (y as u32 * 100 / height) as u16;
        for (x, px) in row.chunks_exact_mut(4).enumerate() {
            let (x, y) = (x as u32, y as u32);
            let inside = x >= bx && x < bx + block && y >= by && y < by + block;
            if inside {
                px.copy_from_slice(&[255, 255, 255, 255]);
            } else {
                px[0] = (hue[0] as u16 * shade / 220) as u8;
                px[1] = (hue[1] as u16 * shade / 220) as u8;
                px[2] = (hue[2] as u16 * shade / 220) as u8;
                px[3] = 255;
            }
        }
    }
    VideoFrame::from_bgra(width, height, data).expect("pattern size is exact")
}

#[cfg(test)]
mod tests {
    #[test]
    fn block_moves_between_frames() {
        let a = super::pattern(64, 36, 0, 0);
        let b = super::pattern(64, 36, 3, 0);
        assert_ne!(a.data, b.data);
        assert_eq!(a.pixel(0, 18), [255, 255, 255, 255]);
    }
}
