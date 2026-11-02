use std::time::Duration;

/// Reconnect delays from Part 6.6 rule 5: 1, 2, 4, 8, then capped at 10 seconds.
#[derive(Debug)]
pub struct ExponentialBackoff {
    attempt: u32,
    base: Duration,
    max: Duration,
}

impl Default for ExponentialBackoff {
    fn default() -> Self {
        Self::new()
    }
}

impl ExponentialBackoff {
    pub fn new() -> Self {
        Self {
            attempt: 0,
            base: Duration::from_secs(1),
            max: Duration::from_secs(10),
        }
    }

    pub fn with_bounds(base: Duration, max: Duration) -> Self {
        Self {
            attempt: 0,
            base,
            max,
        }
    }

    pub fn next_delay(&mut self) -> Duration {
        let shift = self.attempt.min(16);
        let delay = self.base.saturating_mul(1u32 << shift).min(self.max);
        self.attempt = self.attempt.saturating_add(1);
        delay
    }

    pub fn reset(&mut self) {
        self.attempt = 0;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn delays_follow_one_two_four_eight_then_cap_at_ten_seconds() {
        let mut backoff = ExponentialBackoff::new();
        let expected = [1, 2, 4, 8, 10, 10, 10];
        for seconds in expected {
            assert_eq!(backoff.next_delay(), Duration::from_secs(seconds));
        }

        backoff.reset();
        assert_eq!(backoff.next_delay(), Duration::from_secs(1));
    }
}
