use crate::api::ndi::NdiVideoFrame;

/// CPU reference scaler for validating output geometry and pixel layout before
/// a GPU compositor replaces it in the production render path.
pub fn scale_bgra_to_fit(
    source: &NdiVideoFrame,
    output_width: u32,
    output_height: u32,
) -> Result<NdiVideoFrame, String> {
    validate_frame(source)?;
    if output_width == 0 || output_height == 0 {
        return Err("Output dimensions must be positive".to_string());
    }

    let width_limited = u64::from(output_width) * u64::from(source.height)
        <= u64::from(output_height) * u64::from(source.width);
    let (scaled_width, scaled_height) = if width_limited {
        (
            output_width,
            (u64::from(source.height) * u64::from(output_width) / u64::from(source.width)).max(1)
                as u32,
        )
    } else {
        (
            (u64::from(source.width) * u64::from(output_height) / u64::from(source.height)).max(1)
                as u32,
            output_height,
        )
    };
    let output_len = checked_frame_len(output_width, output_height)?;
    let mut data = vec![0_u8; output_len];
    for pixel in data.chunks_exact_mut(4) {
        pixel[3] = 255;
    }

    let left = (output_width - scaled_width) / 2;
    let top = (output_height - scaled_height) / 2;
    for y in 0..scaled_height {
        let source_y =
            (u64::from(y) * u64::from(source.height) / u64::from(scaled_height)) as usize;
        for x in 0..scaled_width {
            let source_x =
                (u64::from(x) * u64::from(source.width) / u64::from(scaled_width)) as usize;
            let source_index = (source_y * source.width as usize + source_x) * 4;
            let output_index =
                (((top + y) as usize * output_width as usize) + (left + x) as usize) * 4;
            data[output_index..output_index + 4]
                .copy_from_slice(&source.data[source_index..source_index + 4]);
        }
    }

    Ok(NdiVideoFrame {
        width: output_width,
        height: output_height,
        frame_rate_n: source.frame_rate_n,
        frame_rate_d: source.frame_rate_d,
        frame_number: source.frame_number,
        data,
    })
}

/// CPU reference dissolve primitive. `amount` is the incoming source's
/// contribution, clamped to [0, 1].
pub fn dissolve_bgra(
    outgoing: &NdiVideoFrame,
    incoming: &NdiVideoFrame,
    amount: f32,
) -> Result<NdiVideoFrame, String> {
    validate_frame(outgoing)?;
    validate_frame(incoming)?;
    if outgoing.width != incoming.width || outgoing.height != incoming.height {
        return Err("Dissolve inputs must have matching dimensions".to_string());
    }
    if !amount.is_finite() {
        return Err("Dissolve amount must be finite".to_string());
    }

    let amount = amount.clamp(0.0, 1.0);
    let mut data = Vec::with_capacity(outgoing.data.len());
    for (from, to) in outgoing.data.iter().zip(incoming.data.iter()) {
        data.push((f32::from(*from) * (1.0 - amount) + f32::from(*to) * amount).round() as u8);
    }

    Ok(NdiVideoFrame {
        width: outgoing.width,
        height: outgoing.height,
        frame_rate_n: outgoing.frame_rate_n,
        frame_rate_d: outgoing.frame_rate_d,
        frame_number: outgoing.frame_number.max(incoming.frame_number),
        data,
    })
}

/// Applies a linear fade to opaque black. The argument is the black
/// contribution in [0, 1].
pub fn fade_bgra_to_black(source: &NdiVideoFrame, amount: f32) -> Result<NdiVideoFrame, String> {
    validate_frame(source)?;
    if !amount.is_finite() {
        return Err("Fade amount must be finite".to_string());
    }
    let amount = amount.clamp(0.0, 1.0);
    let visible = 1.0 - amount;
    let mut data = Vec::with_capacity(source.data.len());
    for pixel in source.data.chunks_exact(4) {
        for channel in &pixel[..3] {
            data.push((f32::from(*channel) * visible).round() as u8);
        }
        data.push((f32::from(pixel[3]) * visible + 255.0 * amount).round() as u8);
    }
    Ok(NdiVideoFrame {
        width: source.width,
        height: source.height,
        frame_rate_n: source.frame_rate_n,
        frame_rate_d: source.frame_rate_d,
        frame_number: source.frame_number,
        data,
    })
}

fn validate_frame(frame: &NdiVideoFrame) -> Result<(), String> {
    let expected = checked_frame_len(frame.width, frame.height)?;
    if frame.data.len() != expected {
        return Err(format!(
            "Frame buffer has {} bytes; expected {expected}",
            frame.data.len()
        ));
    }
    Ok(())
}

fn checked_frame_len(width: u32, height: u32) -> Result<usize, String> {
    if width == 0 || height == 0 {
        return Err("Frame dimensions must be positive".to_string());
    }
    (width as usize)
        .checked_mul(height as usize)
        .and_then(|pixels| pixels.checked_mul(4))
        .ok_or_else(|| "Frame dimensions overflow".to_string())
}

#[cfg(test)]
mod tests {
    use super::{dissolve_bgra, fade_bgra_to_black, scale_bgra_to_fit};
    use crate::api::ndi::NdiVideoFrame;

    fn frame(width: u32, height: u32, pixels: Vec<u8>) -> NdiVideoFrame {
        NdiVideoFrame {
            width,
            height,
            frame_rate_n: 30,
            frame_rate_d: 1,
            frame_number: 9,
            data: pixels,
        }
    }

    #[test]
    fn scaler_preserves_aspect_ratio_and_letterboxes_in_bgra() {
        let source = frame(2, 1, vec![1, 2, 3, 4, 5, 6, 7, 8]);
        let output = scale_bgra_to_fit(&source, 2, 2).unwrap();
        assert_eq!((output.width, output.height), (2, 2));
        assert_eq!(
            output.data,
            vec![1, 2, 3, 4, 5, 6, 7, 8, 0, 0, 0, 255, 0, 0, 0, 255]
        );
        assert_eq!(output.frame_number, 9);
    }

    #[test]
    fn dissolve_clamps_endpoints_and_interpolates_bgra_channels() {
        let outgoing = frame(1, 1, vec![0, 20, 100, 255]);
        let incoming = frame(1, 1, vec![100, 40, 0, 255]);
        assert_eq!(
            dissolve_bgra(&outgoing, &incoming, 0.0).unwrap().data,
            outgoing.data
        );
        assert_eq!(
            dissolve_bgra(&outgoing, &incoming, 1.0).unwrap().data,
            incoming.data
        );
        assert_eq!(
            dissolve_bgra(&outgoing, &incoming, 0.5).unwrap().data,
            vec![50, 30, 50, 255]
        );
        assert_eq!(
            dissolve_bgra(&outgoing, &incoming, 2.0).unwrap().data,
            incoming.data
        );
    }

    #[test]
    fn dissolve_rejects_different_frame_sizes() {
        let outgoing = frame(1, 1, vec![0, 0, 0, 255]);
        let incoming = frame(2, 1, vec![0, 0, 0, 255, 0, 0, 0, 255]);
        assert!(dissolve_bgra(&outgoing, &incoming, 0.5).is_err());
    }

    #[test]
    fn fade_to_black_clamps_and_keeps_output_opaque() {
        let source = frame(1, 1, vec![100, 150, 200, 128]);
        assert_eq!(fade_bgra_to_black(&source, 0.0).unwrap().data, source.data);
        assert_eq!(
            fade_bgra_to_black(&source, 1.0).unwrap().data,
            vec![0, 0, 0, 255]
        );
        assert_eq!(
            fade_bgra_to_black(&source, 2.0).unwrap().data,
            vec![0, 0, 0, 255]
        );
        assert_eq!(
            fade_bgra_to_black(&source, 0.5).unwrap().data,
            vec![50, 75, 100, 192]
        );
    }
}
