use std::collections::HashMap;
use std::sync::RwLock;
use std::sync::atomic::AtomicU64;
use std::time::{SystemTime, UNIX_EPOCH};

use crate::api::ndi::NdiReceiveStatus;
use crate::program_clock::TimestampedFrameBuffer;

use super::*;

const MIN_CAPTURE_UNIX_NS: i64 = 946_684_800_000_000_000; // 2000-01-01
const MAX_CAPTURE_UNIX_NS: i64 = 4_102_444_800_000_000_000; // 2100-01-01
const MAX_CAPTURE_CLOCK_DELTA_NS: i128 = 60_000_000_000;

static NEXT_HANDLE: AtomicU64 = AtomicU64::new(1);
static RECEIVERS: OnceLock<Mutex<HashMap<u64, Arc<ReceiverSession>>>> = OnceLock::new();

fn capture_timestamp_ns(timestamp_ns: i64, timecode_100ns: i64) -> Option<i64> {
    let now_ns = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .ok()?
        .as_nanos() as i128;
    [
        Some(timestamp_ns),
        timecode_100ns
            .checked_mul(100)
            .filter(|_| timecode_100ns != i64::MAX),
    ]
    .into_iter()
    .flatten()
    .find(|candidate| {
        *candidate >= MIN_CAPTURE_UNIX_NS
            && *candidate <= MAX_CAPTURE_UNIX_NS
            && (i128::from(*candidate) - now_ns).abs() <= MAX_CAPTURE_CLOCK_DELTA_NS
    })
}

fn capture_instant(timestamp_ns: i64) -> Option<Instant> {
    let now_instant = Instant::now();
    let now_system_ns = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .ok()?
        .as_nanos() as i128;
    let delta_ns = i128::from(timestamp_ns) - now_system_ns;
    let delta_ns = u64::try_from(delta_ns.unsigned_abs()).ok()?;
    let delta = Duration::from_nanos(delta_ns);
    if timestamp_ns as i128 >= now_system_ns {
        now_instant.checked_add(delta)
    } else {
        now_instant.checked_sub(delta)
    }
}

pub(super) struct ReceiverSession {
    pub(super) stop: Arc<AtomicBool>,
    pub(super) frame_buffer: Arc<Mutex<TimestampedFrameBuffer<NdiVideoFrame>>>,
    pub(super) audio_buffer: Arc<Mutex<TimestampedFrameBuffer<NdiAudioFrame>>>,
    pub(super) audio_control: Arc<RwLock<AudioControl>>,
    pub(super) status: Arc<RwLock<NdiReceiveStatus>>,
    pub(super) worker: Mutex<Option<JoinHandle<()>>>,
}

#[derive(Clone, Debug)]
pub(super) struct NdiAudioFrame {
    pub(super) samples: Vec<f32>,
    pub(super) peak: f32,
}

#[derive(Clone, Copy, Debug)]
pub(super) struct AudioControl {
    pub(super) gain: f32,
    pub(super) muted: bool,
    pub(super) delay_ms: i32,
}

pub(super) fn receivers() -> &'static Mutex<HashMap<u64, Arc<ReceiverSession>>> {
    RECEIVERS.get_or_init(|| Mutex::new(HashMap::new()))
}

pub(crate) fn start_receive(source_name: String) -> Result<u64, String> {
    start_receive_with_url(source_name, None)
}

pub(super) fn start_receive_with_url(
    source_name: String,
    source_url: Option<String>,
) -> Result<u64, String> {
    let api = api()?;
    let source_name_c = CString::new(source_name.clone())
        .map_err(|_| "NDI source name contains a NUL byte".to_string())?;
    let source_url_c = source_url
        .map(CString::new)
        .transpose()
        .map_err(|_| "NDI source URL contains a NUL byte".to_string())?;
    let receiver_name = CString::new("Zynko Hub Receiver").expect("static receiver name");
    let settings = RecvCreateV3 {
        source: NativeSource {
            ndi_name: source_name_c.as_ptr(),
            url_address: source_url_c
                .as_ref()
                .map_or(std::ptr::null(), |url| url.as_ptr()),
        },
        color_format: RECV_COLOR_FORMAT_BGRX_BGRA,
        bandwidth: RECV_BANDWIDTH_HIGHEST,
        allow_video_fields: false,
        receiver_name: receiver_name.as_ptr(),
    };
    let native = unsafe { (api.recv_create)(&settings) };
    if native.is_null() {
        return Err(format!("NDI could not create a receiver for {source_name}"));
    }

    let handle = NEXT_HANDLE.fetch_add(1, Ordering::Relaxed);
    let stop = Arc::new(AtomicBool::new(false));
    let frame_buffer = Arc::new(Mutex::new(TimestampedFrameBuffer::new(
        FRAME_BUFFER_MAX_FRAMES,
        FRAME_BUFFER_MAX_BYTES,
    )));
    let audio_buffer = Arc::new(Mutex::new(TimestampedFrameBuffer::new(
        FRAME_BUFFER_MAX_FRAMES,
        MAX_AUDIO_FRAME_BYTES,
    )));
    let audio_control = Arc::new(RwLock::new(AudioControl {
        gain: 1.0,
        muted: false,
        delay_ms: 0,
    }));
    let status = Arc::new(RwLock::new(NdiReceiveStatus {
        source_name: source_name.clone(),
        connected: false,
        width: 0,
        height: 0,
        frame_rate_n: 0,
        frame_rate_d: 1,
        frames_received: 0,
        last_error: None,
        audio_connected: false,
        audio_peak: 0.0,
        audio_frames_received: 0,
        audio_sample_rate: 0,
        audio_channels: 0,
    }));
    let worker_stop = Arc::clone(&stop);
    let worker_frame_buffer = Arc::clone(&frame_buffer);
    let worker_audio_buffer = Arc::clone(&audio_buffer);
    let worker_status = Arc::clone(&status);
    let native_handle = native as usize;
    let api_ref = api;
    let worker = thread::Builder::new()
        .name(format!("ndi-recv-{handle}"))
        .spawn(move || {
            receive_loop(
                api_ref,
                native_handle,
                worker_stop,
                worker_frame_buffer,
                worker_audio_buffer,
                worker_status,
            )
        })
        .map_err(|error| {
            unsafe {
                (api.recv_destroy)(native);
            }
            format!("Unable to start NDI receiver thread: {error}")
        })?;
    let session = Arc::new(ReceiverSession {
        stop,
        frame_buffer,
        audio_buffer,
        audio_control,
        status,
        worker: Mutex::new(Some(worker)),
    });
    receivers()
        .lock()
        .map_err(|_| "NDI receiver registry is poisoned".to_string())?
        .insert(handle, session);
    Ok(handle)
}

fn receive_loop(
    api: &'static NdiApi,
    native_handle: usize,
    stop: Arc<AtomicBool>,
    frame_buffer: Arc<Mutex<TimestampedFrameBuffer<NdiVideoFrame>>>,
    audio_buffer: Arc<Mutex<TimestampedFrameBuffer<NdiAudioFrame>>>,
    status: Arc<RwLock<NdiReceiveStatus>>,
) {
    let receiver = native_handle as *mut c_void;
    let mut frame_number = 0_u64;
    let mut audio_frame_number = 0_u64;
    let mut last_frame_at = Instant::now();
    let mut last_audio_at = Instant::now();
    while !stop.load(Ordering::Relaxed) {
        let mut native_frame: NativeVideoFrameV2 = unsafe { std::mem::zeroed() };
        let mut native_audio: NativeAudioFrameV2 = unsafe { std::mem::zeroed() };
        let frame_type = unsafe {
            (api.recv_capture)(
                receiver,
                &mut native_frame,
                &mut native_audio,
                std::ptr::null_mut(),
                100,
            )
        };
        match frame_type {
            FRAME_TYPE_VIDEO => {
                let captured_at =
                    capture_timestamp_ns(native_frame.timestamp, native_frame.timecode)
                        .and_then(capture_instant)
                        .unwrap_or_else(Instant::now);
                let received_at = Instant::now();
                let copied = copy_video_frame(&native_frame);
                unsafe {
                    (api.recv_free_video)(receiver, &native_frame);
                }
                match copied {
                    Ok(mut video) => {
                        frame_number += 1;
                        video.frame_number = frame_number;
                        let width = video.width;
                        let height = video.height;
                        let frame_rate_n = video.frame_rate_n;
                        let frame_rate_d = video.frame_rate_d;
                        let frame_bytes = video.data.len();
                        last_frame_at = received_at;
                        if let Ok(mut frames) = frame_buffer.lock() {
                            frames.push(frame_number, captured_at, frame_bytes, video);
                        }
                        if let Ok(mut state) = status.write() {
                            state.connected = true;
                            state.width = width;
                            state.height = height;
                            state.frame_rate_n = frame_rate_n;
                            state.frame_rate_d = frame_rate_d;
                            state.frames_received = frame_number;
                            state.last_error = None;
                            if last_audio_at.elapsed() > Duration::from_secs(2) {
                                state.audio_connected = false;
                                state.audio_peak = 0.0;
                            }
                        }
                    }
                    Err(error) => {
                        if let Ok(mut state) = status.write() {
                            state.last_error = Some(error);
                        }
                    }
                }
            }
            FRAME_TYPE_AUDIO => {
                let captured_at =
                    capture_timestamp_ns(native_audio.timestamp, native_audio.timecode)
                        .and_then(capture_instant)
                        .unwrap_or_else(Instant::now);
                let received_at = Instant::now();
                let copied = copy_audio_frame(&native_audio);
                unsafe {
                    (api.recv_free_audio)(receiver, &native_audio);
                }
                match copied {
                    Ok(audio) => {
                        audio_frame_number += 1;
                        let sample_bytes = audio.samples.len() * std::mem::size_of::<f32>();
                        let peak = audio.peak;
                        last_audio_at = received_at;
                        if let Ok(mut frames) = audio_buffer.lock() {
                            frames.push(audio_frame_number, captured_at, sample_bytes, audio);
                        }
                        if let Ok(mut state) = status.write() {
                            state.audio_connected = true;
                            state.audio_peak = peak;
                            state.audio_frames_received = audio_frame_number;
                            state.audio_sample_rate = 48_000;
                            state.audio_channels = 2;
                            state.last_error = None;
                        }
                    }
                    Err(error) => {
                        if let Ok(mut state) = status.write() {
                            state.last_error = Some(error);
                        }
                    }
                }
            }
            FRAME_TYPE_ERROR => {
                if let Ok(mut state) = status.write() {
                    state.connected = false;
                    state.audio_connected = false;
                    state.audio_peak = 0.0;
                    state.last_error = Some("NDI receiver reported a connection error".to_string());
                }
            }
            FRAME_TYPE_NONE => {}
            _ => {}
        }
        if last_frame_at.elapsed() > VIDEO_SIGNAL_LOST_AFTER
            && let Ok(mut state) = status.write()
        {
            state.connected = false;
            if last_audio_at.elapsed() > Duration::from_secs(2) {
                state.audio_connected = false;
                state.audio_peak = 0.0;
            }
        }
    }
    unsafe {
        (api.recv_destroy)(receiver);
    }
}

fn copy_video_frame(frame: &NativeVideoFrameV2) -> Result<NdiVideoFrame, String> {
    if frame.xres <= 0 || frame.yres <= 0 || frame.data.is_null() {
        return Err("NDI returned an empty video frame".to_string());
    }
    if frame.four_cc != FOURCC_BGRX && frame.four_cc != FOURCC_BGRA {
        return Err(format!(
            "Unsupported NDI pixel format FourCC 0x{:08x}",
            frame.four_cc as u32
        ));
    }
    let width = frame.xres as usize;
    let height = frame.yres as usize;
    let row_bytes = width
        .checked_mul(4)
        .ok_or("NDI frame dimensions overflow")?;
    let stride = if frame.line_stride_in_bytes > 0 {
        frame.line_stride_in_bytes as usize
    } else {
        row_bytes
    };
    if stride < row_bytes {
        return Err("NDI frame stride is smaller than its pixel row".to_string());
    }
    let total = row_bytes
        .checked_mul(height)
        .ok_or("NDI frame dimensions overflow")?;
    if total > MAX_FRAME_BYTES {
        return Err(format!("NDI frame is too large ({total} bytes)"));
    }
    let mut data = vec![0_u8; total];
    for row in 0..height {
        let source = unsafe { std::slice::from_raw_parts(frame.data.add(row * stride), row_bytes) };
        let destination = &mut data[row * row_bytes..(row + 1) * row_bytes];
        destination.copy_from_slice(source);
    }
    if frame.four_cc == FOURCC_BGRX {
        for pixel in data.chunks_exact_mut(4) {
            pixel[3] = 255;
        }
    }
    Ok(NdiVideoFrame {
        width: width as u32,
        height: height as u32,
        frame_rate_n: frame.frame_rate_n,
        frame_rate_d: frame.frame_rate_d.max(1),
        frame_number: 0,
        data,
    })
}

fn copy_audio_frame(frame: &NativeAudioFrameV2) -> Result<NdiAudioFrame, String> {
    if frame.sample_rate <= 0 || frame.no_channels <= 0 || frame.no_samples <= 0 {
        return Err("NDI returned an empty audio frame".to_string());
    }
    if frame.data.is_null() {
        return Err("NDI returned a null audio buffer".to_string());
    }
    let input_rate = frame.sample_rate as usize;
    let channels = frame.no_channels as usize;
    let input_count = frame.no_samples as usize;
    let input_bytes = input_count
        .checked_mul(channels)
        .and_then(|samples| samples.checked_mul(std::mem::size_of::<f32>()))
        .ok_or_else(|| "NDI audio dimensions overflow".to_string())?;
    if input_bytes > MAX_AUDIO_FRAME_BYTES {
        return Err("NDI audio frame is too large".to_string());
    }
    let row_bytes = input_count
        .checked_mul(std::mem::size_of::<f32>())
        .ok_or_else(|| "NDI audio dimensions overflow".to_string())?;
    let channel_stride = if frame.channel_stride_in_bytes > 0 {
        frame.channel_stride_in_bytes as usize
    } else {
        row_bytes
    };
    if channel_stride < row_bytes || channel_stride % std::mem::size_of::<f32>() != 0 {
        return Err("NDI audio channel stride is invalid".to_string());
    }
    let source_bytes = channel_stride
        .checked_mul(channels)
        .ok_or_else(|| "NDI audio dimensions overflow".to_string())?;
    if source_bytes > MAX_AUDIO_FRAME_BYTES {
        return Err("NDI audio frame is too large".to_string());
    }
    let output_count = (input_count as u64)
        .saturating_mul(48_000)
        .saturating_add((input_rate / 2) as u64)
        .checked_div(input_rate as u64)
        .ok_or_else(|| "NDI audio sample rate is invalid".to_string())?
        .max(1) as usize;
    let output_bytes = output_count
        .checked_mul(2)
        .and_then(|samples| samples.checked_mul(std::mem::size_of::<f32>()))
        .ok_or_else(|| "NDI resampled audio size overflow".to_string())?;
    if output_bytes > MAX_AUDIO_FRAME_BYTES {
        return Err("Resampled NDI audio frame is too large".to_string());
    }
    let channel_stride_samples = channel_stride / std::mem::size_of::<f32>();
    let mut samples = Vec::with_capacity(output_count * 2);
    let mut peak = 0.0_f32;
    for output_index in 0..output_count {
        let input_position = output_index as f64 * input_rate as f64 / 48_000.0;
        let left_index = (input_position.floor() as usize).min(input_count - 1);
        let right_index = (left_index + 1).min(input_count - 1);
        let fraction = (input_position - left_index as f64) as f32;
        for channel in 0..2 {
            let input_channel = if channels == 1 {
                0
            } else {
                channel.min(channels - 1)
            };
            let channel_offset = input_channel * channel_stride_samples;
            let left = unsafe { *frame.data.add(channel_offset + left_index) };
            let right = unsafe { *frame.data.add(channel_offset + right_index) };
            let sample = if left.is_finite() && right.is_finite() {
                left + (right - left) * fraction
            } else {
                0.0
            };
            peak = peak.max(sample.abs());
            samples.push(sample);
        }
    }
    Ok(NdiAudioFrame { samples, peak })
}

pub(crate) fn stop_receive(handle: u64) -> Result<(), String> {
    let session = receivers()
        .lock()
        .map_err(|_| "NDI receiver registry is poisoned".to_string())?
        .remove(&handle)
        .ok_or_else(|| "unknown NDI receiver handle".to_string())?;
    session.stop.store(true, Ordering::Relaxed);
    if let Ok(mut worker) = session.worker.lock()
        && let Some(worker) = worker.take()
    {
        let _ = worker.join();
    }
    Ok(())
}

pub(crate) fn receive_status(handle: u64) -> Result<NdiReceiveStatus, String> {
    let session = receivers()
        .lock()
        .map_err(|_| "NDI receiver registry is poisoned".to_string())?
        .get(&handle)
        .cloned()
        .ok_or_else(|| "unknown NDI receiver handle".to_string())?;
    session
        .status
        .read()
        .map(|status| status.clone())
        .map_err(|_| "NDI receiver status is poisoned".to_string())
}

pub(crate) fn set_audio_control(
    handle: u64,
    gain: f32,
    muted: bool,
    delay_ms: i32,
) -> Result<(), String> {
    if !gain.is_finite() || !(0.0..=2.0).contains(&gain) {
        return Err("NDI input audio gain must be between 0 and 2".to_string());
    }
    if !(-500..=500).contains(&delay_ms) {
        return Err("NDI input audio delay must be between -500 and 500 ms".to_string());
    }
    let session = receivers()
        .lock()
        .map_err(|_| "NDI receiver registry is poisoned".to_string())?
        .get(&handle)
        .cloned()
        .ok_or_else(|| "unknown NDI receiver handle".to_string())?;
    *session
        .audio_control
        .write()
        .map_err(|_| "NDI input audio control is poisoned".to_string())? = AudioControl {
        gain,
        muted,
        delay_ms,
    };
    Ok(())
}

pub(crate) fn latest_frame(handle: u64) -> Result<Option<NdiVideoFrame>, String> {
    let session = receivers()
        .lock()
        .map_err(|_| "NDI receiver registry is poisoned".to_string())?
        .get(&handle)
        .cloned()
        .ok_or_else(|| "unknown NDI receiver handle".to_string())?;
    session
        .frame_buffer
        .lock()
        .map(|frames| frames.latest().map(|frame| (*frame).clone()))
        .map_err(|_| "NDI frame buffer is poisoned".to_string())
}

pub(crate) fn program_frame(
    handle: u64,
    target: Instant,
) -> Result<Option<crate::api::ndi::NdiProgramFrame>, String> {
    Ok(program_selection(handle, target)?.map(|selection| {
        let frame = &selection.frame;
        crate::api::ndi::NdiProgramFrame {
            frame_number: selection.frame_number,
            frame_age_ms: Instant::now()
                .saturating_duration_since(selection.captured_at)
                .as_millis()
                .min(u128::from(u64::MAX)) as u64,
            width: frame.width,
            height: frame.height,
            frame_rate_n: frame.frame_rate_n,
            frame_rate_d: frame.frame_rate_d,
            repeated: selection.disposition == FrameDisposition::Repeated,
            early: selection.disposition == FrameDisposition::Early,
            dropped_frames: selection.dropped_frames,
        }
    }))
}

pub(super) fn program_selection(
    handle: u64,
    target: Instant,
) -> Result<Option<FrameSelection<NdiVideoFrame>>, String> {
    let session = receivers()
        .lock()
        .map_err(|_| "NDI receiver registry is poisoned".to_string())?
        .get(&handle)
        .cloned()
        .ok_or_else(|| "unknown NDI receiver handle".to_string())?;
    let selection = session
        .frame_buffer
        .lock()
        .map_err(|_| "NDI frame buffer is poisoned".to_string())?
        .select_at(target);
    Ok(selection)
}
