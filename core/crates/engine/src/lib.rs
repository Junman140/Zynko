//! Zynko hub media engine.
//!
//! The engine owns everything that touches frames: a drift-free frame clock on
//! its own thread, the switcher state machine, the compositor and the outputs.
//! The UI only sends [`Command`]s and reads snapshots, so a slow screen can never
//! stutter the program feed.

pub mod clock;
pub mod compositor;
pub mod engine;
pub mod frame;
#[cfg(feature = "gpu")]
pub mod gpu;
pub mod plan;
pub mod store;
pub mod switcher;
pub mod testsrc;

pub use clock::{FrameClock, FrameRate, SystemTimeSource, Tick, TimeSource};
pub use compositor::{Compositor, CpuCompositor, RenderedViews};
pub use engine::{Engine, EngineConfig, EngineStats, VideoSink};
pub use frame::VideoFrame;
#[cfg(feature = "gpu")]
pub use gpu::{GpuCompositor, GpuError};
pub use plan::{Crop, Layer, MultiviewTile, Plan, TileState};
pub use store::{InputStore, Sample};
pub use switcher::{Command, Switcher, Tally};

/// Stable identifier of one input (a phone, an NDI source, a capture card).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct InputId(pub u32);
