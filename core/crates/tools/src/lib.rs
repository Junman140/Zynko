pub mod backend;
pub mod camera;
pub mod health;
pub mod output;
pub mod pattern;
pub mod scenario;

pub use backend::ConfigurableBackend;
pub use camera::{FakeCamera, FakeCameraConfig, FakeCameraHandle, run_fake_camera};
pub use health::{BatteryState, HealthState};
pub use output::{OutputState, OutputStatus};
pub use pattern::{PatternFrame, TestPattern};
pub use scenario::{ScenarioEvent, ScenarioScript};
