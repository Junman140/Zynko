use super::*;
use crate::program_clock::FrameRate;

fn program_audio_selection(
    handle: u64,
    target: Instant,
) -> Result<Option<(FrameSelection<NdiAudioFrame>, AudioControl)>, String> {
    let session = receivers()
        .lock()
        .map_err(|_| "NDI receiver registry is poisoned".to_string())?
        .get(&handle)
        .cloned()
        .ok_or_else(|| "unknown NDI receiver handle".to_string())?;
    let control = *session
        .audio_control
        .read()
        .map_err(|_| "NDI input audio control is poisoned".to_string())?;
    let audio_target = if control.delay_ms >= 0 {
        target
            .checked_sub(Duration::from_millis(control.delay_ms as u64))
            .unwrap_or(target)
    } else {
        target
            .checked_add(Duration::from_millis(control.delay_ms.unsigned_abs() as u64))
            .unwrap_or(target)
    };
    let selection = session
        .audio_buffer
        .lock()
        .map_err(|_| "NDI audio buffer is poisoned".to_string())?
        .select_at(audio_target);
    Ok(selection.map(|selection| (selection, control)))
}

pub(crate) fn start_program_output(
    source_name: String,
    width: u32,
    height: u32,
    frame_rate_n: u32,
    frame_rate_d: u32,
) -> Result<(), String> {
    if source_name.trim().is_empty() {
        return Err("Program output source name must not be empty".to_string());
    }
    FrameRate::new(frame_rate_n, frame_rate_d)?;
    let byte_size = (width as usize)
        .checked_mul(height as usize)
        .and_then(|pixels| pixels.checked_mul(4))
        .ok_or_else(|| "Program output dimensions overflow".to_string())?;
    if width == 0 || height == 0 || byte_size > MAX_FRAME_BYTES {
        return Err("Program output dimensions are invalid or too large".to_string());
    }
    let row_stride = width
        .checked_mul(4)
        .and_then(|value| i32::try_from(value).ok())
        .ok_or_else(|| "Program output row stride is too large".to_string())?;
    let rate_n = i32::try_from(frame_rate_n)
        .map_err(|_| "Program frame-rate numerator is too large".to_string())?;
    let rate_d = i32::try_from(frame_rate_d)
        .map_err(|_| "Program frame-rate denominator is too large".to_string())?;
    let source_name_c = CString::new(source_name.clone())
        .map_err(|_| "Program output name contains a NUL byte".to_string())?;
    let mut output = program_output()
        .lock()
        .map_err(|_| "Program output state is poisoned".to_string())?;
    if output.is_some() {
        return Err("A program output sender is already running".to_string());
    }
    let api = api()?;
    let settings = SendCreate {
        ndi_name: source_name_c.as_ptr(),
        groups: std::ptr::null(),
        clock_video: true,
        clock_audio: false,
    };
    let native = unsafe { (api.send_create)(&settings) };
    if native.is_null() {
        return Err("NDI could not create the program output sender".to_string());
    }
    let localhost_output = match LocalhostOutput::start(width, height, frame_rate_n, frame_rate_d) {
        Ok(output) => output,
        Err(error) => {
            unsafe { (api.send_destroy)(native) };
            return Err(error);
        }
    };
    let mut black_data = vec![0_u8; byte_size];
    for pixel in black_data.chunks_exact_mut(4) {
        pixel[3] = 255;
    }
    *output = Some(ProgramOutputSession {
        native_handle: native as usize,
        source_name,
        width,
        height,
        row_stride,
        frame_rate_n: rate_n,
        frame_rate_d: rate_d,
        frames_sent: 0,
        black_data,
        localhost_output,
        master_gain: 1.0,
        master_muted: false,
        last_video_timestamp_ns: 0,
        last_audio_timestamp_ns: 0,
    });
    Ok(())
}

pub(crate) fn stop_program_output() -> Result<(), String> {
    let mut output = program_output()
        .lock()
        .map_err(|_| "Program output state is poisoned".to_string())?;
    if let Some(output) = output.take() {
        let api = api()?;
        unsafe {
            (api.send_destroy)(output.native_handle as *mut c_void);
        }
    }
    Ok(())
}

fn next_output_timestamp_ns(last_timestamp_ns: &mut i64) -> Result<i64, String> {
    let now_ns = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_err(|error| format!("System clock is before the Unix epoch: {error}"))?
        .as_nanos()
        .min(i64::MAX as u128) as i64;
    *last_timestamp_ns = now_ns.max(last_timestamp_ns.saturating_add(1));
    Ok(*last_timestamp_ns)
}

fn send_output_pixels(
    output: &ProgramOutputSession,
    pixels: &[u8],
    timestamp_ns: i64,
) -> Result<(), String> {
    let expected = (output.width as usize)
        .checked_mul(output.height as usize)
        .and_then(|value| value.checked_mul(4))
        .ok_or_else(|| "Program output frame size overflow".to_string())?;
    if pixels.len() != expected {
        return Err(format!(
            "Program frame contains {} bytes; expected {expected}",
            pixels.len()
        ));
    }
    let native_frame = NativeVideoFrameV2 {
        xres: output.width as i32,
        yres: output.height as i32,
        four_cc: FOURCC_BGRA,
        frame_rate_n: output.frame_rate_n,
        frame_rate_d: output.frame_rate_d,
        picture_aspect_ratio: output.width as f32 / output.height as f32,
        frame_format_type: 1,
        timecode: timestamp_ns / 100,
        data: pixels.as_ptr() as *mut u8,
        line_stride_in_bytes: output.row_stride,
        metadata: std::ptr::null(),
        timestamp: timestamp_ns,
    };
    let api = api()?;
    unsafe {
        (api.send_video)(output.native_handle as *mut c_void, &native_frame);
    }
    output.localhost_output.send_frame(pixels);
    Ok(())
}

fn send_output_black(output: &mut ProgramOutputSession) -> Result<(), String> {
    let timestamp_ns = next_output_timestamp_ns(&mut output.last_video_timestamp_ns)?;
    send_output_pixels(output, &output.black_data, timestamp_ns)?;
    output.frames_sent = output.frames_sent.saturating_add(1);
    Ok(())
}

fn output_frame_age_ms(captured_at: Instant) -> u64 {
    Instant::now()
        .saturating_duration_since(captured_at)
        .as_millis()
        .min(u128::from(u64::MAX)) as u64
}

#[allow(clippy::too_many_arguments)] // Keeps the native output telemetry mapping explicit.
fn output_status(
    output: &ProgramOutputSession,
    input_frame_number: u64,
    input_frame_age_ms: u64,
    repeated: bool,
    early: bool,
    held_last_frame: bool,
    signal_lost: bool,
    dropped_frames: u64,
    audio_sent: bool,
    audio_peak: f32,
) -> crate::api::ndi::NdiProgramOutputStatus {
    crate::api::ndi::NdiProgramOutputStatus {
        source_name: output.source_name.clone(),
        width: output.width,
        height: output.height,
        frame_rate_n: output.frame_rate_n as u32,
        frame_rate_d: output.frame_rate_d as u32,
        frames_sent: output.frames_sent,
        input_frame_number,
        input_frame_age_ms,
        repeated,
        early,
        held_last_frame,
        signal_lost,
        dropped_frames,
        audio_sent,
        audio_peak,
    }
}

#[allow(clippy::manual_is_multiple_of)] // Keep the parity check compatible with older Rust.
fn send_output_audio(
    output: &mut ProgramOutputSession,
    interleaved: &[f32],
    input_gain: f32,
    input_muted: bool,
) -> Result<f32, String> {
    if interleaved.len() % 2 != 0 {
        return Err("Program audio must contain stereo sample pairs".to_string());
    }
    let samples_per_channel = interleaved.len() / 2;
    if samples_per_channel == 0 {
        return Ok(0.0);
    }
    let stride = samples_per_channel
        .checked_mul(std::mem::size_of::<f32>())
        .and_then(|value| i32::try_from(value).ok())
        .ok_or_else(|| "Program audio frame is too large".to_string())?;
    let sample_count = i32::try_from(samples_per_channel)
        .map_err(|_| "Program audio sample count is too large".to_string())?;
    let gain = if input_muted || output.master_muted {
        0.0
    } else {
        input_gain * output.master_gain
    };
    let mut planar = vec![0.0_f32; interleaved.len()];
    let mut peak = 0.0_f32;
    for sample_index in 0..samples_per_channel {
        for channel in 0..2 {
            let value = (interleaved[sample_index * 2 + channel] * gain).clamp(-1.0, 1.0);
            planar[channel * samples_per_channel + sample_index] = value;
            peak = peak.max(value.abs());
        }
    }
    let native_audio = NativeAudioFrameV2 {
        sample_rate: 48_000,
        no_channels: 2,
        no_samples: sample_count,
        timecode: next_output_timestamp_ns(&mut output.last_audio_timestamp_ns)? / 100,
        data: planar.as_mut_ptr(),
        channel_stride_in_bytes: stride,
        metadata: std::ptr::null(),
        timestamp: output.last_audio_timestamp_ns,
    };
    let api = api()?;
    unsafe {
        (api.send_audio)(output.native_handle as *mut c_void, &native_audio);
    }
    Ok(peak)
}

fn send_output_silence(output: &mut ProgramOutputSession) -> Result<f32, String> {
    let samples_per_channel =
        (48_000_u64 * output.frame_rate_d as u64).div_ceil(output.frame_rate_n as u64) as usize;
    let silence = vec![0.0_f32; samples_per_channel * 2];
    send_output_audio(output, &silence, 0.0, true)
}

fn mix_audio_frames(
    outgoing: Option<&(FrameSelection<NdiAudioFrame>, AudioControl)>,
    incoming: Option<&(FrameSelection<NdiAudioFrame>, AudioControl)>,
    progress: f64,
) -> Vec<f32> {
    let outgoing_samples = outgoing.map_or(0, |(selection, _)| selection.frame.samples.len());
    let incoming_samples = incoming.map_or(0, |(selection, _)| selection.frame.samples.len());
    let sample_count = outgoing_samples.max(incoming_samples);
    let progress = progress.clamp(0.0, 1.0) as f32;
    let outgoing_weight = 1.0 - progress;
    let mut output = vec![0.0_f32; sample_count];
    for index in (0..sample_count).step_by(2) {
        for channel in 0..2 {
            let sample_index = index + channel;
            let outgoing_value = outgoing.map_or(0.0, |(frame, control)| {
                if control.muted || sample_index >= frame.frame.samples.len() {
                    0.0
                } else {
                    frame.frame.samples[sample_index] * control.gain
                }
            });
            let incoming_value = incoming.map_or(0.0, |(frame, control)| {
                if control.muted || sample_index >= frame.frame.samples.len() {
                    0.0
                } else {
                    frame.frame.samples[sample_index] * control.gain
                }
            });
            output[sample_index] =
                (outgoing_value * outgoing_weight + incoming_value * progress).clamp(-1.0, 1.0);
        }
    }
    output
}

pub(crate) fn send_program_output_frame(
    handle: u64,
    audio_handle: Option<u64>,
    audio_follows_video: bool,
    target: Instant,
    fade_black_amount: f64,
) -> Result<Option<crate::api::ndi::NdiProgramOutputStatus>, String> {
    let mut output_guard = program_output()
        .lock()
        .map_err(|_| "Program output state is poisoned".to_string())?;
    let output = output_guard
        .as_mut()
        .ok_or_else(|| "Program output sender is not running".to_string())?;
    let selected_audio_handle = if audio_follows_video {
        Some(handle)
    } else {
        audio_handle
    };
    let audio_selection = selected_audio_handle
        .map(|audio_handle| program_audio_selection(audio_handle, target))
        .transpose()?
        .flatten();
    let audio_selection = audio_selection
        .filter(|(selection, _)| output_frame_age_ms(selection.captured_at) <= 2_000);
    let audio_peak = match audio_selection.as_ref() {
        Some((selection, control)) => send_output_audio(
            output,
            &selection.frame.samples,
            control.gain,
            control.muted,
        )?,
        None => send_output_silence(output)?,
    };
    let Some(selection) = program_selection(handle, target)? else {
        send_output_black(output)?;
        return Ok(Some(output_status(
            output, 0, 0, false, false, false, true, 0, true, audio_peak,
        )));
    };
    let age_ms = output_frame_age_ms(selection.captured_at);
    if age_ms > VIDEO_SIGNAL_LOST_AFTER.as_millis() as u64 {
        send_output_black(output)?;
        return Ok(Some(output_status(
            output,
            selection.frame_number,
            age_ms,
            selection.disposition == FrameDisposition::Repeated,
            selection.disposition == FrameDisposition::Early,
            false,
            true,
            selection.dropped_frames,
            true,
            audio_peak,
        )));
    }
    let source_frame = &selection.frame;
    let scaled_frame;
    let frame = if source_frame.width == output.width && source_frame.height == output.height {
        source_frame
    } else {
        scaled_frame =
            crate::video_compositor::scale_bgra_to_fit(source_frame, output.width, output.height)?;
        &scaled_frame
    };
    let faded_frame;
    let frame = if fade_black_amount > 0.0 {
        faded_frame = crate::video_compositor::fade_bgra_to_black(frame, fade_black_amount as f32)?;
        &faded_frame
    } else {
        frame
    };
    let timestamp_ns = next_output_timestamp_ns(&mut output.last_video_timestamp_ns)?;
    send_output_pixels(output, &frame.data, timestamp_ns)?;
    output.frames_sent = output.frames_sent.saturating_add(1);
    let repeated = selection.disposition == FrameDisposition::Repeated;
    Ok(Some(output_status(
        output,
        selection.frame_number,
        age_ms,
        repeated,
        selection.disposition == FrameDisposition::Early,
        repeated,
        false,
        selection.dropped_frames,
        true,
        audio_peak,
    )))
}

pub(crate) fn send_program_transition_frame(
    outgoing_handle: u64,
    incoming_handle: u64,
    audio_handle: Option<u64>,
    audio_follows_video: bool,
    target: Instant,
    mix_progress: f64,
) -> Result<Option<crate::api::ndi::NdiProgramOutputStatus>, String> {
    let mut output_guard = program_output()
        .lock()
        .map_err(|_| "Program output state is poisoned".to_string())?;
    let output = output_guard
        .as_mut()
        .ok_or_else(|| "Program output sender is not running".to_string())?;
    let audio_peak = if audio_follows_video {
        let outgoing_audio = program_audio_selection(outgoing_handle, target)?
            .filter(|(selection, _)| output_frame_age_ms(selection.captured_at) <= 2_000);
        let incoming_audio = program_audio_selection(incoming_handle, target)?
            .filter(|(selection, _)| output_frame_age_ms(selection.captured_at) <= 2_000);
        let mixed_audio = mix_audio_frames(
            outgoing_audio.as_ref(),
            incoming_audio.as_ref(),
            mix_progress,
        );
        if mixed_audio.is_empty() {
            send_output_silence(output)?
        } else {
            send_output_audio(output, &mixed_audio, 1.0, false)?
        }
    } else {
        let audio_selection = audio_handle
            .map(|handle| program_audio_selection(handle, target))
            .transpose()?
            .flatten()
            .filter(|(selection, _)| output_frame_age_ms(selection.captured_at) <= 2_000);
        match audio_selection {
            Some((selection, control)) => send_output_audio(
                output,
                &selection.frame.samples,
                control.gain,
                control.muted,
            )?,
            None => send_output_silence(output)?,
        }
    };
    let outgoing = program_selection(outgoing_handle, target)?;
    let incoming = program_selection(incoming_handle, target)?;
    let outgoing_age = outgoing
        .as_ref()
        .map(|frame| output_frame_age_ms(frame.captured_at));
    let incoming_age = incoming
        .as_ref()
        .map(|frame| output_frame_age_ms(frame.captured_at));
    let signal_limit_ms = VIDEO_SIGNAL_LOST_AFTER.as_millis() as u64;
    let outgoing_live = outgoing_age.is_some_and(|age| age <= signal_limit_ms);
    let incoming_live = incoming_age.is_some_and(|age| age <= signal_limit_ms);

    if !outgoing_live || !incoming_live {
        let fallback = if incoming_live {
            incoming.as_ref()
        } else if outgoing_live {
            outgoing.as_ref()
        } else {
            None
        };
        if let Some(selection) = fallback {
            let source_frame = &selection.frame;
            let scaled_frame;
            let frame =
                if source_frame.width == output.width && source_frame.height == output.height {
                    source_frame
                } else {
                    scaled_frame = crate::video_compositor::scale_bgra_to_fit(
                        source_frame,
                        output.width,
                        output.height,
                    )?;
                    &scaled_frame
                };
            let timestamp_ns = next_output_timestamp_ns(&mut output.last_video_timestamp_ns)?;
            send_output_pixels(output, &frame.data, timestamp_ns)?;
            output.frames_sent = output.frames_sent.saturating_add(1);
            return Ok(Some(output_status(
                output,
                selection.frame_number,
                output_frame_age_ms(selection.captured_at),
                selection.disposition == FrameDisposition::Repeated,
                selection.disposition == FrameDisposition::Early,
                selection.disposition == FrameDisposition::Repeated,
                true,
                selection.dropped_frames,
                true,
                audio_peak,
            )));
        }

        send_output_black(output)?;
        let frame_number = incoming
            .as_ref()
            .or(outgoing.as_ref())
            .map_or(0, |selection| selection.frame_number);
        let frame_age = outgoing_age.unwrap_or(0).max(incoming_age.unwrap_or(0));
        return Ok(Some(output_status(
            output,
            frame_number,
            frame_age,
            false,
            false,
            false,
            true,
            outgoing
                .as_ref()
                .map_or(0, |selection| selection.dropped_frames)
                .saturating_add(
                    incoming
                        .as_ref()
                        .map_or(0, |selection| selection.dropped_frames),
                ),
            true,
            audio_peak,
        )));
    }

    let outgoing = outgoing.expect("live outgoing selection is present");
    let incoming = incoming.expect("live incoming selection is present");
    let outgoing_scaled;
    let outgoing_frame =
        if outgoing.frame.width == output.width && outgoing.frame.height == output.height {
            &outgoing.frame
        } else {
            outgoing_scaled = crate::video_compositor::scale_bgra_to_fit(
                &outgoing.frame,
                output.width,
                output.height,
            )?;
            &outgoing_scaled
        };
    let incoming_scaled;
    let incoming_frame =
        if incoming.frame.width == output.width && incoming.frame.height == output.height {
            &incoming.frame
        } else {
            incoming_scaled = crate::video_compositor::scale_bgra_to_fit(
                &incoming.frame,
                output.width,
                output.height,
            )?;
            &incoming_scaled
        };
    let composited = crate::video_compositor::dissolve_bgra(
        outgoing_frame,
        incoming_frame,
        mix_progress.clamp(0.0, 1.0) as f32,
    )?;
    let timestamp_ns = next_output_timestamp_ns(&mut output.last_video_timestamp_ns)?;
    send_output_pixels(output, &composited.data, timestamp_ns)?;
    output.frames_sent = output.frames_sent.saturating_add(1);
    Ok(Some(output_status(
        output,
        incoming.frame_number,
        outgoing_age.unwrap_or(0).max(incoming_age.unwrap_or(0)),
        outgoing.disposition == FrameDisposition::Repeated
            || incoming.disposition == FrameDisposition::Repeated,
        outgoing.disposition == FrameDisposition::Early
            || incoming.disposition == FrameDisposition::Early,
        outgoing.disposition == FrameDisposition::Repeated
            || incoming.disposition == FrameDisposition::Repeated,
        false,
        outgoing
            .dropped_frames
            .saturating_add(incoming.dropped_frames),
        true,
        audio_peak,
    )))
}
