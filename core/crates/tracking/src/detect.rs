//! Person detection plumbing that does not depend on any ML library:
//! the detector trait, YOLOX-style preprocessing, output decoding and
//! non-maximum suppression. The model runtime plugs in behind
//! [`PersonDetector`].

use crate::{NormalizedBox, PersonDetection};

/// Anything that can find people in one packed BGRA/BGRX frame.
pub trait PersonDetector: Send {
    fn detect(
        &mut self,
        bgra: &[u8],
        width: u32,
        height: u32,
    ) -> Result<Vec<PersonDetection>, String>;
}

/// How a frame was fitted into the square model input.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Letterbox {
    pub source_w: u32,
    pub source_h: u32,
    pub input_size: u32,
    /// Model pixels per source pixel.
    pub ratio: f32,
}

/// YOLOX input: BGR channel order, planar (CHW), values 0 to 255, image in
/// the top-left corner and the rest padded with 114 (YOLOX's own pre-step).
pub fn letterbox_bgra_to_bgr_chw(
    bgra: &[u8],
    width: u32,
    height: u32,
    input_size: u32,
) -> Result<(Vec<f32>, Letterbox), String> {
    if width == 0 || height == 0 || input_size == 0 {
        return Err("Frame and model sizes must be positive".to_string());
    }
    if bgra.len() != width as usize * height as usize * 4 {
        return Err("Frame buffer does not match its size".to_string());
    }
    let ratio = (input_size as f32 / width as f32).min(input_size as f32 / height as f32);
    let new_w = ((width as f32 * ratio).round() as u32).clamp(1, input_size);
    let new_h = ((height as f32 * ratio).round() as u32).clamp(1, input_size);
    let plane = (input_size * input_size) as usize;
    let mut out = vec![114.0_f32; plane * 3];
    for y in 0..new_h {
        let sy = ((y as f32 + 0.5) / ratio) as u32;
        let sy = sy.min(height - 1) as usize;
        for x in 0..new_w {
            let sx = (((x as f32 + 0.5) / ratio) as u32).min(width - 1) as usize;
            let src = (sy * width as usize + sx) * 4;
            let dst = y as usize * input_size as usize + x as usize;
            out[dst] = f32::from(bgra[src]); // B
            out[plane + dst] = f32::from(bgra[src + 1]); // G
            out[2 * plane + dst] = f32::from(bgra[src + 2]); // R
        }
    }
    Ok((
        out,
        Letterbox {
            source_w: width,
            source_h: height,
            input_size,
            ratio,
        },
    ))
}

/// Decodes raw YOLOX output rows `[cx, cy, w, h, objectness, class...]`
/// (box values still in grid units, scores already sigmoid) into person
/// boxes in normalized source coordinates. COCO class 0 is "person".
pub fn decode_yolox_people(
    output: &[f32],
    num_classes: usize,
    letterbox: Letterbox,
    min_score: f32,
    nms_iou: f32,
) -> Result<Vec<PersonDetection>, String> {
    let row = 5 + num_classes;
    if num_classes == 0 || !output.len().is_multiple_of(row) {
        return Err("Model output does not match the YOLOX layout".to_string());
    }
    let size = letterbox.input_size as usize;
    let mut grids = Vec::new();
    for stride in [8_usize, 16, 32] {
        let cells = size / stride;
        for gy in 0..cells {
            for gx in 0..cells {
                grids.push((gx as f32, gy as f32, stride as f32));
            }
        }
    }
    if grids.len() != output.len() / row {
        return Err(format!(
            "Model output has {} boxes; a {size} input should give {}",
            output.len() / row,
            grids.len()
        ));
    }
    let sw = letterbox.source_w as f32;
    let sh = letterbox.source_h as f32;
    let mut found = Vec::new();
    for (i, (gx, gy, stride)) in grids.into_iter().enumerate() {
        let r = &output[i * row..(i + 1) * row];
        let score = r[4] * r[5];
        if !score.is_finite() || score < min_score {
            continue;
        }
        let cx = (r[0] + gx) * stride / letterbox.ratio;
        let cy = (r[1] + gy) * stride / letterbox.ratio;
        let w = r[2].min(10.0).exp() * stride / letterbox.ratio;
        let h = r[3].min(10.0).exp() * stride / letterbox.ratio;
        let x0 = ((cx - w / 2.0) / sw).clamp(0.0, 1.0);
        let y0 = ((cy - h / 2.0) / sh).clamp(0.0, 1.0);
        let x1 = ((cx + w / 2.0) / sw).clamp(0.0, 1.0);
        let y1 = ((cy + h / 2.0) / sh).clamp(0.0, 1.0);
        if x1 <= x0 || y1 <= y0 {
            continue;
        }
        found.push(PersonDetection {
            bbox: NormalizedBox::new(x0, y0, x1 - x0, y1 - y0),
            confidence: score,
        });
    }
    Ok(non_max_suppression(found, nms_iou))
}

/// Keeps the best box of each overlapping cluster.
pub fn non_max_suppression(mut boxes: Vec<PersonDetection>, iou: f32) -> Vec<PersonDetection> {
    boxes.sort_by(|a, b| {
        b.confidence
            .partial_cmp(&a.confidence)
            .unwrap_or(std::cmp::Ordering::Equal)
    });
    let mut kept: Vec<PersonDetection> = Vec::new();
    for candidate in boxes {
        if kept.iter().all(|k| k.bbox.iou(&candidate.bbox) <= iou) {
            kept.push(candidate);
        }
    }
    kept
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn letterbox_keeps_aspect_and_pads_with_114() {
        // 4x2 frame, blue=10 green=20 red=30.
        let frame: Vec<u8> = std::iter::repeat([10, 20, 30, 255])
            .take(8)
            .flatten()
            .collect();
        let (input, lb) = letterbox_bgra_to_bgr_chw(&frame, 4, 2, 8).unwrap();
        assert_eq!(lb.ratio, 2.0);
        assert_eq!(input.len(), 3 * 64);
        assert_eq!(input[0], 10.0); // B plane, top-left
        assert_eq!(input[64], 20.0); // G plane
        assert_eq!(input[128], 30.0); // R plane
        assert_eq!(input[3 * 8], 10.0); // last image row (y=3)
        assert_eq!(input[4 * 8], 114.0); // padding below the image
        assert!(letterbox_bgra_to_bgr_chw(&frame, 4, 3, 8).is_err());
    }

    #[test]
    fn decode_finds_one_person_and_drops_duplicates_and_other_classes() {
        let size = 64_u32; // grids: 8x8 + 4x4 + 2x2 = 84 rows
        let classes = 2;
        let row = 5 + classes;
        let mut out = vec![0.0_f32; 84 * row];
        // Stride-8 cell (gx 3, gy 3): person centred at (28, 28), 16x32 px.
        let i = 3 * 8 + 3;
        out[i * row..i * row + 7].copy_from_slice(&[
            0.5,
            0.5,
            2f32.ln(),
            4f32.ln(),
            0.9,
            0.95,
            0.1,
        ]);
        // Neighbour cell predicting almost the same box with a lower score.
        let j = 3 * 8 + 4;
        out[j * row..j * row + 7].copy_from_slice(&[
            -0.5,
            0.5,
            2f32.ln(),
            4f32.ln(),
            0.8,
            0.9,
            0.0,
        ]);
        // A confident non-person (class 1) must be ignored.
        let k = 64;
        out[k * row..k * row + 7].copy_from_slice(&[0.5, 0.5, 0.0, 0.0, 0.99, 0.0, 0.99]);
        let lb = Letterbox {
            source_w: 128,
            source_h: 64,
            input_size: size,
            ratio: 0.5,
        };
        let people = decode_yolox_people(&out, classes, lb, 0.3, 0.45).unwrap();
        assert_eq!(people.len(), 1);
        let p = people[0];
        assert!((p.confidence - 0.855).abs() < 1e-3);
        // Source box: centre (56, 56), 32x64 -> x 40..72 of 128, y 24..64 of 64 (clamped).
        assert!((p.bbox.x - 40.0 / 128.0).abs() < 1e-3);
        assert!((p.bbox.w - 32.0 / 128.0).abs() < 1e-3);
        assert!((p.bbox.y - 24.0 / 64.0).abs() < 1e-3);
        assert!((p.bbox.y + p.bbox.h - 1.0).abs() < 1e-3);
    }

    #[test]
    fn decode_rejects_wrong_layouts() {
        let lb = Letterbox {
            source_w: 10,
            source_h: 10,
            input_size: 64,
            ratio: 1.0,
        };
        assert!(decode_yolox_people(&[0.0; 13], 2, lb, 0.3, 0.45).is_err());
        assert!(decode_yolox_people(&[0.0; 7 * 10], 2, lb, 0.3, 0.45).is_err());
    }
}
