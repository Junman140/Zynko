use std::collections::HashMap;
use std::ffi::{CStr, CString};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock, RwLock};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use crate::api::ndi::{NdiReceiveStatus, NdiSource, NdiVideoFrame};
use crate::program_clock::{FrameDisposition, FrameRate, FrameSelection, TimestampedFrameBuffer};

#[cfg(target_os = "linux")]
pub(crate) mod linux {
    use super::*;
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
    const FRAME_BUFFER_MAX_FRAMES: usize = 8;
    const FRAME_BUFFER_MAX_BYTES: usize = 48 * 1024 * 1024;
    const MIN_CAPTURE_UNIX_NS: i64 = 946_684_800_000_000_000; // 2000-01-01
    const MAX_CAPTURE_UNIX_NS: i64 = 4_102_444_800_000_000_000; // 2100-01-01
    const MAX_CAPTURE_CLOCK_DELTA_NS: i128 = 60_000_000_000;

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
        _library: *mut c_void,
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

    static API: OnceLock<Result<NdiApi, String>> = OnceLock::new();
    static NEXT_HANDLE: AtomicU64 = AtomicU64::new(1);
    static RECEIVERS: OnceLock<Mutex<HashMap<u64, Arc<ReceiverSession>>>> = OnceLock::new();
    static PROGRAM_OUTPUT: OnceLock<Mutex<Option<ProgramOutputSession>>> = OnceLock::new();

    struct ReceiverSession {
        stop: Arc<AtomicBool>,
        frame_buffer: Arc<Mutex<TimestampedFrameBuffer<NdiVideoFrame>>>,
        audio_buffer: Arc<Mutex<TimestampedFrameBuffer<NdiAudioFrame>>>,
        audio_control: Arc<RwLock<AudioControl>>,
        status: Arc<RwLock<NdiReceiveStatus>>,
        worker: Mutex<Option<JoinHandle<()>>>,
    }

    #[derive(Clone, Debug)]
    struct NdiAudioFrame {
        samples: Vec<f32>,
        peak: f32,
    }

    #[derive(Clone, Copy, Debug)]
    struct AudioControl {
        gain: f32,
        muted: bool,
        delay_ms: i32,
    }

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
        master_gain: f32,
        master_muted: bool,
        last_video_timestamp_ns: i64,
        last_audio_timestamp_ns: i64,
    }

    fn receivers() -> &'static Mutex<HashMap<u64, Arc<ReceiverSession>>> {
        RECEIVERS.get_or_init(|| Mutex::new(HashMap::new()))
    }

    fn program_output() -> &'static Mutex<Option<ProgramOutputSession>> {
        PROGRAM_OUTPUT.get_or_init(|| Mutex::new(None))
    }

    fn candidate_paths() -> Vec<PathBuf> {
        let mut paths = Vec::new();
        if let Some(path) = std::env::var_os("NDI_LIB_PATH") {
            paths.push(PathBuf::from(path));
        }
        if let Some(root) = std::env::var_os("NDI_SDK_ROOT") {
            let root = PathBuf::from(root);
            paths.push(root.join("lib/x86_64-linux-gnu/libndi.so"));
            paths.push(root.join("lib/i686-linux-gnu/libndi.so"));
            paths.push(root.join("lib/aarch64-rpi4-linux-gnueabi/libndi.so"));
        }
        let manifest = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
        paths.push(manifest.join(
            "../../../app/third_party/ndi/linux/NDI SDK for Linux/lib/x86_64-linux-gnu/libndi.so",
        ));
        paths.push(PathBuf::from("libndi.so"));
        paths
    }

    fn dl_error() -> String {
        unsafe {
            let error = libc::dlerror();
            if error.is_null() {
                "unknown dynamic loader error".to_string()
            } else {
                CStr::from_ptr(error).to_string_lossy().into_owned()
            }
        }
    }

    macro_rules! load_symbol {
        ($library:expr, $symbol:literal, $function_type:ty) => {{
            let symbol_name = concat!($symbol, "\0");
            let pointer = unsafe { libc::dlsym($library, symbol_name.as_ptr() as *const c_char) };
            if pointer.is_null() {
                return Err(format!("NDI symbol {} is missing: {}", $symbol, dl_error()));
            }
            unsafe { std::mem::transmute::<*mut c_void, $function_type>(pointer) }
        }};
    }

    fn api() -> Result<&'static NdiApi, String> {
        match API.get_or_init(load_api) {
            Ok(api) => Ok(api),
            Err(error) => Err(error.clone()),
        }
    }

    fn load_api() -> Result<NdiApi, String> {
        let mut last_error = None;
        for path in candidate_paths() {
            let path_string = path.to_string_lossy();
            let c_path = CString::new(path_string.as_bytes())
                .map_err(|_| "NDI library path contains a NUL byte".to_string())?;
            let library =
                unsafe { libc::dlopen(c_path.as_ptr(), libc::RTLD_NOW | libc::RTLD_LOCAL) };
            if library.is_null() {
                last_error = Some(format!("{}: {}", path.display(), dl_error()));
                continue;
            }

            let find_create = load_symbol!(library, "NDIlib_find_create_v2", FindCreateFn);
            let find_destroy = load_symbol!(library, "NDIlib_find_destroy", FindDestroyFn);
            let find_wait = load_symbol!(library, "NDIlib_find_wait_for_sources", FindWaitFn);
            let find_get_sources =
                load_symbol!(library, "NDIlib_find_get_current_sources", FindGetSourcesFn);
            let send_create = load_symbol!(library, "NDIlib_send_create", SendCreateFn);
            let send_destroy = load_symbol!(library, "NDIlib_send_destroy", SendDestroyFn);
            let send_video = load_symbol!(library, "NDIlib_send_send_video_v2", SendVideoFn);
            let send_audio = load_symbol!(library, "NDIlib_send_send_audio_v2", SendAudioFn);
            let send_get_source_name =
                load_symbol!(library, "NDIlib_send_get_source_name", SendGetSourceNameFn);
            let recv_create = load_symbol!(library, "NDIlib_recv_create_v3", RecvCreateFn);
            let recv_destroy = load_symbol!(library, "NDIlib_recv_destroy", RecvDestroyFn);
            let recv_capture = load_symbol!(library, "NDIlib_recv_capture_v2", RecvCaptureFn);
            let recv_free_video =
                load_symbol!(library, "NDIlib_recv_free_video_v2", RecvFreeVideoFn);
            let recv_free_audio =
                load_symbol!(library, "NDIlib_recv_free_audio_v2", RecvFreeAudioFn);
            let initialize = load_symbol!(library, "NDIlib_initialize", InitializeFn);

            if !unsafe { initialize() } {
                last_error = Some(format!("NDI initialization failed for {}", path.display()));
                unsafe {
                    libc::dlclose(library);
                }
                continue;
            }

            return Ok(NdiApi {
                _library: library,
                find_create,
                find_destroy,
                find_wait,
                find_get_sources,
                send_create,
                send_destroy,
                send_video,
                send_audio,
                send_get_source_name,
                recv_create,
                recv_destroy,
                recv_capture,
                recv_free_video,
                recv_free_audio,
            });
        }
        Err(last_error.unwrap_or_else(|| "NDI SDK library was not found".to_string()))
    }

    fn read_c_string(value: *const c_char) -> String {
        if value.is_null() {
            String::new()
        } else {
            unsafe { CStr::from_ptr(value).to_string_lossy().into_owned() }
        }
    }

    pub fn sdk_error() -> Option<String> {
        api().err()
    }

    pub fn list_sources(timeout_ms: u32) -> Result<Vec<NdiSource>, String> {
        let api = api()?;
        let create = FindCreate {
            show_local_sources: true,
            groups: std::ptr::null(),
            extra_ips: std::ptr::null(),
        };
        let finder = unsafe { (api.find_create)(&create) };
        if finder.is_null() {
            return Err("NDI could not create a source finder".to_string());
        }
        if timeout_ms > 0 {
            unsafe {
                (api.find_wait)(finder, timeout_ms.min(10_000));
            }
        }
        let mut count = 0;
        let sources = unsafe { (api.find_get_sources)(finder, &mut count) };
        let mut result = Vec::with_capacity(count as usize);
        if !sources.is_null() {
            for index in 0..count as usize {
                let source = unsafe { &*sources.add(index) };
                result.push(NdiSource {
                    name: read_c_string(source.ndi_name),
                    url: if source.url_address.is_null() {
                        None
                    } else {
                        Some(read_c_string(source.url_address))
                    },
                });
            }
        }
        unsafe {
            (api.find_destroy)(finder);
        }
        result.sort_by_key(|source| source.name.to_lowercase());
        Ok(result)
    }

    pub fn start_receive(source_name: String) -> Result<u64, String> {
        start_receive_with_url(source_name, None)
    }

    fn start_receive_with_url(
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
                        Ok(mut audio) => {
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
                        state.last_error =
                            Some("NDI receiver reported a connection error".to_string());
                    }
                }
                FRAME_TYPE_NONE if last_frame_at.elapsed() > Duration::from_secs(2) => {
                    if let Ok(mut state) = status.write() {
                        state.connected = false;
                        if last_audio_at.elapsed() > Duration::from_secs(2) {
                            state.audio_connected = false;
                            state.audio_peak = 0.0;
                        }
                    }
                }
                FRAME_TYPE_NONE => {}
                _ => {}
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
            let source =
                unsafe { std::slice::from_raw_parts(frame.data.add(row * stride), row_bytes) };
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

    pub fn stop_receive(handle: u64) -> Result<(), String> {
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

    pub fn receive_status(handle: u64) -> Result<NdiReceiveStatus, String> {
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

    pub fn set_audio_control(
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

    pub fn set_program_output_audio(gain: f32, muted: bool) -> Result<(), String> {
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

    pub fn latest_frame(handle: u64) -> Result<Option<NdiVideoFrame>, String> {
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

    pub fn program_frame(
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

    fn program_selection(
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

    pub fn start_program_output(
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
            master_gain: 1.0,
            master_muted: false,
            last_video_timestamp_ns: 0,
            last_audio_timestamp_ns: 0,
        });
        Ok(())
    }

    pub fn stop_program_output() -> Result<(), String> {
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

    pub fn send_program_output_frame(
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
        if age_ms > 2_000 {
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
            scaled_frame = crate::video_compositor::scale_bgra_to_fit(
                source_frame,
                output.width,
                output.height,
            )?;
            &scaled_frame
        };
        let faded_frame;
        let frame = if fade_black_amount > 0.0 {
            faded_frame =
                crate::video_compositor::fade_bgra_to_black(frame, fade_black_amount as f32)?;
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

    pub fn send_program_transition_frame(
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
        let outgoing_live = outgoing_age.is_some_and(|age| age <= 2_000);
        let incoming_live = incoming_age.is_some_and(|age| age <= 2_000);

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

    pub fn latest_thumbnail(
        handle: u64,
        max_width: u32,
        max_height: u32,
    ) -> Result<Option<NdiVideoFrame>, String> {
        if max_width == 0 || max_height == 0 {
            return Err("NDI thumbnail dimensions must be positive".to_string());
        }
        match latest_frame(handle)? {
            Some(frame) => Ok(Some(resize_frame(&frame, max_width, max_height)?)),
            None => Ok(None),
        }
    }

    pub(super) fn resize_frame(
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
            let first_send = send_program_output_frame(receiver, Instant::now(), 0.0)?
                .ok_or_else(|| "program sender had no input frame".to_string())?;
            let mix_send = send_program_transition_frame(receiver, receiver, Instant::now(), 0.5)?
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
                send_program_output_frame(receiver, Instant::now(), 0.0)?;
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
                send_program_output_frame(receiver, Instant::now(), 0.0)?;
                program_received = latest_frame(output_receiver)?;
                if program_received.is_some() {
                    break;
                }
                thread::sleep(Duration::from_millis(20));
            }
            let baseline = program_received
                .clone()
                .ok_or_else(|| "NDI output receiver did not receive a program frame".to_string())?;
            send_program_output_frame(receiver, Instant::now(), 0.5)?;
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
}

#[cfg(all(test, target_os = "linux"))]
mod tests {
    #[test]
    fn thumbnails_downscale_without_changing_pixel_order() {
        let frame = super::NdiVideoFrame {
            width: 4,
            height: 2,
            frame_rate_n: 30,
            frame_rate_d: 1,
            frame_number: 7,
            data: (0_u8..32).collect(),
        };
        let thumbnail = super::linux::resize_frame(&frame, 2, 1).unwrap();
        assert_eq!((thumbnail.width, thumbnail.height), (2, 1));
        assert_eq!(thumbnail.frame_number, 7);
        assert_eq!(thumbnail.data, vec![0, 1, 2, 3, 8, 9, 10, 11]);
    }

    #[test]
    #[ignore = "requires the staged NDI SDK and local network access"]
    fn receives_a_frame_from_a_local_ndi_test_sender() {
        super::linux::run_loopback_test().expect("NDI loopback receive should work");
    }
}
