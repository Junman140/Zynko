use serde::{Deserialize, Serialize};

/// Scripted fault and control events the fake camera can inject so
/// disconnect/reconnect and unsupported-control scenarios stay repeatable.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "event", rename_all = "snake_case")]
pub enum ScenarioEvent {
    /// Close the active hub connection and stop advertising for `duration_s`.
    Disconnect { duration_s: u64 },
    /// Bring the camera back online and resume advertising.
    Reconnect,
    /// Force the next command to fail with Unsupported on `field`.
    RejectNext { field: String },
    /// Flip the battery to the given percentage.
    Battery { percent: f64 },
    /// Set the thermal level.
    Thermal { level: crate::health::ThermalLevel },
    /// Toggle recording.
    Recording { on: bool },
    /// Advance the NDI output through Starting -> On.
    StartNdi,
}

/// A time-ordered list of scenario events the camera drains as time advances.
#[derive(Clone, Debug, Default)]
pub struct ScenarioScript {
    events: Vec<ScenarioEvent>,
    cursor: usize,
}

impl ScenarioScript {
    pub fn new(events: Vec<ScenarioEvent>) -> Self {
        Self { events, cursor: 0 }
    }

    pub fn push(&mut self, event: ScenarioEvent) {
        self.events.push(event);
    }

    pub fn is_exhausted(&self) -> bool {
        self.cursor >= self.events.len()
    }

    pub fn remaining(&self) -> usize {
        self.events.len().saturating_sub(self.cursor)
    }

    /// Pop the next scripted event, if any.
    pub fn pop_next_event(&mut self) -> Option<ScenarioEvent> {
        let event = self.events.get(self.cursor).cloned()?;
        self.cursor += 1;
        Some(event)
    }

    pub fn reset(&mut self) {
        self.cursor = 0;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::health::ThermalLevel;

    #[test]
    fn events_are_drained_in_order() {
        let mut script = ScenarioScript::new(vec![
            ScenarioEvent::Recording { on: true },
            ScenarioEvent::Battery { percent: 42.0 },
            ScenarioEvent::Disconnect { duration_s: 2 },
            ScenarioEvent::Reconnect,
        ]);
        assert_eq!(script.remaining(), 4);

        assert_eq!(
            script.pop_next_event(),
            Some(ScenarioEvent::Recording { on: true })
        );
        assert_eq!(
            script.pop_next_event(),
            Some(ScenarioEvent::Battery { percent: 42.0 })
        );
        assert_eq!(
            script.pop_next_event(),
            Some(ScenarioEvent::Disconnect { duration_s: 2 })
        );
        assert_eq!(script.pop_next_event(), Some(ScenarioEvent::Reconnect));
        assert_eq!(script.pop_next_event(), None);
        assert!(script.is_exhausted());
    }

    #[test]
    fn reset_replays_the_script() {
        let mut script = ScenarioScript::new(vec![ScenarioEvent::Thermal {
            level: ThermalLevel::Serious,
        }]);
        assert!(script.pop_next_event().is_some());
        assert!(script.is_exhausted());
        script.reset();
        assert!(!script.is_exhausted());
        assert!(script.pop_next_event().is_some());
    }

    #[test]
    fn push_appends_and_is_exhausted_at_start() {
        let mut script = ScenarioScript::default();
        assert!(script.is_exhausted());
        script.push(ScenarioEvent::StartNdi);
        assert_eq!(script.remaining(), 1);
        assert_eq!(script.pop_next_event(), Some(ScenarioEvent::StartNdi));
    }
}
