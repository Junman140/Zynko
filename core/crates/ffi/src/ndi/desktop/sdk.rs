use super::*;
use std::ffi::{CStr, CString};
use std::path::{Path, PathBuf};

use crate::api::ndi::NdiSource;

static API: OnceLock<Result<NdiApi, String>> = OnceLock::new();

// Function-table slots from the append-only NDIlib_v6_3 table in
// Processing.NDI.DynamicLoad.h (NDI SDK 6.3.2). NDIlib_v5_load and
// NDIlib_v6_load return compatible prefixes of this table.
const SLOT_INITIALIZE: usize = 0;
const SLOT_FIND_CREATE_V2: usize = 5;
const SLOT_FIND_DESTROY: usize = 6;
const SLOT_SEND_CREATE: usize = 8;
const SLOT_SEND_DESTROY: usize = 9;
const SLOT_RECV_DESTROY: usize = 23;
const SLOT_RECV_FREE_VIDEO_V2: usize = 47;
const SLOT_RECV_FREE_AUDIO_V2: usize = 48;
const SLOT_RECV_CAPTURE_V2: usize = 49;
const SLOT_SEND_VIDEO_V2: usize = 50;
const SLOT_SEND_AUDIO_V2: usize = 52;
const SLOT_RECV_CREATE_V3: usize = 84;
const SLOT_SEND_GET_SOURCE_NAME: usize = 95;
const SLOT_FIND_WAIT_FOR_SOURCES: usize = 42;
const SLOT_FIND_GET_CURRENT_SOURCES: usize = 43;

pub(super) struct DynamicLibrary(*mut c_void);

impl DynamicLibrary {
    fn as_ptr(&self) -> *mut c_void {
        self.0
    }
}

impl Drop for DynamicLibrary {
    fn drop(&mut self) {
        unsafe { close_library(self.0) };
    }
}

fn candidate_paths() -> Vec<PathBuf> {
    let mut paths = Vec::new();
    if let Some(path) = std::env::var_os("NDI_LIB_PATH") {
        paths.push(PathBuf::from(path));
    }
    if let Some(root) = std::env::var_os("NDI_SDK_ROOT") {
        let root = PathBuf::from(root);
        #[cfg(target_os = "linux")]
        {
            for architecture in [
                "x86_64-linux-gnu",
                "i686-linux-gnu",
                "aarch64-rpi4-linux-gnueabi",
            ] {
                add_linux_library_candidates(&mut paths, &root.join("lib").join(architecture));
            }
        }
        #[cfg(target_os = "windows")]
        {
            paths.push(root.join("Processing.NDI.Lib.x64.dll"));
            paths.push(root.join("lib/Processing.NDI.Lib.x64.dll"));
            paths.push(root.join("Bin/x64/Processing.NDI.Lib.x64.dll"));
        }
        #[cfg(target_os = "macos")]
        {
            paths.push(root.join("lib/macOS/libndi.dylib"));
            paths.push(root.join("lib/libndi.dylib"));
        }
    }
    #[cfg(target_os = "linux")]
    {
        let sdk_lib = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../../../app/third_party/ndi/linux/NDI SDK for Linux/lib/x86_64-linux-gnu");
        add_linux_library_candidates(&mut paths, &sdk_lib);
        if let Some(folder) = std::env::var_os("NDI_RUNTIME_DIR_V6") {
            add_linux_library_candidates(&mut paths, &PathBuf::from(folder));
        }
    }
    #[cfg(target_os = "windows")]
    {
        if let Some(folder) = std::env::var_os("NDI_RUNTIME_DIR_V6") {
            paths.push(PathBuf::from(folder).join("Processing.NDI.Lib.x64.dll"));
        }
        if let Some(program_files) = std::env::var_os("ProgramFiles") {
            for runtime in [
                "NDI/NDI 6 Runtime/v6",
                "NDI/NDI 6 Tools/Runtime",
                "NDI/NDI 6 Tools/Runtime/v6",
                "NDI/NDI 5 Runtime",
            ] {
                paths.push(
                    PathBuf::from(&program_files)
                        .join(runtime)
                        .join("Processing.NDI.Lib.x64.dll"),
                );
            }
        }
        if let Some(path) = std::env::var_os("PATH") {
            paths.extend(
                std::env::split_paths(&path)
                    .map(|directory| directory.join("Processing.NDI.Lib.x64.dll")),
            );
        }
    }
    #[cfg(target_os = "macos")]
    {
        if let Some(folder) = std::env::var_os("NDI_RUNTIME_DIR_V6") {
            paths.push(PathBuf::from(folder).join("libndi.dylib"));
        }
        paths.push(PathBuf::from("/usr/local/lib/libndi.dylib"));
        paths.push(PathBuf::from(
            "/Library/NDI SDK for Apple/lib/macOS/libndi.dylib",
        ));
        paths.push(PathBuf::from("libndi.dylib"));
    }
    #[cfg(target_os = "linux")]
    paths.push(PathBuf::from("libndi.so.6"));
    #[cfg(target_os = "linux")]
    paths.push(PathBuf::from("libndi.so"));
    paths
}

#[cfg(target_os = "linux")]
fn add_linux_library_candidates(paths: &mut Vec<PathBuf>, directory: &Path) {
    for filename in ["libndi.so.6", "libndi.so"] {
        paths.push(directory.join(filename));
    }
    let Ok(entries) = std::fs::read_dir(directory) else {
        return;
    };
    let mut versioned = entries
        .filter_map(Result::ok)
        .map(|entry| entry.path())
        .filter(|path| {
            path.file_name()
                .is_some_and(|name| name.to_string_lossy().starts_with("libndi.so."))
        })
        .collect::<Vec<_>>();
    versioned.sort_by_key(|path| library_version(path));
    paths.extend(versioned.into_iter().rev());
}

#[cfg(target_os = "linux")]
fn library_version(path: &Path) -> Vec<u64> {
    path.file_name()
        .and_then(|name| name.to_str())
        .and_then(|name| name.strip_prefix("libndi.so."))
        .map(|version| {
            version
                .split('.')
                .filter_map(|part| part.parse().ok())
                .collect()
        })
        .unwrap_or_default()
}

#[cfg(unix)]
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

#[cfg(windows)]
#[link(name = "kernel32")]
unsafe extern "system" {
    fn LoadLibraryExW(name: *const u16, file: *mut c_void, flags: u32) -> *mut c_void;
    fn GetProcAddress(module: *mut c_void, name: *const c_char) -> *mut c_void;
    fn FreeLibrary(module: *mut c_void) -> i32;
    fn GetLastError() -> u32;
}

#[cfg(windows)]
fn dl_error() -> String {
    format!("Windows loader error {}", unsafe { GetLastError() })
}

#[cfg(unix)]
fn open_library(path: &Path) -> Result<DynamicLibrary, String> {
    use std::os::unix::ffi::OsStrExt;
    let c_path = CString::new(path.as_os_str().as_bytes())
        .map_err(|_| "NDI library path contains a NUL byte".to_string())?;
    let library = unsafe { libc::dlopen(c_path.as_ptr(), libc::RTLD_NOW | libc::RTLD_LOCAL) };
    if library.is_null() {
        Err(dl_error())
    } else {
        Ok(DynamicLibrary(library))
    }
}

#[cfg(windows)]
fn open_library(path: &Path) -> Result<DynamicLibrary, String> {
    use std::os::windows::ffi::OsStrExt;
    let wide_path = path
        .as_os_str()
        .encode_wide()
        .chain(Some(0))
        .collect::<Vec<_>>();
    const LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR: u32 = 0x0000_0100;
    const LOAD_LIBRARY_SEARCH_DEFAULT_DIRS: u32 = 0x0000_1000;
    let library = unsafe {
        LoadLibraryExW(
            wide_path.as_ptr(),
            std::ptr::null_mut(),
            LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS,
        )
    };
    if library.is_null() {
        Err(dl_error())
    } else {
        Ok(DynamicLibrary(library))
    }
}

#[cfg(unix)]
unsafe fn get_symbol(library: &DynamicLibrary, name: *const c_char) -> *mut c_void {
    unsafe { libc::dlsym(library.as_ptr(), name) }
}

#[cfg(windows)]
unsafe fn get_symbol(library: &DynamicLibrary, name: *const c_char) -> *mut c_void {
    unsafe { GetProcAddress(library.as_ptr(), name) }
}

#[cfg(unix)]
unsafe fn close_library(library: *mut c_void) {
    unsafe { libc::dlclose(library) };
}

#[cfg(windows)]
unsafe fn close_library(library: *mut c_void) {
    unsafe { FreeLibrary(library) };
}

type LoadFunctionTableFn = unsafe extern "C" fn() -> *const *const c_void;

unsafe fn function_from_pointer<T: Copy>(pointer: *const c_void, name: &str) -> Result<T, String> {
    if pointer.is_null() {
        return Err(format!("NDI function {name} is missing"));
    }
    if std::mem::size_of::<T>() != std::mem::size_of::<*const c_void>() {
        return Err(format!("NDI function pointer size mismatch for {name}"));
    }
    Ok(unsafe { std::mem::transmute_copy(&pointer) })
}

unsafe fn table_function<T: Copy>(
    table: *const *const c_void,
    slot: usize,
    name: &str,
) -> Result<T, String> {
    if table.is_null() {
        return Err("NDI function table is null".to_string());
    }
    // SAFETY: the table is supplied by the SDK loader and each slot is a
    // function pointer. The fixed slot indexes are covered by the v5 API
    // prefix and were checked against the SDK 6.3.2 DynamicLoad header.
    let pointer = unsafe { *table.add(slot) };
    unsafe { function_from_pointer(pointer, name) }
}

pub(super) fn api() -> Result<&'static NdiApi, String> {
    match API.get_or_init(load_api) {
        Ok(api) => Ok(api),
        Err(error) => Err(error.clone()),
    }
}

fn load_api() -> Result<NdiApi, String> {
    let mut last_error = None;
    for path in candidate_paths() {
        let library = match open_library(&path) {
            Ok(library) => library,
            Err(error) => {
                last_error = Some(format!("{}: {error}", path.display()));
                continue;
            }
        };

        match load_api_from_library(library) {
            Ok(api) => return Ok(api),
            Err(error) => last_error = Some(format!("{}: {error}", path.display())),
        }
    }
    Err(last_error.unwrap_or_else(|| "NDI SDK library was not found".to_string()))
}

fn load_api_from_library(library: DynamicLibrary) -> Result<NdiApi, String> {
    let mut last_error = None;
    let mut table = std::ptr::null();
    for name in [c"NDIlib_v6_3_load", c"NDIlib_v6_load", c"NDIlib_v5_load"] {
        // SAFETY: names are nul-terminated C strings and library remains alive.
        let pointer = unsafe { get_symbol(&library, name.as_ptr()) };
        if pointer.is_null() {
            continue;
        }
        // SAFETY: the official NDI loader exports each version function with
        // signature `const NDIlib_vN* NDIlib_vN_load(void)`.
        let load: LoadFunctionTableFn =
            unsafe { function_from_pointer(pointer, name.to_str().unwrap_or("NDIlib_load"))? };
        table = unsafe { load() };
        if !table.is_null() {
            break;
        }
        last_error = Some(format!(
            "{} returned a null function table",
            name.to_string_lossy()
        ));
    }
    if table.is_null() {
        return Err(last_error.unwrap_or_else(|| {
            "NDIlib_v6_3_load, NDIlib_v6_load, and NDIlib_v5_load are missing".to_string()
        }));
    }

    let find_create = unsafe { table_function(table, SLOT_FIND_CREATE_V2, "find_create_v2")? };
    let find_destroy = unsafe { table_function(table, SLOT_FIND_DESTROY, "find_destroy")? };
    let find_wait =
        unsafe { table_function(table, SLOT_FIND_WAIT_FOR_SOURCES, "find_wait_for_sources")? };
    let find_get_sources = unsafe {
        table_function(
            table,
            SLOT_FIND_GET_CURRENT_SOURCES,
            "find_get_current_sources",
        )?
    };
    let send_create = unsafe { table_function(table, SLOT_SEND_CREATE, "send_create")? };
    let send_destroy = unsafe { table_function(table, SLOT_SEND_DESTROY, "send_destroy")? };
    let send_video = unsafe { table_function(table, SLOT_SEND_VIDEO_V2, "send_send_video_v2")? };
    let send_audio = unsafe { table_function(table, SLOT_SEND_AUDIO_V2, "send_send_audio_v2")? };
    let send_get_source_name =
        unsafe { table_function(table, SLOT_SEND_GET_SOURCE_NAME, "send_get_source_name")? };
    let recv_create = unsafe { table_function(table, SLOT_RECV_CREATE_V3, "recv_create_v3")? };
    let recv_destroy = unsafe { table_function(table, SLOT_RECV_DESTROY, "recv_destroy")? };
    let recv_capture = unsafe { table_function(table, SLOT_RECV_CAPTURE_V2, "recv_capture_v2")? };
    let recv_free_video =
        unsafe { table_function(table, SLOT_RECV_FREE_VIDEO_V2, "recv_free_video_v2")? };
    let recv_free_audio =
        unsafe { table_function(table, SLOT_RECV_FREE_AUDIO_V2, "recv_free_audio_v2")? };
    let initialize: InitializeFn = unsafe { table_function(table, SLOT_INITIALIZE, "initialize")? };

    if !unsafe { initialize() } {
        return Err("NDI initialization failed".to_string());
    }

    Ok(NdiApi {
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
    })
}

pub(super) fn read_c_string(value: *const c_char) -> String {
    if value.is_null() {
        String::new()
    } else {
        unsafe { CStr::from_ptr(value).to_string_lossy().into_owned() }
    }
}

pub(crate) fn sdk_error() -> Option<String> {
    api().err()
}

#[cfg(test)]
mod tests {
    use super::*;

    unsafe extern "C" fn initialize_stub() -> bool {
        true
    }

    #[test]
    fn resolves_a_function_from_the_ndi_function_table() {
        let mut table = [std::ptr::null(); SLOT_SEND_GET_SOURCE_NAME + 1];
        table[SLOT_INITIALIZE] = initialize_stub as *const () as *const c_void;
        let initialize: InitializeFn =
            unsafe { table_function(table.as_ptr(), SLOT_INITIALIZE, "initialize") }.unwrap();
        assert!(unsafe { initialize() });
    }

    #[test]
    fn rejects_missing_function_table_slots() {
        let table = [std::ptr::null(); SLOT_INITIALIZE + 1];
        let result = unsafe {
            table_function::<InitializeFn>(table.as_ptr(), SLOT_INITIALIZE, "initialize")
        };
        assert_eq!(result.unwrap_err(), "NDI function initialize is missing");
    }

    #[test]
    fn required_api_slots_match_the_ndi_v6_3_table_prefix() {
        assert_eq!(SLOT_INITIALIZE, 0);
        assert_eq!(SLOT_FIND_CREATE_V2, 5);
        assert_eq!(SLOT_FIND_DESTROY, 6);
        assert_eq!(SLOT_SEND_CREATE, 8);
        assert_eq!(SLOT_SEND_DESTROY, 9);
        assert_eq!(SLOT_RECV_DESTROY, 23);
        assert_eq!(SLOT_RECV_FREE_VIDEO_V2, 47);
        assert_eq!(SLOT_RECV_FREE_AUDIO_V2, 48);
        assert_eq!(SLOT_RECV_CAPTURE_V2, 49);
        assert_eq!(SLOT_SEND_VIDEO_V2, 50);
        assert_eq!(SLOT_SEND_AUDIO_V2, 52);
        assert_eq!(SLOT_RECV_CREATE_V3, 84);
        assert_eq!(SLOT_SEND_GET_SOURCE_NAME, 95);
        assert_eq!(SLOT_FIND_WAIT_FOR_SOURCES, 42);
        assert_eq!(SLOT_FIND_GET_CURRENT_SOURCES, 43);
    }

    #[test]
    #[cfg(target_pointer_width = "64")]
    fn native_ndi_struct_layout_matches_the_64_bit_vendor_abi() {
        use std::mem::{offset_of, size_of};

        assert_eq!(size_of::<FindCreate>(), 24);
        assert_eq!(size_of::<NativeSource>(), 16);
        assert_eq!(offset_of!(NativeSource, url_address), 8);
        assert_eq!(size_of::<SendCreate>(), 24);
        assert_eq!(size_of::<RecvCreateV3>(), 40);
        assert_eq!(offset_of!(RecvCreateV3, receiver_name), 32);
        assert_eq!(size_of::<NativeVideoFrameV2>(), 72);
        assert_eq!(offset_of!(NativeVideoFrameV2, data), 40);
        assert_eq!(offset_of!(NativeVideoFrameV2, metadata), 56);
        assert_eq!(offset_of!(NativeVideoFrameV2, timestamp), 64);
        assert_eq!(size_of::<NativeAudioFrameV2>(), 56);
        assert_eq!(offset_of!(NativeAudioFrameV2, data), 24);
        assert_eq!(offset_of!(NativeAudioFrameV2, metadata), 40);
        assert_eq!(offset_of!(NativeAudioFrameV2, timestamp), 48);
    }

    #[test]
    #[cfg(target_os = "linux")]
    fn sorts_versioned_linux_runtime_names_numerically() {
        assert!(
            library_version(Path::new("libndi.so.6.10.0"))
                > library_version(Path::new("libndi.so.6.9.12"))
        );
    }
}

pub(crate) fn list_sources(timeout_ms: u32) -> Result<Vec<NdiSource>, String> {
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
