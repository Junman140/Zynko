//! C layouts and functions from the NDI SDK 6 headers
//! (Processing.NDI.structs.h, .Send.h, .Find.h, .Recv.h). Every function is
//! looked up by its documented name, so a runtime of another version can't
//! hand us the wrong function the way a fixed table offset can.

use std::ffi::{c_char, c_int, c_void};

pub const fn fourcc(a: u8, b: u8, c: u8, d: u8) -> u32 {
    a as u32 | (b as u32) << 8 | (c as u32) << 16 | (d as u32) << 24
}

pub const FOURCC_BGRA: u32 = fourcc(b'B', b'G', b'R', b'A');
pub const FOURCC_BGRX: u32 = fourcc(b'B', b'G', b'R', b'X');
pub const FOURCC_UYVY: u32 = fourcc(b'U', b'Y', b'V', b'Y');
pub const FOURCC_FLTP: u32 = fourcc(b'F', b'L', b'T', b'p');

pub const FRAME_NONE: c_int = 0;
pub const FRAME_VIDEO: c_int = 1;
pub const FRAME_AUDIO: c_int = 2;
pub const FRAME_METADATA: c_int = 3;
pub const FRAME_ERROR: c_int = 4;

pub const FORMAT_PROGRESSIVE: c_int = 1;
pub const COLOR_BGRX_BGRA: c_int = 0;
pub const BANDWIDTH_HIGHEST: c_int = 100;
pub const TIMECODE_SYNTHESIZE: i64 = i64::MAX;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Source {
    pub name: *const c_char,
    pub url: *const c_char,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct VideoFrameV2 {
    pub xres: c_int,
    pub yres: c_int,
    pub fourcc: u32,
    pub frame_rate_n: c_int,
    pub frame_rate_d: c_int,
    pub picture_aspect_ratio: f32,
    pub frame_format_type: c_int,
    pub timecode: i64,
    pub data: *mut u8,
    pub line_stride_in_bytes: c_int,
    pub metadata: *const c_char,
    pub timestamp: i64,
}

impl Default for VideoFrameV2 {
    fn default() -> Self {
        Self {
            xres: 0,
            yres: 0,
            fourcc: FOURCC_UYVY,
            frame_rate_n: 30000,
            frame_rate_d: 1001,
            picture_aspect_ratio: 0.0,
            frame_format_type: FORMAT_PROGRESSIVE,
            timecode: TIMECODE_SYNTHESIZE,
            data: std::ptr::null_mut(),
            line_stride_in_bytes: 0,
            metadata: std::ptr::null(),
            timestamp: 0,
        }
    }
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct AudioFrameV3 {
    pub sample_rate: c_int,
    pub no_channels: c_int,
    pub no_samples: c_int,
    pub timecode: i64,
    pub fourcc: u32,
    pub data: *mut u8,
    pub channel_stride_in_bytes: c_int,
    pub metadata: *const c_char,
    pub timestamp: i64,
}

impl Default for AudioFrameV3 {
    fn default() -> Self {
        Self {
            sample_rate: 48000,
            no_channels: 2,
            no_samples: 0,
            timecode: TIMECODE_SYNTHESIZE,
            fourcc: FOURCC_FLTP,
            data: std::ptr::null_mut(),
            channel_stride_in_bytes: 0,
            metadata: std::ptr::null(),
            timestamp: 0,
        }
    }
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct MetadataFrame {
    pub length: c_int,
    pub timecode: i64,
    pub data: *mut c_char,
}

impl Default for MetadataFrame {
    fn default() -> Self {
        Self {
            length: 0,
            timecode: TIMECODE_SYNTHESIZE,
            data: std::ptr::null_mut(),
        }
    }
}

#[repr(C)]
#[derive(Clone, Copy, Default, Debug, PartialEq, Eq)]
pub struct Tally {
    pub on_program: bool,
    pub on_preview: bool,
}

#[repr(C)]
pub struct SendCreate {
    pub name: *const c_char,
    pub groups: *const c_char,
    pub clock_video: bool,
    pub clock_audio: bool,
}

#[repr(C)]
pub struct FindCreate {
    pub show_local_sources: bool,
    pub groups: *const c_char,
    pub extra_ips: *const c_char,
}

#[repr(C)]
pub struct RecvCreateV3 {
    pub source: Source,
    pub color_format: c_int,
    pub bandwidth: c_int,
    pub allow_video_fields: bool,
    pub recv_name: *const c_char,
}

#[repr(C)]
#[derive(Clone, Copy, Default, Debug)]
pub struct RecvPerformance {
    pub video_frames: i64,
    pub audio_frames: i64,
    pub metadata_frames: i64,
}

pub type Instance = *mut c_void;

/// The NDI functions Zynko uses, resolved by name.
pub struct Api {
    pub initialize: unsafe extern "C" fn() -> bool,
    pub destroy: unsafe extern "C" fn(),
    pub version: unsafe extern "C" fn() -> *const c_char,
    pub find_create_v2: unsafe extern "C" fn(*const FindCreate) -> Instance,
    pub find_destroy: unsafe extern "C" fn(Instance),
    pub find_wait_for_sources: unsafe extern "C" fn(Instance, u32) -> bool,
    pub find_get_current_sources: unsafe extern "C" fn(Instance, *mut u32) -> *const Source,
    pub send_create: unsafe extern "C" fn(*const SendCreate) -> Instance,
    pub send_destroy: unsafe extern "C" fn(Instance),
    pub send_video_async_v2: unsafe extern "C" fn(Instance, *const VideoFrameV2),
    pub send_audio_v3: unsafe extern "C" fn(Instance, *const AudioFrameV3),
    pub send_get_tally: unsafe extern "C" fn(Instance, *mut Tally, u32) -> bool,
    pub send_get_no_connections: unsafe extern "C" fn(Instance, u32) -> c_int,
    pub recv_create_v3: unsafe extern "C" fn(*const RecvCreateV3) -> Instance,
    pub recv_destroy: unsafe extern "C" fn(Instance),
    pub recv_capture_v3: unsafe extern "C" fn(
        Instance,
        *mut VideoFrameV2,
        *mut AudioFrameV3,
        *mut MetadataFrame,
        u32,
    ) -> c_int,
    pub recv_free_video_v2: unsafe extern "C" fn(Instance, *const VideoFrameV2),
    pub recv_free_audio_v3: unsafe extern "C" fn(Instance, *const AudioFrameV3),
    pub recv_free_metadata: unsafe extern "C" fn(Instance, *const MetadataFrame),
    pub recv_set_tally: unsafe extern "C" fn(Instance, *const Tally) -> bool,
    pub recv_get_performance:
        unsafe extern "C" fn(Instance, *mut RecvPerformance, *mut RecvPerformance),
    pub recv_get_no_connections: unsafe extern "C" fn(Instance) -> c_int,
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::mem::{offset_of, size_of};

    // Offsets on 64-bit targets, worked out from the SDK's struct layout.
    #[test]
    fn layouts_match_the_sdk() {
        assert_eq!(offset_of!(VideoFrameV2, timecode), 32);
        assert_eq!(offset_of!(VideoFrameV2, data), 40);
        assert_eq!(offset_of!(VideoFrameV2, line_stride_in_bytes), 48);
        assert_eq!(offset_of!(VideoFrameV2, timestamp), 64);
        assert_eq!(size_of::<VideoFrameV2>(), 72);
        assert_eq!(offset_of!(AudioFrameV3, timecode), 16);
        assert_eq!(offset_of!(AudioFrameV3, fourcc), 24);
        assert_eq!(offset_of!(AudioFrameV3, data), 32);
        assert_eq!(size_of::<AudioFrameV3>(), 64);
        assert_eq!(offset_of!(RecvCreateV3, color_format), 16);
        assert_eq!(offset_of!(RecvCreateV3, recv_name), 32);
        assert_eq!(size_of::<SendCreate>(), 24);
        assert_eq!(FOURCC_BGRA, 0x4152_4742);
    }
}
