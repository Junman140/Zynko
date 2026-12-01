use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};
use std::time::Instant;

use crate::program_clock::{FrameRate, ProgramClock};

/// One NDI source visible on the local network.
#[derive(Clone, Debug)]
pub struct NdiSource {
    pub name: String,
    pub url: Option<String>,
}

/// The latest decoded NDI video frame in packed BGRA/BGRX byte order.
#[derive(Clone, Debug)]
pub struct NdiVideoFrame {
    pub width: u32,
    pub height: u32,
    pub frame_rate_n: i32,
    pub frame_rate_d: i32,
    pub frame_number: u64,
    pub data: Vec<u8>,
}

/// Current receiver state exposed to the hub UI.
#[derive(Clone, Debug)]
pub struct NdiReceiveStatus {
    pub source_name: String,
    pub connected: bool,
    pub width: u32,
    pub height: u32,
    pub frame_rate_n: i32,
    pub frame_rate_d: i32,
    pub frames_received: u64,
    pub last_error: Option<String>,
    pub audio_connected: bool,
    pub audio_peak: f32,
    pub audio_frames_received: u64,
    pub audio_sample_rate: u32,
    pub audio_channels: u32,
}

/// One due output frame from the hub's monotonic fixed-rate clock.
#[derive(Clone, Debug)]
pub struct NdiProgramTick {
    pub clock_id: u64,
    pub frame_index: u64,
    pub scheduled_time_ns: u64,
    pub skipped_ticks: u64,
}

/// Metadata for a source frame selected for an output tick. The decoded pixels
/// remain in the Rust receiver buffer so program-rate processing avoids a Dart
/// bridge copy.
#[derive(Clone, Debug)]
pub struct NdiProgramFrame {
    pub frame_number: u64,
    pub frame_age_ms: u64,
    pub width: u32,
    pub height: u32,
    pub frame_rate_n: i32,
    pub frame_rate_d: i32,
    pub repeated: bool,
    pub early: bool,
    pub dropped_frames: u64,
}

/// Status from sending one selected frame through the fixed NDI program source.
#[derive(Clone, Debug)]
pub struct NdiProgramOutputStatus {
    pub source_name: String,
    pub width: u32,
    pub height: u32,
    pub frame_rate_n: u32,
    pub frame_rate_d: u32,
    pub frames_sent: u64,
    pub input_frame_number: u64,
    pub input_frame_age_ms: u64,
    pub repeated: bool,
    pub early: bool,
    pub held_last_frame: bool,
    pub signal_lost: bool,
    pub dropped_frames: u64,
    pub audio_sent: bool,
    pub audio_peak: f32,
}

struct ProgramClockState {
    id: u64,
    clock: ProgramClock,
}

static PROGRAM_CLOCK: OnceLock<Mutex<Option<ProgramClockState>>> = OnceLock::new();
static NEXT_PROGRAM_CLOCK_ID: AtomicU64 = AtomicU64::new(1);

#[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
fn unsupported<T>() -> Result<T, String> {
    Err("NDI is not implemented for this platform".to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn ndi_sdk_available() -> bool {
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::sdk_error().is_none()
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        false
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn ndi_sdk_error() -> Option<String> {
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::sdk_error()
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        Some("NDI is not implemented for this platform".to_string())
    }
}

pub fn ndi_list_sources(timeout_ms: u32) -> Result<Vec<NdiSource>, String> {
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::list_sources(timeout_ms)
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        let _ = timeout_ms;
        unsupported()
    }
}

pub fn ndi_start_receive(source_name: String) -> Result<u64, String> {
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::start_receive(source_name)
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        let _ = source_name;
        unsupported()
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn ndi_stop_receive(handle: u64) -> Result<(), String> {
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::stop_receive(handle)
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        let _ = handle;
        unsupported()
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn ndi_receive_status(handle: u64) -> Result<NdiReceiveStatus, String> {
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::receive_status(handle)
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        let _ = handle;
        unsupported()
    }
}

/// Sets an NDI input's linear gain, mute, and audio delay trim.
#[flutter_rust_bridge::frb(sync)]
pub fn ndi_set_audio_control(
    handle: u64,
    gain: f32,
    muted: bool,
    delay_ms: i32,
) -> Result<(), String> {
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::set_audio_control(handle, gain, muted, delay_ms)
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        let _ = (handle, gain, muted, delay_ms);
        unsupported()
    }
}

pub fn ndi_latest_frame(handle: u64) -> Result<Option<NdiVideoFrame>, String> {
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::latest_frame(handle)
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        let _ = handle;
        unsupported()
    }
}

pub fn ndi_latest_thumbnail(
    handle: u64,
    max_width: u32,
    max_height: u32,
) -> Result<Option<NdiVideoFrame>, String> {
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::latest_thumbnail(handle, max_width, max_height)
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        let _ = (handle, max_width, max_height);
        unsupported()
    }
}

/// Returns one tick when the fixed-rate program clock is due. A changed rate
/// starts a fresh clock epoch; callers should skip rendering when this returns
/// `None` rather than polling at a burst rate.
#[flutter_rust_bridge::frb(sync)]
pub fn ndi_next_program_tick(
    frame_rate_n: u32,
    frame_rate_d: u32,
) -> Result<Option<NdiProgramTick>, String> {
    let rate = FrameRate::new(frame_rate_n, frame_rate_d)?;
    let now = Instant::now();
    let clock = PROGRAM_CLOCK.get_or_init(|| Mutex::new(None));
    let mut current = clock
        .lock()
        .map_err(|_| "Program clock is poisoned".to_string())?;
    if current
        .as_ref()
        .map_or(true, |state| state.clock.rate() != rate)
    {
        *current = Some(ProgramClockState {
            id: NEXT_PROGRAM_CLOCK_ID.fetch_add(1, Ordering::Relaxed),
            clock: ProgramClock::new(rate, now),
        });
    }
    let Some(state) = current.as_mut() else {
        return Ok(None);
    };
    Ok(state.clock.next_tick(now).map(|tick| NdiProgramTick {
        clock_id: state.id,
        frame_index: tick.frame_index,
        scheduled_time_ns: tick.scheduled_time_ns,
        skipped_ticks: tick.skipped_ticks,
    }))
}

/// Selects an input frame for an issued program tick, applying the same target
/// playout time to every input. Late sources repeat instead of blocking.
pub fn ndi_program_frame(
    handle: u64,
    clock_id: u64,
    frame_index: u64,
    target_delay_ms: u32,
) -> Result<Option<NdiProgramFrame>, String> {
    let target = program_tick_target(clock_id, frame_index, target_delay_ms)?;
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::program_frame(handle, target)
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        let _ = handle;
        unsupported()
    }
}

fn program_tick_target(
    clock_id: u64,
    frame_index: u64,
    target_delay_ms: u32,
) -> Result<Instant, String> {
    if target_delay_ms > 10_000 {
        return Err("Program delay must not exceed 10000 milliseconds".to_string());
    }
    let clock = PROGRAM_CLOCK.get_or_init(|| Mutex::new(None));
    let current = clock
        .lock()
        .map_err(|_| "Program clock is poisoned".to_string())?;
    let state = current
        .as_ref()
        .ok_or_else(|| "Program clock has not issued a tick".to_string())?;
    if state.id != clock_id {
        return Err("Program tick belongs to an outdated clock".to_string());
    }
    state.clock.target_time_for_frame(
        frame_index,
        std::time::Duration::from_millis(u64::from(target_delay_ms)),
    )
}

/// Starts one stable-name NDI video sender for the fixed-format program bus.
#[flutter_rust_bridge::frb(sync)]
pub fn ndi_start_program_output(
    source_name: String,
    width: u32,
    height: u32,
    frame_rate_n: u32,
    frame_rate_d: u32,
) -> Result<(), String> {
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::start_program_output(
            source_name,
            width,
            height,
            frame_rate_n,
            frame_rate_d,
        )
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        let _ = (source_name, width, height, frame_rate_n, frame_rate_d);
        unsupported()
    }
}

/// Stops the program sender and drains pending SDK work.
#[flutter_rust_bridge::frb(sync)]
pub fn ndi_stop_program_output() -> Result<(), String> {
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::stop_program_output()
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        unsupported()
    }
}

/// Sets the program mixer's master output gain and mute state.
#[flutter_rust_bridge::frb(sync)]
pub fn ndi_set_program_output_audio(gain: f32, muted: bool) -> Result<(), String> {
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::set_program_output_audio(gain, muted)
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        let _ = (gain, muted);
        unsupported()
    }
}

/// Selects, scales and sends the input frame for one fixed-clock tick.
pub fn ndi_send_program_output_frame(
    handle: u64,
    audio_handle: Option<u64>,
    audio_follows_video: bool,
    clock_id: u64,
    frame_index: u64,
    target_delay_ms: u32,
    fade_black_amount: f64,
) -> Result<Option<NdiProgramOutputStatus>, String> {
    if !fade_black_amount.is_finite() {
        return Err("Fade amount must be finite".to_string());
    }
    let target = program_tick_target(clock_id, frame_index, target_delay_ms)?;
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::send_program_output_frame(
            handle,
            audio_handle,
            audio_follows_video,
            target,
            fade_black_amount,
        )
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        let _ = (
            handle,
            audio_handle,
            audio_follows_video,
            target,
            fade_black_amount,
        );
        unsupported()
    }
}

/// Sends a synchronized two-input dissolve for one output-clock tick.
#[allow(clippy::too_many_arguments)] // Mirrors the FRB call contract for one transition tick.
pub fn ndi_send_program_transition_frame(
    outgoing_handle: u64,
    incoming_handle: u64,
    audio_handle: Option<u64>,
    audio_follows_video: bool,
    clock_id: u64,
    frame_index: u64,
    target_delay_ms: u32,
    mix_progress: f64,
) -> Result<Option<NdiProgramOutputStatus>, String> {
    if !mix_progress.is_finite() {
        return Err("Mix progress must be finite".to_string());
    }
    let target = program_tick_target(clock_id, frame_index, target_delay_ms)?;
    #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
    {
        crate::ndi_native::desktop::send_program_transition_frame(
            outgoing_handle,
            incoming_handle,
            audio_handle,
            audio_follows_video,
            target,
            mix_progress,
        )
    }
    #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
    {
        let _ = (
            outgoing_handle,
            incoming_handle,
            audio_handle,
            audio_follows_video,
            target,
            mix_progress,
        );
        unsupported()
    }
}

#[cfg(test)]
mod tests {
    use super::{ndi_next_program_tick, ndi_program_frame};

    #[test]
    fn program_clock_issues_ticks_and_invalidates_old_ticks_on_rate_change() {
        let first = ndi_next_program_tick(25, 1)
            .unwrap()
            .expect("first clock call is due immediately");
        assert_eq!(first.frame_index, 0);

        let changed = ndi_next_program_tick(24, 1)
            .unwrap()
            .expect("changing output rate starts a new clock");
        assert_eq!(changed.frame_index, 0);
        assert_ne!(changed.clock_id, first.clock_id);
        assert!(
            ndi_program_frame(1, first.clock_id, first.frame_index, 0)
                .unwrap_err()
                .contains("outdated clock")
        );
        assert!(
            ndi_program_frame(1, changed.clock_id, 1, 0)
                .unwrap_err()
                .contains("not been issued")
        );
        assert!(
            ndi_program_frame(1, changed.clock_id, 0, 10_001)
                .unwrap_err()
                .contains("10000")
        );
        #[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
        assert!(
            ndi_program_frame(1, changed.clock_id, 0, 0)
                .unwrap_err()
                .contains("unknown NDI receiver")
        );
        #[cfg(not(any(target_os = "linux", target_os = "windows", target_os = "macos")))]
        assert!(
            ndi_program_frame(1, changed.clock_id, 0, 0)
                .unwrap_err()
                .contains("not implemented for this platform")
        );
    }
}
