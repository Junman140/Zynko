use serde::{Deserialize, Serialize};

/// Health telemetry the fake camera reports over the event bus.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct HealthState {
    pub battery: BatteryState,
    pub thermal: ThermalLevel,
    pub recording: bool,
    pub uptime_s: u64,
}

impl Default for HealthState {
    fn default() -> Self {
        Self {
            battery: BatteryState::default(),
            thermal: ThermalLevel::Nominal,
            recording: false,
            uptime_s: 0,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct BatteryState {
    pub percent: f64,
    pub charging: bool,
}

impl Default for BatteryState {
    fn default() -> Self {
        Self {
            percent: 100.0,
            charging: false,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ThermalLevel {
    Nominal,
    Fair,
    Serious,
    Critical,
}

impl HealthState {
    pub fn tick(&mut self, elapsed_s: u64, drain: bool) {
        self.uptime_s = self.uptime_s.saturating_add(elapsed_s);
        if drain && !self.battery.charging {
            self.battery.percent = (self.battery.percent - 0.5 * elapsed_s as f64).max(0.0);
        }
    }

    pub fn set_thermal(&mut self, level: ThermalLevel) {
        self.thermal = level;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_health_is_full_battery_and_nominal() {
        let health = HealthState::default();
        assert_eq!(health.battery.percent, 100.0);
        assert_eq!(health.thermal, ThermalLevel::Nominal);
        assert!(!health.recording);
    }

    #[test]
    fn tick_drains_battery_when_not_charging() {
        let mut health = HealthState::default();
        health.tick(10, true);
        assert_eq!(health.uptime_s, 10);
        assert!((health.battery.percent - 95.0).abs() < 1e-9);
    }

    #[test]
    fn tick_preserves_charge_when_charging() {
        let mut health = HealthState::default();
        health.battery.charging = true;
        health.tick(10, true);
        assert_eq!(health.battery.percent, 100.0);
    }

    #[test]
    fn thermal_level_round_trips() {
        let level = ThermalLevel::Serious;
        let value = serde_json::to_value(level).unwrap();
        assert_eq!(value, serde_json::json!("serious"));
        let back: ThermalLevel = serde_json::from_value(value).unwrap();
        assert_eq!(back, ThermalLevel::Serious);
    }
}
