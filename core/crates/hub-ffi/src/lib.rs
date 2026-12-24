//! A small C interface to the hub, so the hub app (Flutter, through
//! dart:ffi) can drive it with JSON and draw its pictures.
//!
//! Strings go in as UTF-8 bytes with a length, and come out as
//! NUL-terminated UTF-8 that the caller frees with `zynko_free_string`.
//! Memory for strings going in can come from `zynko_alloc`, so the app
//! needs no allocator of its own.
//!
//! All calls take the handle from `zynko_hub_start` and are safe to make
//! from any thread.

use std::ffi::{CString, c_char};
use std::sync::Mutex;
use std::sync::mpsc::Receiver;

use zynko_hub::{Hub, HubCommand, HubConfig, HubEvent, Picture};
use zynko_link::StreamSettings;

pub struct Handle {
    hub: Hub,
    events: Mutex<Receiver<HubEvent>>,
    last_error: Mutex<Option<String>>,
}

fn out(s: String) -> *mut c_char {
    CString::new(s.replace('\0', " ")).map_or(std::ptr::null_mut(), CString::into_raw)
}

/// # Safety
/// `ptr` must point to `len` readable bytes, or be null with `len` 0.
unsafe fn read_str(ptr: *const u8, len: usize) -> String {
    if ptr.is_null() || len == 0 {
        return String::new();
    }
    let bytes = unsafe { std::slice::from_raw_parts(ptr, len) };
    String::from_utf8_lossy(bytes).into_owned()
}

/// Settings the app may pass to `zynko_hub_start`, all optional: name,
/// port, data_dir, fps, test_pattern, phone_height, phone_bitrate_kbps.
fn config_from(json: &str) -> HubConfig {
    let v: serde_json::Value = serde_json::from_str(json).unwrap_or(serde_json::Value::Null);
    let mut c = HubConfig::default();
    if let Some(n) = v.get("name").and_then(|x| x.as_str()) {
        c.name = n.to_string();
    }
    if let Some(p) = v.get("port").and_then(|x| x.as_u64()) {
        c.port = p as u16;
    }
    if let Some(d) = v.get("data_dir").and_then(|x| x.as_str()) {
        c.data_dir = d.into();
    }
    if let Some(f) = v.get("fps").and_then(|x| x.as_u64()) {
        c.fps = f as u32;
    }
    if let Some(n) = v.get("program_name").and_then(|x| x.as_str()) {
        c.program_name = n.to_string();
    }
    if let Some(t) = v.get("test_pattern").and_then(|x| x.as_bool()) {
        c.test_pattern = t;
    }
    let mut s = StreamSettings {
        fps: c.fps,
        ..Default::default()
    };
    if let Some(h) = v.get("phone_height").and_then(|x| x.as_u64()) {
        s.height = h as u32;
        s.width = s.height * 16 / 9;
    }
    if let Some(b) = v.get("phone_bitrate_kbps").and_then(|x| x.as_u64()) {
        s.bitrate_kbps = b as u32;
    }
    c.stream = s;
    c
}

fn event_json(e: HubEvent) -> serde_json::Value {
    use serde_json::json;
    match e {
        HubEvent::PairRequest(p) => json!({"event":"pair_request","request":p}),
        HubEvent::CameraJoined { input, name } => {
            json!({"event":"camera_joined","input":input,"name":name})
        }
        HubEvent::CameraLeft { input, name } => {
            json!({"event":"camera_left","input":input,"name":name})
        }
        HubEvent::StreamChanged {
            input,
            height,
            bitrate_kbps,
        } => {
            json!({"event":"stream_changed","input":input,"height":height,"bitrate_kbps":bitrate_kbps})
        }
        HubEvent::TalkFrom { input, on } => json!({"event":"talk_from","input":input,"on":on}),
        // Voice is played by the hub itself later; screens only need to
        // know someone is talking, which TalkFrom says.
        HubEvent::Voice { input, samples } => {
            json!({"event":"voice","input":input,"samples":samples.len()})
        }
        HubEvent::Problem(m) => json!({"event":"problem","message":m}),
    }
}

/// Memory for a string going into the hub. Free with `zynko_free`.
#[unsafe(no_mangle)]
pub extern "C" fn zynko_alloc(len: usize) -> *mut u8 {
    let mut v = vec![0u8; len.max(1)];
    let p = v.as_mut_ptr();
    std::mem::forget(v);
    p
}

/// # Safety
/// `ptr` and `len` must come from one `zynko_alloc` call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn zynko_free(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        drop(unsafe { Vec::from_raw_parts(ptr, len.max(1), len.max(1)) });
    }
}

/// # Safety
/// `s` must come from this library, once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn zynko_free_string(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}

/// Start the hub with settings as JSON (may be empty). Returns null if it
/// couldn't start; `zynko_start_error` then says why.
///
/// # Safety
/// `json` must point to `len` readable bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn zynko_hub_start(json: *const u8, len: usize) -> *mut Handle {
    let config = config_from(&unsafe { read_str(json, len) });
    match Hub::start(config) {
        Ok((hub, events)) => Box::into_raw(Box::new(Handle {
            hub,
            events: Mutex::new(events),
            last_error: Mutex::new(None),
        })),
        Err(e) => {
            *START_ERROR.lock().unwrap() = Some(e.to_string());
            std::ptr::null_mut()
        }
    }
}

static START_ERROR: Mutex<Option<String>> = Mutex::new(None);

/// Why the last `zynko_hub_start` failed, in plain words, or null.
#[unsafe(no_mangle)]
pub extern "C" fn zynko_start_error() -> *mut c_char {
    START_ERROR
        .lock()
        .unwrap()
        .clone()
        .map_or(std::ptr::null_mut(), out)
}

/// Stop the hub and free the handle.
///
/// # Safety
/// `h` must come from `zynko_hub_start`, once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn zynko_hub_stop(h: *mut Handle) {
    if !h.is_null() {
        drop(unsafe { Box::from_raw(h) });
    }
}

/// Send a command as JSON, e.g. `{"do":"cut"}`. Returns 1 if it was
/// understood, 0 if not (`zynko_hub_last_error` says why).
///
/// # Safety
/// `h` from `zynko_hub_start`; `json` points to `len` readable bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn zynko_hub_command(h: *const Handle, json: *const u8, len: usize) -> i32 {
    let Some(h) = (unsafe { h.as_ref() }) else {
        return 0;
    };
    match serde_json::from_str::<HubCommand>(&unsafe { read_str(json, len) }) {
        Ok(c) => {
            h.hub.command(c);
            1
        }
        Err(e) => {
            *h.last_error.lock().unwrap() = Some(e.to_string());
            0
        }
    }
}

/// Why the last command was refused, or null.
///
/// # Safety
/// `h` from `zynko_hub_start`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn zynko_hub_last_error(h: *const Handle) -> *mut c_char {
    let Some(h) = (unsafe { h.as_ref() }) else {
        return std::ptr::null_mut();
    };
    h.last_error
        .lock()
        .unwrap()
        .take()
        .map_or(std::ptr::null_mut(), out)
}

/// Everything the screens show, as JSON.
///
/// # Safety
/// `h` from `zynko_hub_start`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn zynko_hub_state(h: *const Handle) -> *mut c_char {
    let Some(h) = (unsafe { h.as_ref() }) else {
        return std::ptr::null_mut();
    };
    out(serde_json::to_string(&h.hub.state()).unwrap_or_default())
}

/// The next event as JSON, or null when there is none.
///
/// # Safety
/// `h` from `zynko_hub_start`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn zynko_hub_next_event(h: *const Handle) -> *mut c_char {
    let Some(h) = (unsafe { h.as_ref() }) else {
        return std::ptr::null_mut();
    };
    match h.events.lock().unwrap().try_recv() {
        Ok(e) => out(event_json(e).to_string()),
        Err(_) => std::ptr::null_mut(),
    }
}

/// Copy the newest small picture (RGBA) of Program (`input` < 0) or one
/// input into `buf`, which holds `cap` bytes. Returns the picture's serial
/// number (0 if there is no picture yet or `buf` is too small) and writes
/// its size to `w` and `h_out`.
///
/// # Safety
/// `h` from `zynko_hub_start`; `buf` writable for `cap` bytes; `w` and
/// `h_out` writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn zynko_hub_picture(
    h: *const Handle,
    input: i64,
    buf: *mut u8,
    cap: usize,
    w: *mut u32,
    h_out: *mut u32,
) -> u64 {
    let Some(h) = (unsafe { h.as_ref() }) else {
        return 0;
    };
    let which = if input < 0 {
        Picture::Program
    } else {
        Picture::Input(input as u32)
    };
    let Some(t) = h.hub.thumbnail(which) else {
        return 0;
    };
    if buf.is_null() || cap < t.rgba.len() {
        return 0;
    }
    unsafe {
        std::ptr::copy_nonoverlapping(t.rgba.as_ptr(), buf, t.rgba.len());
        if !w.is_null() {
            *w = t.width;
        }
        if !h_out.is_null() {
            *h_out = t.height;
        }
    }
    t.serial
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_start_settings() {
        let c = config_from(
            r#"{"name":"Church hub","port":9800,"fps":25,"phone_height":720,"test_pattern":false}"#,
        );
        assert_eq!(c.name, "Church hub");
        assert_eq!(c.port, 9800);
        assert_eq!(c.fps, 25);
        assert_eq!(c.stream.height, 720);
        assert_eq!(c.stream.width, 1280);
        assert!(!c.test_pattern);
        // Empty or broken JSON gives the defaults.
        assert_eq!(config_from("").port, 9700);
    }

    #[test]
    fn strings_round_trip() {
        let p = out("hello".into());
        unsafe { zynko_free_string(p) };
        let a = zynko_alloc(10);
        unsafe { zynko_free(a, 10) };
    }
}
