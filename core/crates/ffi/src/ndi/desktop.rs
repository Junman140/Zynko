use std::ffi::CString;
#[cfg(target_os = "linux")]
use std::io::Write;
#[cfg(target_os = "linux")]
use std::process::{Child, Command, Stdio};
#[cfg(target_os = "linux")]
use std::sync::Condvar;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use crate::api::ndi::NdiVideoFrame;
use crate::program_clock::{FrameDisposition, FrameSelection};

#[path = "desktop/output.rs"]
mod output;
#[path = "desktop/receive.rs"]
mod receive;
#[path = "desktop/sdk.rs"]
mod sdk;
#[path = "desktop/thumbnail.rs"]
mod thumbnail;

#[cfg(test)]
use receive::start_receive_with_url;
use receive::{AudioControl, NdiAudioFrame, program_selection, receivers};
pub(crate) use receive::{
    latest_frame, program_frame, receive_status, set_audio_control, start_receive, stop_receive,
};
#[cfg(test)]
pub(crate) use thumbnail::resize_frame;

use sdk::api;
#[cfg(test)]
use sdk::read_c_string;
pub(crate) use sdk::{list_sources, sdk_error};
pub(crate) use thumbnail::latest_thumbnail;

pub(crate) use output::{
    send_program_output_frame, send_program_transition_frame, start_program_output,
    stop_program_output,
};

use libc::{c_char, c_void};

const FRAME_TYPE_NONE: i32 = 0;
const FRAME_TYPE_VIDEO: i32 = 1;
const FRAME_TYPE_AUDIO: i32 = 2;
const FRAME_TYPE_ERROR: i32 = 4;
const RECV_COLOR_FORMAT_BGRX_BGRA: i32 = 0;
const RECV_BANDWIDTH_HIGHEST: i32 = 100;
const FOURCC_BGRX: i32 = 0x5852_4742u32 as i32;
const FOURCC_BGRA: i32 = 0x4152_4742;
const MAX_FRAME_BYTES: usize = 256 * 1024 * 1024;
const MAX_AUDIO_FRAME_BYTES: usize = 2 * 1024 * 1024;
const FRAME_BUFFER_MAX_FRAMES: usize = 4;
const FRAME_BUFFER_MAX_BYTES: usize = 40 * 1024 * 1024;
const VIDEO_SIGNAL_LOST_AFTER: Duration = Duration::from_millis(150);
#[cfg(target_os = "linux")]
const LOCAL_OUTPUT_URL: &str = "udp://127.0.0.1:5004";

#[repr(C)]
#[derive(Clone, Copy)]
struct NativeSource {
    ndi_name: *const c_char,
    url_address: *const c_char,
}

#[repr(C)]
struct FindCreate {
    show_local_sources: bool,
    groups: *const c_char,
    extra_ips: *const c_char,
}

#[repr(C)]
struct SendCreate {
    ndi_name: *const libc::c_char,
    groups: *const libc::c_char,
    clock_video: bool,
    clock_audio: bool,
}

#[repr(C)]
struct RecvCreateV3 {
    source: NativeSource,
    color_format: i32,
    bandwidth: i32,
    allow_video_fields: bool,
    receiver_name: *const c_char,
}

#[repr(C)]
struct NativeVideoFrameV2 {
    xres: i32,
    yres: i32,
    four_cc: i32,
    frame_rate_n: i32,
    frame_rate_d: i32,
    picture_aspect_ratio: f32,
    frame_format_type: i32,
    timecode: i64,
    data: *mut u8,
    line_stride_in_bytes: i32,
    metadata: *const c_char,
    timestamp: i64,
}

#[repr(C)]
struct NativeAudioFrameV2 {
    sample_rate: i32,
    no_channels: i32,
    no_samples: i32,
    timecode: i64,
    data: *mut f32,
    channel_stride_in_bytes: i32,
    metadata: *const c_char,
    timestamp: i64,
}

type InitializeFn = unsafe extern "C" fn() -> bool;
type FindCreateFn = unsafe extern "C" fn(*const FindCreate) -> *mut c_void;
type FindDestroyFn = unsafe extern "C" fn(*mut c_void);
type FindWaitFn = unsafe extern "C" fn(*mut c_void, u32) -> bool;
type FindGetSourcesFn = unsafe extern "C" fn(*mut c_void, *mut u32) -> *const NativeSource;
type SendCreateFn = unsafe extern "C" fn(*const SendCreate) -> *mut c_void;
type SendDestroyFn = unsafe extern "C" fn(*mut c_void);
type SendVideoFn = unsafe extern "C" fn(*mut c_void, *const NativeVideoFrameV2);
type SendAudioFn = unsafe extern "C" fn(*mut c_void, *const NativeAudioFrameV2);
type SendGetSourceNameFn = unsafe extern "C" fn(*mut c_void) -> *const NativeSource;
type RecvCreateFn = unsafe extern "C" fn(*const RecvCreateV3) -> *mut c_void;
type RecvDestroyFn = unsafe extern "C" fn(*mut c_void);
type RecvCaptureFn = unsafe extern "C" fn(
    *mut c_void,
    *mut NativeVideoFrameV2,
    *mut NativeAudioFrameV2,
    *mut c_void,
    u32,
) -> i32;
type RecvFreeVideoFn = unsafe extern "C" fn(*mut c_void, *const NativeVideoFrameV2);
type RecvFreeAudioFn = unsafe extern "C" fn(*mut c_void, *const NativeAudioFrameV2);

#[allow(dead_code)]
struct NdiApi {
    _library: sdk::DynamicLibrary,
    find_create: FindCreateFn,
    find_destroy: FindDestroyFn,
    find_wait: FindWaitFn,
    find_get_sources: FindGetSourcesFn,
    send_create: SendCreateFn,
    send_destroy: SendDestroyFn,
    send_video: SendVideoFn,
    send_audio: SendAudioFn,
    send_get_source_name: SendGetSourceNameFn,
    recv_create: RecvCreateFn,
    recv_destroy: RecvDestroyFn,
    recv_capture: RecvCaptureFn,
    recv_free_video: RecvFreeVideoFn,
    recv_free_audio: RecvFreeAudioFn,
}

unsafe impl Send for NdiApi {}
unsafe impl Sync for NdiApi {}

static PROGRAM_OUTPUT: OnceLock<Mutex<Option<ProgramOutputSession>>> = OnceLock::new();

struct ProgramOutputSession {
    native_handle: usize,
    source_name: String,
    width: u32,
    height: u32,
    row_stride: i32,
    frame_rate_n: i32,
    frame_rate_d: i32,
    frames_sent: u64,
    black_data: Vec<u8>,
    localhost_output: LocalhostOutput,
    master_gain: f32,
    master_muted: bool,
    last_video_timestamp_ns: i64,
    last_audio_timestamp_ns: i64,
}

/// Linux's developer monitor uses a one-frame replaceable queue for encoding.
/// If encoding falls behind, the pending frame is replaced with the newest
/// frame so latency cannot grow without bound.
#[cfg(target_os = "linux")]
struct LocalhostOutput {
    pending: Arc<(Mutex<Option<Vec<u8>>>, Condvar)>,
    stop: Arc<AtomicBool>,
    child: Child,
    worker: Option<JoinHandle<()>>,
}

#[cfg(target_os = "linux")]
impl LocalhostOutput {
    fn start(
        width: u32,
        height: u32,
        frame_rate_n: u32,
        frame_rate_d: u32,
    ) -> Result<Self, String> {
        let mut child = Command::new("ffmpeg")
            .args([
                "-hide_banner",
                "-loglevel",
                "error",
                "-fflags",
                "nobuffer",
                "-flags",
                "low_delay",
                "-f",
                "rawvideo",
                "-pixel_format",
                "bgra",
                "-video_size",
                &format!("{width}x{height}"),
                "-framerate",
                &format!("{frame_rate_n}/{frame_rate_d}"),
                "-i",
                "pipe:0",
                "-an",
                "-c:v",
                "libx264",
                "-preset",
                "ultrafast",
                "-tune",
                "zerolatency",
                "-bf",
                "0",
                "-g",
                &frame_rate_n.to_string(),
                "-keyint_min",
                &frame_rate_n.to_string(),
                "-sc_threshold",
                "0",
                "-pix_fmt",
                "yuv420p",
                "-b:v",
                "4M",
                "-maxrate",
                "4M",
                "-bufsize",
                "250k",
                "-muxdelay",
                "0",
                "-muxpreload",
                "0",
                "-flush_packets",
                "1",
                "-f",
                "mpegts",
                LOCAL_OUTPUT_URL,
            ])
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|error| format!("Unable to start localhost video output (ffmpeg): {error}"))?;
        let mut input = match child.stdin.take() {
            Some(input) => input,
            None => {
                let _ = child.kill();
                return Err("ffmpeg did not open its raw-video input".to_string());
            }
        };

        let pending = Arc::new((Mutex::<Option<Vec<u8>>>::new(None), Condvar::new()));
        let worker_pending = Arc::clone(&pending);
        let stop = Arc::new(AtomicBool::new(false));
        let worker_stop = Arc::clone(&stop);
        let worker = match thread::Builder::new()
            .name("zynko-local-output".to_string())
            .spawn(move || {
                loop {
                    let frame = {
                        let (slot, ready) = &*worker_pending;
                        let Ok(slot) = slot.lock() else { break };
                        let mut slot = match ready.wait_while(slot, |slot| {
                            slot.is_none() && !worker_stop.load(Ordering::Relaxed)
                        }) {
                            Ok(slot) => slot,
                            Err(_) => break,
                        };
                        if worker_stop.load(Ordering::Relaxed) {
                            break;
                        }
                        slot.take()
                    };
                    let Some(frame) = frame else { continue };
                    if input.write_all(&frame).is_err() {
                        worker_stop.store(true, Ordering::Relaxed);
                        break;
                    }
                }
            }) {
            Ok(worker) => worker,
            Err(error) => {
                let _ = child.kill();
                return Err(format!("Unable to start localhost output worker: {error}"));
            }
        };

        Ok(Self {
            pending,
            stop,
            child,
            worker: Some(worker),
        })
    }

    fn send_frame(&self, pixels: &[u8]) {
        if self.stop.load(Ordering::Relaxed) {
            return;
        }
        let (slot, ready) = &*self.pending;
        if let Ok(mut slot) = slot.lock() {
            *slot = Some(pixels.to_vec());
            ready.notify_one();
        }
    }
}

#[cfg(target_os = "linux")]
impl Drop for LocalhostOutput {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        self.pending.1.notify_all();
        let _ = self.child.kill();
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}

/// Shipping Windows/macOS hubs expose only the NDI sender. The localhost
/// FFmpeg monitor is intentionally limited to Linux development builds.
#[cfg(not(target_os = "linux"))]
struct LocalhostOutput;

#[cfg(not(target_os = "linux"))]
impl LocalhostOutput {
    fn start(
        _width: u32,
        _height: u32,
        _frame_rate_n: u32,
        _frame_rate_d: u32,
    ) -> Result<Self, String> {
        Ok(Self)
    }

    fn send_frame(&self, _pixels: &[u8]) {}
}

fn program_output() -> &'static Mutex<Option<ProgramOutputSession>> {
    PROGRAM_OUTPUT.get_or_init(|| Mutex::new(None))
}

pub(crate) fn set_program_output_audio(gain: f32, muted: bool) -> Result<(), String> {
    if !gain.is_finite() || !(0.0..=2.0).contains(&gain) {
        return Err("Program master audio gain must be between 0 and 2".to_string());
    }
    let mut output = program_output()
        .lock()
        .map_err(|_| "Program output state is poisoned".to_string())?;
    let output = output
        .as_mut()
        .ok_or_else(|| "Program output sender is not running".to_string())?;
    output.master_gain = gain;
    output.master_muted = muted;
    Ok(())
}

#[cfg(test)]
pub fn run_loopback_test() -> Result<(), String> {
    let api = api()?;
    let source_name = format!("Zynko loopback test {}", std::process::id());
    let source_name_c = CString::new(source_name.clone()).map_err(|error| error.to_string())?;
    let settings = SendCreate {
        ndi_name: source_name_c.as_ptr(),
        groups: std::ptr::null(),
        clock_video: true,
        clock_audio: false,
    };
    let sender = unsafe { (api.send_create)(&settings) };
    if sender.is_null() {
        return Err("could not create the loopback sender".to_string());
    }
    let discovered = list_sources(2_000)?
        .iter()
        .any(|source| source.name.contains(&source_name));
    if !discovered {
        unsafe {
            (api.send_destroy)(sender);
        }
        return Err("NDI finder did not discover the local test sender".to_string());
    }
    let native_source = unsafe { (api.send_get_source_name)(sender) };
    if native_source.is_null() {
        unsafe {
            (api.send_destroy)(sender);
        }
        return Err("could not read loopback sender address".to_string());
    }
    let native_source = unsafe { &*native_source };
    let name = read_c_string(native_source.ndi_name);
    let url = if native_source.url_address.is_null() {
        None
    } else {
        Some(read_c_string(native_source.url_address))
    };
    let receiver = match start_receive_with_url(name, url) {
        Ok(handle) => handle,
        Err(error) => {
            unsafe {
                (api.send_destroy)(sender);
            }
            return Err(error);
        }
    };

    const WIDTH: i32 = 64;
    const HEIGHT: i32 = 48;
    let mut pixels = vec![0_u8; WIDTH as usize * HEIGHT as usize * 4];
    for pixel in pixels.chunks_exact_mut(4) {
        pixel.copy_from_slice(&[0, 0, 255, 255]);
    }
    let frame = NativeVideoFrameV2 {
        xres: WIDTH,
        yres: HEIGHT,
        four_cc: FOURCC_BGRA,
        frame_rate_n: 30,
        frame_rate_d: 1,
        picture_aspect_ratio: WIDTH as f32 / HEIGHT as f32,
        frame_format_type: 1,
        timecode: i64::MAX,
        data: pixels.as_mut_ptr(),
        line_stride_in_bytes: WIDTH * 4,
        metadata: std::ptr::null(),
        timestamp: 0,
    };

    let deadline = Instant::now() + Duration::from_secs(8);
    let mut received = None;
    while Instant::now() < deadline {
        unsafe {
            (api.send_video)(sender, &frame);
        }
        received = latest_frame(receiver)?;
        if received.is_some() {
            break;
        }
        thread::sleep(Duration::from_millis(20));
    }
    let program_selection = program_frame(receiver, Instant::now())?
        .ok_or_else(|| "program selector did not return the loopback frame".to_string())?;
    let program_output_name = format!("Zynko Program loopback {}", std::process::id());
    start_program_output(
        program_output_name.clone(),
        WIDTH as u32,
        HEIGHT as u32,
        30,
        1,
    )?;
    let output_result: Result<
        (
            crate::api::ndi::NdiProgramOutputStatus,
            NdiVideoFrame,
            NdiVideoFrame,
        ),
        String,
    > = (|| {
        let first_send = send_program_output_frame(receiver, None, false, Instant::now(), 0.0)?
            .ok_or_else(|| "program sender had no input frame".to_string())?;
        let mix_send =
            send_program_transition_frame(receiver, receiver, None, false, Instant::now(), 0.5)?
                .ok_or_else(|| "program mixer had no input frame".to_string())?;
        if mix_send.frames_sent <= first_send.frames_sent {
            return Err("program mixer did not advance the output frame count".to_string());
        }
        let discovery_deadline = Instant::now() + Duration::from_secs(8);
        let mut output_source = None;
        while Instant::now() < discovery_deadline {
            unsafe {
                (api.send_video)(sender, &frame);
            }
            send_program_output_frame(receiver, None, false, Instant::now(), 0.0)?;
            output_source = list_sources(100)?
                .into_iter()
                .find(|source| source.name.contains(&program_output_name));
            if output_source.is_some() {
                break;
            }
            thread::sleep(Duration::from_millis(20));
        }
        let output_source = output_source.ok_or_else(|| {
            format!("NDI finder did not discover the program output {program_output_name}")
        })?;
        let output_receiver = start_receive_with_url(output_source.name, output_source.url)?;
        let output_deadline = Instant::now() + Duration::from_secs(8);
        let mut program_received = None;
        while Instant::now() < output_deadline {
            unsafe {
                (api.send_video)(sender, &frame);
            }
            send_program_output_frame(receiver, None, false, Instant::now(), 0.0)?;
            program_received = latest_frame(output_receiver)?;
            if program_received.is_some() {
                break;
            }
            thread::sleep(Duration::from_millis(20));
        }
        let baseline = program_received
            .clone()
            .ok_or_else(|| "NDI output receiver did not receive a program frame".to_string())?;
        send_program_output_frame(receiver, None, false, Instant::now(), 0.5)?;
        let fade_deadline = Instant::now() + Duration::from_secs(3);
        let mut faded_frame = None;
        while Instant::now() < fade_deadline {
            let candidate = latest_frame(output_receiver)?;
            if let Some(candidate) = candidate
                && candidate.frame_number > baseline.frame_number
                && candidate.data[2] < baseline.data[2].saturating_sub(30)
            {
                faded_frame = Some(candidate);
                break;
            }
            thread::sleep(Duration::from_millis(10));
        }
        let stop_receiver = stop_receive(output_receiver);
        stop_receiver?;
        let program_received = program_received
            .ok_or_else(|| "NDI output receiver did not receive a program frame".to_string())?;
        let faded_frame =
            faded_frame.ok_or_else(|| "NDI output did not fade toward black".to_string())?;
        Ok((first_send, program_received, faded_frame))
    })();
    let stop_output = stop_program_output();
    let (first_send, program_received, faded_frame) = output_result?;
    stop_output?;
    let status = receive_status(receiver)?;
    stop_receive(receiver)?;
    unsafe {
        (api.send_destroy)(sender);
    }

    let received = received.ok_or_else(|| "did not receive a loopback frame".to_string())?;
    if (received.width, received.height) != (WIDTH as u32, HEIGHT as u32) {
        return Err(format!(
            "unexpected frame size {}x{}",
            received.width, received.height
        ));
    }
    if status.frames_received == 0 {
        return Err("receiver did not count any received frames".to_string());
    }
    if program_selection.width != WIDTH as u32 || program_selection.height != HEIGHT as u32 {
        return Err(format!(
            "program selector returned unexpected frame size {}x{}",
            program_selection.width, program_selection.height
        ));
    }
    if program_selection.early {
        return Err("program selector marked a due loopback frame early".to_string());
    }
    if first_send.source_name != program_output_name || first_send.frames_sent == 0 {
        return Err("program output identity or frame count was incorrect".to_string());
    }
    if (program_received.width, program_received.height) != (WIDTH as u32, HEIGHT as u32) {
        return Err(format!(
            "unexpected program output frame size {}x{}",
            program_received.width, program_received.height
        ));
    }
    let program_pixel = &program_received.data[..4];
    if program_pixel[2] < 160 || program_pixel[0] > 100 || program_pixel[1] > 100 {
        return Err(format!("unexpected program output pixel {program_pixel:?}"));
    }
    if faded_frame.data[2] >= program_pixel[2] {
        return Err("fade output was not darker than the program frame".to_string());
    }
    let pixel = &received.data[..4];
    if pixel[2] < 160 || pixel[0] > 100 || pixel[1] > 100 {
        return Err(format!("unexpected decoded test pixel {pixel:?}"));
    }
    Ok(())
}
