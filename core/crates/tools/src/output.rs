use serde::{Deserialize, Serialize};

/// Output routing state the fake camera can report and toggle.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct OutputState {
    pub ndi: OutputStatus,
    pub ndi_hx: OutputStatus,
    pub usb_video: OutputStatus,
}

impl Default for OutputState {
    fn default() -> Self {
        Self {
            ndi: OutputStatus::Off,
            ndi_hx: OutputStatus::Off,
            usb_video: OutputStatus::Off,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum OutputStatus {
    Off,
    Starting,
    On,
    Error,
}

impl OutputState {
    pub fn set_ndi(&mut self, status: OutputStatus) {
        self.ndi = status;
    }

    pub fn set_ndi_hx(&mut self, status: OutputStatus) {
        self.ndi_hx = status;
    }

    pub fn set_usb_video(&mut self, status: OutputStatus) {
        self.usb_video = status;
    }

    /// Advance every Starting output one step toward On.
    pub fn tick(&mut self) {
        for status in [&mut self.ndi, &mut self.ndi_hx, &mut self.usb_video] {
            if *status == OutputStatus::Starting {
                *status = OutputStatus::On;
            }
        }
    }

    pub fn any_active(&self) -> bool {
        [self.ndi, self.ndi_hx, self.usb_video]
            .iter()
            .any(|status| matches!(status, OutputStatus::Starting | OutputStatus::On))
    }
}

/// The active look LUT applied by the fake camera, if any.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct LutState {
    pub name: String,
    pub sha256: String,
    pub intensity: f64,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_outputs_are_all_off() {
        let state = OutputState::default();
        assert_eq!(state.ndi, OutputStatus::Off);
        assert_eq!(state.ndi_hx, OutputStatus::Off);
        assert_eq!(state.usb_video, OutputStatus::Off);
        assert!(!state.any_active());
    }

    #[test]
    fn tick_promotes_starting_to_on() {
        let mut state = OutputState::default();
        state.set_ndi(OutputStatus::Starting);
        state.set_usb_video(OutputStatus::Starting);
        assert!(state.any_active());
        state.tick();
        assert_eq!(state.ndi, OutputStatus::On);
        assert_eq!(state.usb_video, OutputStatus::On);
        assert_eq!(state.ndi_hx, OutputStatus::Off);
    }

    #[test]
    fn starting_counts_as_active() {
        let mut state = OutputState::default();
        state.set_ndi_hx(OutputStatus::Starting);
        assert!(state.any_active());
    }
}
