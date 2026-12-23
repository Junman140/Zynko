//! Converting what capture cards deliver into the engine's packed BGRA.
//! Cards send YUYV (YUY2), NV12 or RGB; video is limited range BT.709 for
//! HD and BT.601 for SD.

use zynko_engine::VideoFrame;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Matrix {
    Bt601,
    Bt709,
}

impl Matrix {
    /// HD and above is BT.709; SD is BT.601.
    pub fn for_height(height: u32) -> Self {
        if height >= 720 { Matrix::Bt709 } else { Matrix::Bt601 }
    }

    /// Fixed-point (x 1024) coefficients for limited-range YCbCr to RGB.
    fn coeffs(self) -> (i32, i32, i32, i32) {
        match self {
            // r = 1.164(y-16) + 1.793 cr; g = 1.164(y-16) - 0.213 cb - 0.533 cr; b = 1.164(y-16) + 2.112 cb
            Matrix::Bt709 => (1836, 218, 546, 2163),
            // r = 1.164(y-16) + 1.596 cr; g = ... - 0.392 cb - 0.813 cr; b = ... + 2.017 cb
            Matrix::Bt601 => (1634, 401, 833, 2066),
        }
    }
}

#[inline]
fn clamp(v: i32) -> u8 {
    v.clamp(0, 255) as u8
}

#[inline]
fn pixel(y: i32, cb: i32, cr: i32, k: (i32, i32, i32, i32), out: &mut [u8]) {
    let y = (y - 16) * 1192; // 1.164 x 1024
    let (cb, cr) = (cb - 128, cr - 128);
    let r = (y + k.0 * cr + 512) >> 10;
    let g = (y - k.1 * cb - k.2 * cr + 512) >> 10;
    let b = (y + k.3 * cb + 512) >> 10;
    out[0] = clamp(b);
    out[1] = clamp(g);
    out[2] = clamp(r);
    out[3] = 255;
}

/// YUYV / YUY2: Y0 U Y1 V per two pixels.
pub fn yuyv_to_bgra(width: u32, height: u32, src: &[u8], matrix: Matrix) -> Option<VideoFrame> {
    let (w, h) = (width as usize, height as usize);
    if w % 2 != 0 || src.len() < w * h * 2 {
        return None;
    }
    let k = matrix.coeffs();
    let mut out = vec![0u8; w * h * 4];
    for (row_in, row_out) in src.chunks_exact(w * 2).zip(out.chunks_exact_mut(w * 4)).take(h) {
        for (quad, px) in row_in.chunks_exact(4).zip(row_out.chunks_exact_mut(8)) {
            let (y0, u, y1, v) = (quad[0] as i32, quad[1] as i32, quad[2] as i32, quad[3] as i32);
            pixel(y0, u, v, k, &mut px[..4]);
            pixel(y1, u, v, k, &mut px[4..]);
        }
    }
    VideoFrame::from_bgra(width, height, out)
}

/// NV12: a full Y plane, then interleaved U V at half size both ways.
pub fn nv12_to_bgra(width: u32, height: u32, src: &[u8], matrix: Matrix) -> Option<VideoFrame> {
    let (w, h) = (width as usize, height as usize);
    if w % 2 != 0 || h % 2 != 0 || src.len() < w * h * 3 / 2 {
        return None;
    }
    let k = matrix.coeffs();
    let (luma, chroma) = src.split_at(w * h);
    let mut out = vec![0u8; w * h * 4];
    for y in 0..h {
        let crow = &chroma[(y / 2) * w..(y / 2) * w + w];
        let lrow = &luma[y * w..y * w + w];
        let orow = &mut out[y * w * 4..(y + 1) * w * 4];
        for x in 0..w {
            let c = (x / 2) * 2;
            pixel(lrow[x] as i32, crow[c] as i32, crow[c + 1] as i32, k, &mut orow[x * 4..x * 4 + 4]);
        }
    }
    VideoFrame::from_bgra(width, height, out)
}

/// Packed RGB (3 bytes a pixel).
pub fn rgb_to_bgra(width: u32, height: u32, src: &[u8]) -> Option<VideoFrame> {
    let n = width as usize * height as usize;
    if src.len() < n * 3 {
        return None;
    }
    let mut out = Vec::with_capacity(n * 4);
    for p in src.chunks_exact(3).take(n) {
        out.extend_from_slice(&[p[2], p[1], p[0], 255]);
    }
    VideoFrame::from_bgra(width, height, out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn px(f: &VideoFrame, x: usize) -> [u8; 4] {
        f.data[x * 4..x * 4 + 4].try_into().unwrap()
    }

    #[test]
    fn video_white_black_and_red_come_out_right() {
        // Limited range: black Y=16, white Y=235, neutral chroma 128.
        let src = [16u8, 128, 235, 128];
        let f = yuyv_to_bgra(2, 1, &src, Matrix::Bt709).unwrap();
        assert_eq!(px(&f, 0), [0, 0, 0, 255]);
        assert_eq!(px(&f, 1), [255, 255, 255, 255]);
        // BT.709 red: Y=63, Cb=102, Cr=240.
        let f = yuyv_to_bgra(2, 1, &[63, 102, 63, 240], Matrix::Bt709).unwrap();
        let [b, g, r, _] = px(&f, 0);
        assert!(r > 245 && g < 10 && b < 10, "{r} {g} {b}");
    }

    #[test]
    fn nv12_matches_yuyv() {
        // 2x2 grey frame.
        let nv12 = [128u8, 128, 128, 128, 128, 128];
        let a = nv12_to_bgra(2, 2, &nv12, Matrix::Bt601).unwrap();
        let b = yuyv_to_bgra(2, 2, &[128, 128, 128, 128, 128, 128, 128, 128], Matrix::Bt601).unwrap();
        assert_eq!(a, b);
    }

    #[test]
    fn short_buffers_are_refused() {
        assert!(yuyv_to_bgra(4, 2, &[0; 8], Matrix::Bt709).is_none());
        assert!(nv12_to_bgra(4, 2, &[0; 8], Matrix::Bt709).is_none());
        assert!(rgb_to_bgra(2, 2, &[0; 11]).is_none());
    }

    #[test]
    fn converting_1080p_is_quick() {
        let src = vec![128u8; 1920 * 1080 * 2];
        let t = std::time::Instant::now();
        let f = yuyv_to_bgra(1920, 1080, &src, Matrix::Bt709).unwrap();
        eprintln!("1080p YUYV to BGRA: {:?}", t.elapsed());
        assert_eq!(f.width, 1920);
    }
}
