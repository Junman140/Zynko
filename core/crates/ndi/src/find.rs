//! Finding NDI sources on the network.

use std::ffi::CStr;
use std::sync::Arc;

use crate::{Ndi, NdiError, c_string, sys};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SourceInfo {
    /// The full NDI name, such as "STUDIO-PC (Zynko Program)".
    pub name: String,
    pub url: Option<String>,
}

pub struct Finder {
    ndi: Arc<Ndi>,
    instance: sys::Instance,
}

// NDI finder instances may be used from any thread.
unsafe impl Send for Finder {}

impl Finder {
    /// `extra_ips` lists machines to ask directly, for networks where
    /// discovery is blocked (comma separated).
    pub fn new(ndi: Arc<Ndi>, extra_ips: Option<&str>) -> Result<Self, NdiError> {
        let ips = extra_ips.map(c_string).transpose()?;
        let create = sys::FindCreate {
            show_local_sources: true,
            groups: std::ptr::null(),
            extra_ips: ips.as_ref().map_or(std::ptr::null(), |s| s.as_ptr()),
        };
        let instance = unsafe { (ndi.api.find_create_v2)(&create) };
        if instance.is_null() {
            return Err(NdiError::Create("finder"));
        }
        Ok(Self { ndi, instance })
    }

    /// Waits up to `wait_ms` for the list to change, then returns it.
    pub fn sources(&self, wait_ms: u32) -> Vec<SourceInfo> {
        unsafe { (self.ndi.api.find_wait_for_sources)(self.instance, wait_ms) };
        let mut count = 0u32;
        let list = unsafe { (self.ndi.api.find_get_current_sources)(self.instance, &mut count) };
        if list.is_null() {
            return Vec::new();
        }
        let text = |p: *const std::ffi::c_char| {
            (!p.is_null()).then(|| unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned())
        };
        (0..count as usize)
            .map(|i| unsafe { *list.add(i) })
            .filter_map(|s| {
                Some(SourceInfo {
                    name: text(s.name)?,
                    url: text(s.url),
                })
            })
            .collect()
    }
}

impl Drop for Finder {
    fn drop(&mut self) {
        unsafe { (self.ndi.api.find_destroy)(self.instance) };
    }
}
