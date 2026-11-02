use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

pub const MAX_PAIRING_ATTEMPTS: u8 = 5;
pub const PAIRING_LOCK_DURATION: Duration = Duration::from_secs(60);

#[derive(Clone, Debug)]
pub struct PairingLock {
    inner: Arc<Mutex<PairingLockState>>,
}

#[derive(Debug)]
struct PairingLockState {
    max_attempts: u8,
    lock_duration: Duration,
    failed_attempts: u8,
    locked_until: Option<Instant>,
}

impl Default for PairingLock {
    fn default() -> Self {
        Self::new(MAX_PAIRING_ATTEMPTS, PAIRING_LOCK_DURATION)
    }
}

impl PairingLock {
    pub fn new(max_attempts: u8, lock_duration: Duration) -> Self {
        Self {
            inner: Arc::new(Mutex::new(PairingLockState {
                max_attempts,
                lock_duration,
                failed_attempts: 0,
                locked_until: None,
            })),
        }
    }

    pub fn check(&self, now: Instant) -> Result<(), Duration> {
        let state = self.inner.lock().expect("pairing lock");
        match state.locked_until {
            Some(until) if until > now => Err(until - now),
            Some(_) | None => Ok(()),
        }
    }

    pub fn record_failure(&self, now: Instant) -> Option<Duration> {
        let mut state = self.inner.lock().expect("pairing lock");
        state.failed_attempts = state.failed_attempts.saturating_add(1);
        if state.failed_attempts >= state.max_attempts {
            state.locked_until = Some(now + state.lock_duration);
            state.failed_attempts = 0;
            Some(state.lock_duration)
        } else {
            None
        }
    }

    pub fn record_success(&self) {
        let mut state = self.inner.lock().expect("pairing lock");
        state.failed_attempts = 0;
        state.locked_until = None;
    }

    pub fn remaining_failures(&self) -> u8 {
        let state = self.inner.lock().expect("pairing lock");
        state.max_attempts.saturating_sub(state.failed_attempts)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn five_failures_lock_for_sixty_seconds() {
        let lock = PairingLock::default();
        let start = Instant::now();

        assert_eq!(lock.remaining_failures(), 5);
        for _ in 0..4 {
            assert_eq!(lock.record_failure(start), None);
            assert!(lock.check(start).is_ok());
        }

        let locked_for = lock.record_failure(start).expect("fifth failure locks");
        assert_eq!(locked_for, PAIRING_LOCK_DURATION);
        assert_eq!(lock.check(start), Err(PAIRING_LOCK_DURATION),);

        let after_lock = start + PAIRING_LOCK_DURATION + Duration::from_secs(1);
        assert!(lock.check(after_lock).is_ok());

        lock.record_success();
        assert_eq!(lock.remaining_failures(), MAX_PAIRING_ATTEMPTS);
        assert!(lock.check(start).is_ok());
    }
}
