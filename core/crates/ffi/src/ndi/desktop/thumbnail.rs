use super::*;

pub(crate) fn latest_thumbnail(
    handle: u64,
    max_width: u32,
    max_height: u32,
) -> Result<Option<NdiVideoFrame>, String> {
    if max_width == 0 || max_height == 0 {
        return Err("NDI thumbnail dimensions must be positive".to_string());
    }
    let session = receivers()
        .lock()
        .map_err(|_| "NDI receiver registry is poisoned".to_string())?
        .get(&handle)
        .cloned()
        .ok_or_else(|| "unknown NDI receiver handle".to_string())?;
    if !session
        .status
        .read()
        .map_err(|_| "NDI receiver status is poisoned".to_string())?
        .connected
    {
        return Ok(None);
    }
    let frame = session
        .frame_buffer
        .lock()
        .map_err(|_| "NDI frame buffer is poisoned".to_string())?
        .latest();
    match frame {
        Some(frame) => Ok(Some(resize_frame(frame.as_ref(), max_width, max_height)?)),
        None => Ok(None),
    }
}

pub(crate) fn resize_frame(
    frame: &NdiVideoFrame,
    max_width: u32,
    max_height: u32,
) -> Result<NdiVideoFrame, String> {
    let scale = (max_width as f64 / frame.width as f64)
        .min(max_height as f64 / frame.height as f64)
        .min(1.0);
    let width = ((frame.width as f64 * scale).floor() as u32).max(1);
    let height = ((frame.height as f64 * scale).floor() as u32).max(1);
    let capacity = (width as usize)
        .checked_mul(height as usize)
        .and_then(|pixels| pixels.checked_mul(4))
        .ok_or_else(|| "NDI thumbnail dimensions overflow".to_string())?;
    let mut data = vec![0_u8; capacity];
    for y in 0..height {
        let source_y = (y as u64 * frame.height as u64 / height as u64) as usize;
        for x in 0..width {
            let source_x = (x as u64 * frame.width as u64 / width as u64) as usize;
            let source_index = (source_y * frame.width as usize + source_x) * 4;
            let destination_index = (y as usize * width as usize + x as usize) * 4;
            data[destination_index..destination_index + 4]
                .copy_from_slice(&frame.data[source_index..source_index + 4]);
        }
    }
    Ok(NdiVideoFrame {
        width,
        height,
        frame_rate_n: frame.frame_rate_n,
        frame_rate_d: frame.frame_rate_d,
        frame_number: frame.frame_number,
        data,
    })
}
