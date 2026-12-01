#[cfg(any(target_os = "linux", target_os = "windows", target_os = "macos"))]
#[path = "ndi/desktop.rs"]
pub(crate) mod desktop;

#[cfg(all(
    test,
    any(target_os = "linux", target_os = "windows", target_os = "macos")
))]
#[path = "ndi/tests_desktop.rs"]
mod tests;
