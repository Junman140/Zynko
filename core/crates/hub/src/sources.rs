//! Wired cameras (capture cards, webcams) and NDI sources as hub inputs,
//! and the background look-out that lists what can be added.

use std::collections::HashMap;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use parking_lot::Mutex;
use zynko_audio::SoundInput;
use zynko_capture::device::WiredCamera;
use zynko_ndi::{Finder, Ndi, Receiver};

use crate::state::{AvailableSource, InputKind};

/// First input number used for wired and NDI inputs, so they never clash
/// with phone camera numbers.
pub const FIRST_EXTRA: u32 = 50;

pub enum Feed {
    Wired(WiredCamera),
    Ndi(Arc<Receiver>),
}

pub struct ExtraInput {
    pub name: String,
    pub kind: InputKind,
    /// What identifies the source: the device index or the NDI name.
    pub key: String,
    pub feed: Feed,
    pub sound: Option<SoundInput>,
    pub frames: Arc<std::sync::atomic::AtomicU64>,
    pub last_frames: u64,
    pub last_at: Instant,
    pub fps: f32,
    pub height: u32,
}

/// Lists capture devices and NDI sources every few seconds.
pub struct LookOut {
    pub found: Arc<Mutex<Vec<AvailableSource>>>,
    stop: Arc<AtomicBool>,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl LookOut {
    pub fn start(ndi: Arc<Ndi>) -> Self {
        let found: Arc<Mutex<Vec<AvailableSource>>> = Arc::default();
        let stop = Arc::new(AtomicBool::new(false));
        let thread = std::thread::Builder::new()
            .name("zynko-lookout".into())
            .spawn({
                let (found, stop) = (found.clone(), stop.clone());
                move || {
                    let finder = Finder::new(ndi, None).ok();
                    let mut next_devices = Instant::now();
                    let mut devices: Vec<AvailableSource> = Vec::new();
                    while !stop.load(Ordering::Relaxed) {
                        if Instant::now() >= next_devices {
                            devices = zynko_capture::device::list()
                                .into_iter()
                                .map(|d| AvailableSource {
                                    kind: InputKind::Capture,
                                    key: d.index.to_string(),
                                    name: d.name,
                                    info: if d.description.is_empty() {
                                        "Plugged into this PC".into()
                                    } else {
                                        d.description
                                    },
                                })
                                .collect();
                            next_devices = Instant::now() + Duration::from_secs(5);
                        }
                        let ndi: Vec<AvailableSource> = finder
                            .as_ref()
                            .map(|f| f.sources(1000))
                            .unwrap_or_else(|| {
                                std::thread::sleep(Duration::from_secs(1));
                                Vec::new()
                            })
                            .into_iter()
                            // Leave out this hub's own outputs.
                            .filter(|s| !is_own_output(&s.name))
                            .map(|s| AvailableSource {
                                kind: InputKind::Ndi,
                                info: ndi_machine(&s.name),
                                name: ndi_short_name(&s.name),
                                key: s.name,
                            })
                            .collect();
                        let mut all = devices.clone();
                        all.extend(ndi);
                        *found.lock() = all;
                    }
                }
            })
            .expect("look-out thread");
        Self {
            found,
            stop,
            thread: Some(thread),
        }
    }
}

impl Drop for LookOut {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

/// "STUDIO-PC (Zynko Program)" is ours; so is any "Zynko CAM n".
pub fn is_own_output(full: &str) -> bool {
    let short = ndi_short_name(full);
    short == "Zynko Program" || short.starts_with("Zynko CAM ")
}

/// The part in brackets: "STUDIO-PC (Slides)" → "Slides".
pub fn ndi_short_name(full: &str) -> String {
    match (full.find('('), full.rfind(')')) {
        (Some(a), Some(b)) if b > a => full[a + 1..b].trim().to_string(),
        _ => full.to_string(),
    }
}

/// The machine part: "STUDIO-PC (Slides)" → "NDI from STUDIO-PC".
pub fn ndi_machine(full: &str) -> String {
    match full.find('(') {
        Some(a) if a > 0 => format!("NDI from {}", full[..a].trim()),
        _ => "NDI on the network".into(),
    }
}

/// The lowest free input number from [`FIRST_EXTRA`].
pub fn next_free(used: &HashMap<u32, ExtraInput>) -> u32 {
    (FIRST_EXTRA..)
        .find(|n| !used.contains_key(n))
        .unwrap_or(FIRST_EXTRA)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ndi_names() {
        assert_eq!(ndi_short_name("STUDIO-PC (Slides)"), "Slides");
        assert_eq!(ndi_machine("STUDIO-PC (Slides)"), "NDI from STUDIO-PC");
        assert!(is_own_output("HUB (Zynko Program)"));
        assert!(is_own_output("HUB (Zynko CAM 2)"));
        assert!(!is_own_output("HUB (Keyboard cam)"));
        assert_eq!(ndi_short_name("odd name"), "odd name");
    }
}
