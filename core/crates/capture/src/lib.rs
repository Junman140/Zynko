//! Wired cameras: capture cards (HDMI or SDI into USB or PCIe) and webcams.
//! Each shows up to the hub as an input like any phone or NDI source.
//!
//! The pixel conversions are always built and tested; talking to the
//! devices needs the `devices` feature (Media Foundation on Windows).

pub mod convert;
#[cfg(feature = "devices")]
pub mod device;
