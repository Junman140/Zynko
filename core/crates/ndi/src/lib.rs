//! NDI for the Zynko hub: find sources on the network, receive them as
//! inputs, and send Program, each input and the sound mix as NDI outputs.
//!
//! The NDI runtime is loaded at run time, so the hub starts without it and
//! says plainly when it is missing. On Windows the installer puts the
//! runtime next to the hub, which is the first place looked.

mod find;
mod recv;
mod send;
mod sink;
pub mod sys;

use std::ffi::CStr;
use std::path::{Path, PathBuf};
use std::sync::{Arc, OnceLock};

pub use find::{Finder, SourceInfo};
pub use recv::{AudioBlock, ReceivedVideo, Receiver, ReceiverStats};
pub use send::{Sender, SenderOptions};
pub use sink::{NdiAudioSink, ProgramSink, audio_into};
/// The same sender used for a camera's own feed.
pub type NdiOutput = ProgramSink;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum NdiError {
    /// No NDI runtime was found; lists where we looked.
    NotInstalled(Vec<String>),
    /// A runtime was found but lacks a function we need.
    Incompatible(String),
    /// The runtime refused to start (for example, an unsupported CPU).
    InitFailed,
    /// Creating a sender, finder or receiver failed.
    Create(&'static str),
    InvalidName,
}

impl std::fmt::Display for NdiError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            NdiError::NotInstalled(_) => write!(f, "the NDI runtime is not installed"),
            NdiError::Incompatible(e) => write!(f, "the NDI runtime is too old: {e}"),
            NdiError::InitFailed => write!(f, "the NDI runtime could not start on this computer"),
            NdiError::Create(what) => write!(f, "could not create the NDI {what}"),
            NdiError::InvalidName => write!(f, "the name contains a NUL character"),
        }
    }
}

impl std::error::Error for NdiError {}

/// The loaded, initialised NDI runtime. Cheap to clone.
pub struct Ndi {
    pub(crate) api: sys::Api,
    path: PathBuf,
    _library: libloading::Library,
}

static RUNTIME: OnceLock<Result<Arc<Ndi>, NdiError>> = OnceLock::new();

impl Ndi {
    /// Loads and starts the NDI runtime once per process.
    pub fn get() -> Result<Arc<Ndi>, NdiError> {
        RUNTIME.get_or_init(|| Self::load().map(Arc::new)).clone()
    }

    fn load() -> Result<Ndi, NdiError> {
        let candidates = candidate_paths();
        let mut tried = Vec::new();
        for path in &candidates {
            // Loading a library runs its initialisers; these are the NDI
            // runtime's own locations, chosen by the user or the installer.
            match unsafe { libloading::Library::new(path) } {
                Ok(library) => {
                    let api = unsafe { resolve(&library) }?;
                    if !unsafe { (api.initialize)() } {
                        return Err(NdiError::InitFailed);
                    }
                    return Ok(Ndi {
                        api,
                        path: path.clone(),
                        _library: library,
                    });
                }
                Err(_) => tried.push(path.display().to_string()),
            }
        }
        Err(NdiError::NotInstalled(tried))
    }

    /// The runtime's version string, such as "NDI SDK LINUX 6.3.2".
    pub fn version(&self) -> String {
        let p = unsafe { (self.api.version)() };
        if p.is_null() {
            return String::new();
        }
        unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
    }

    pub fn library_path(&self) -> &Path {
        &self.path
    }
}

unsafe fn resolve(library: &libloading::Library) -> Result<sys::Api, NdiError> {
    macro_rules! get {
        ($name:literal) => {{
            let symbol = unsafe { library.get(concat!($name, "\0").as_bytes()) }
                .map_err(|_| NdiError::Incompatible(concat!("missing ", $name).into()))?;
            *symbol
        }};
    }
    Ok(sys::Api {
        initialize: get!("NDIlib_initialize"),
        destroy: get!("NDIlib_destroy"),
        version: get!("NDIlib_version"),
        find_create_v2: get!("NDIlib_find_create_v2"),
        find_destroy: get!("NDIlib_find_destroy"),
        find_wait_for_sources: get!("NDIlib_find_wait_for_sources"),
        find_get_current_sources: get!("NDIlib_find_get_current_sources"),
        send_create: get!("NDIlib_send_create"),
        send_destroy: get!("NDIlib_send_destroy"),
        send_video_async_v2: get!("NDIlib_send_send_video_async_v2"),
        send_audio_v3: get!("NDIlib_send_send_audio_v3"),
        send_get_tally: get!("NDIlib_send_get_tally"),
        send_get_no_connections: get!("NDIlib_send_get_no_connections"),
        recv_create_v3: get!("NDIlib_recv_create_v3"),
        recv_destroy: get!("NDIlib_recv_destroy"),
        recv_capture_v3: get!("NDIlib_recv_capture_v3"),
        recv_free_video_v2: get!("NDIlib_recv_free_video_v2"),
        recv_free_audio_v3: get!("NDIlib_recv_free_audio_v3"),
        recv_free_metadata: get!("NDIlib_recv_free_metadata"),
        recv_set_tally: get!("NDIlib_recv_set_tally"),
        recv_get_performance: get!("NDIlib_recv_get_performance"),
        recv_get_no_connections: get!("NDIlib_recv_get_no_connections"),
    })
}

/// Where to look for the runtime, best first.
fn candidate_paths() -> Vec<PathBuf> {
    #[cfg(target_os = "windows")]
    const NAMES: &[&str] = &["Processing.NDI.Lib.x64.dll"];
    #[cfg(target_os = "macos")]
    const NAMES: &[&str] = &["libndi.dylib"];
    #[cfg(all(unix, not(target_os = "macos")))]
    const NAMES: &[&str] = &["libndi.so.6", "libndi.so"];

    let mut dirs: Vec<PathBuf> = Vec::new();
    if let Some(path) = std::env::var_os("ZYNKO_NDI_LIB") {
        return vec![PathBuf::from(path)];
    }
    // Next to the hub: where the Windows installer puts it.
    if let Some(dir) = std::env::current_exe()
        .ok()
        .and_then(|exe| exe.parent().map(Path::to_path_buf))
    {
        dirs.push(dir);
    }
    if let Some(dir) = std::env::var_os("NDI_RUNTIME_DIR_V6") {
        dirs.push(dir.into());
    }
    #[cfg(target_os = "windows")]
    if let Some(pf) = std::env::var_os("ProgramFiles") {
        let pf = PathBuf::from(pf);
        dirs.push(pf.join("NDI/NDI 6 Runtime/v6"));
        dirs.push(pf.join("NDI/NDI 6 Tools/Runtime"));
    }
    #[cfg(target_os = "macos")]
    {
        dirs.push("/usr/local/lib".into());
        dirs.push("/Library/NDI SDK for Apple/lib/macOS".into());
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        // The SDK checked into the repository, for development builds.
        dirs.push(
            PathBuf::from(env!("CARGO_MANIFEST_DIR"))
                .join("../../../app/third_party/ndi/linux/NDI SDK for Linux/lib/x86_64-linux-gnu"),
        );
        dirs.push("/usr/local/lib".into());
        dirs.push("/usr/lib".into());
    }

    let mut paths: Vec<PathBuf> = dirs
        .iter()
        .flat_map(|d| NAMES.iter().map(move |n| d.join(n)))
        .collect();
    // Finally let the system's own search find it.
    paths.extend(NAMES.iter().map(PathBuf::from));
    paths
}

pub(crate) fn c_string(s: &str) -> Result<std::ffi::CString, NdiError> {
    std::ffi::CString::new(s).map_err(|_| NdiError::InvalidName)
}
