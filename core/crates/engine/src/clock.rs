//! A drift-free frame clock.
//!
//! Frame `n` is due at exactly `origin + n * den / num` seconds, computed in
//! integer nanoseconds, so 29.97 fps stays exact over hours. When rendering
//! falls more than one frame behind, the clock skips ahead instead of rushing
//! to catch up, and counts the skipped frames.

use std::time::{Duration, Instant};

/// A frame rate as an exact fraction (for example 30000/1001).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct FrameRate {
    pub num: u32,
    pub den: u32,
}

impl FrameRate {
    pub const FPS_25: Self = Self { num: 25, den: 1 };
    pub const FPS_29_97: Self = Self {
        num: 30000,
        den: 1001,
    };
    pub const FPS_30: Self = Self { num: 30, den: 1 };
    pub const FPS_50: Self = Self { num: 50, den: 1 };
    pub const FPS_59_94: Self = Self {
        num: 60000,
        den: 1001,
    };
    pub const FPS_60: Self = Self { num: 60, den: 1 };

    /// Returns `None` for a zero numerator or denominator.
    pub fn new(num: u32, den: u32) -> Option<Self> {
        (num > 0 && den > 0).then_some(Self { num, den })
    }

    /// Exact time from the origin at which frame `index` is due.
    pub fn time_of(self, index: u64) -> Duration {
        let ns = index as u128 * 1_000_000_000u128 * self.den as u128 / self.num as u128;
        Duration::from_nanos(ns as u64)
    }

    /// The frame that is due at `elapsed` after the origin (rounded down).
    pub fn index_at(self, elapsed: Duration) -> u64 {
        (elapsed.as_nanos() * self.num as u128 / (1_000_000_000u128 * self.den as u128)) as u64
    }

    /// Length of one frame, rounded down to whole nanoseconds.
    pub fn frame_duration(self) -> Duration {
        self.time_of(1)
    }

    pub fn as_f64(self) -> f64 {
        self.num as f64 / self.den as f64
    }
}

/// Where the clock reads time and how it waits. Tests swap in a fake.
pub trait TimeSource {
    fn now(&self) -> Duration;
    fn sleep_until(&self, deadline: Duration);
}

/// The real clock: sleeps most of the gap, then spins the last ~1 ms so a
/// coarse OS timer (15.6 ms steps on Windows) cannot make frames late.
#[derive(Clone, Copy, Debug)]
pub struct SystemTimeSource {
    start: Instant,
}

impl SystemTimeSource {
    pub fn new() -> Self {
        Self {
            start: Instant::now(),
        }
    }
}

impl Default for SystemTimeSource {
    fn default() -> Self {
        Self::new()
    }
}

impl TimeSource for SystemTimeSource {
    fn now(&self) -> Duration {
        self.start.elapsed()
    }

    fn sleep_until(&self, deadline: Duration) {
        loop {
            let now = self.now();
            if now >= deadline {
                return;
            }
            let remaining = deadline - now;
            if remaining > Duration::from_millis(2) {
                std::thread::sleep(remaining - Duration::from_millis(1));
            } else if remaining > Duration::from_micros(200) {
                std::thread::yield_now();
            } else {
                std::hint::spin_loop();
            }
        }
    }
}

/// One frame period handed out by [`FrameClock::wait`].
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Tick {
    /// Frame number since the clock (re)started.
    pub index: u64,
    /// When this frame was due, from the time source's origin.
    pub due: Duration,
    /// Frames skipped just before this one because rendering fell behind.
    pub skipped: u64,
}

pub struct FrameClock<T: TimeSource> {
    rate: FrameRate,
    time: T,
    origin: Duration,
    next_index: u64,
    skipped_total: u64,
}

impl<T: TimeSource> FrameClock<T> {
    pub fn new(rate: FrameRate, time: T) -> Self {
        let origin = time.now();
        Self {
            rate,
            time,
            origin,
            next_index: 0,
            skipped_total: 0,
        }
    }

    pub fn rate(&self) -> FrameRate {
        self.rate
    }

    pub fn time(&self) -> &T {
        &self.time
    }

    pub fn skipped_total(&self) -> u64 {
        self.skipped_total
    }

    /// Changes the rate and restarts frame numbering from now.
    pub fn set_rate(&mut self, rate: FrameRate) {
        self.rate = rate;
        self.origin = self.time.now();
        self.next_index = 0;
    }

    /// Waits until the next frame is due and returns it.
    pub fn wait(&mut self) -> Tick {
        let mut due = self.origin + self.rate.time_of(self.next_index);
        let now = self.time.now();
        let mut skipped = 0;
        if now >= due + self.rate.frame_duration() {
            let current = self.rate.index_at(now - self.origin);
            skipped = current - self.next_index;
            self.next_index = current;
            due = self.origin + self.rate.time_of(current);
        } else if now < due {
            self.time.sleep_until(due);
        }
        let tick = Tick {
            index: self.next_index,
            due,
            skipped,
        };
        self.next_index += 1;
        self.skipped_total += skipped;
        tick
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use std::cell::Cell;

    /// Fake time: sleeping jumps straight to the deadline.
    #[derive(Default)]
    pub struct FakeTime {
        pub now: Cell<Duration>,
    }

    impl FakeTime {
        pub fn advance(&self, by: Duration) {
            self.now.set(self.now.get() + by);
        }
    }

    impl TimeSource for FakeTime {
        fn now(&self) -> Duration {
            self.now.get()
        }
        fn sleep_until(&self, deadline: Duration) {
            if deadline > self.now.get() {
                self.now.set(deadline);
            }
        }
    }

    #[test]
    fn ntsc_rate_has_no_drift_after_an_hour() {
        let rate = FrameRate::FPS_29_97;
        // Every 30000 frames is exactly 1001 s, however long it runs.
        assert_eq!(rate.time_of(30_000), Duration::from_secs(1001));
        assert_eq!(rate.time_of(30_000 * 4), Duration::from_secs(4004));
        assert_eq!(rate.index_at(Duration::from_secs(3600)), 107_892);
    }

    #[test]
    fn waits_hit_each_deadline_exactly() {
        let mut clock = FrameClock::new(FrameRate::FPS_30, FakeTime::default());
        for expected in 0..90u64 {
            let tick = clock.wait();
            assert_eq!(tick.index, expected);
            assert_eq!(tick.skipped, 0);
            assert_eq!(clock.time().now(), FrameRate::FPS_30.time_of(expected));
        }
    }

    #[test]
    fn a_slow_frame_inside_its_period_is_not_a_skip() {
        let mut clock = FrameClock::new(FrameRate::FPS_25, FakeTime::default());
        clock.wait();
        clock.time().advance(Duration::from_millis(30)); // under one 40 ms frame
        let tick = clock.wait();
        assert_eq!((tick.index, tick.skipped), (1, 0));
    }

    #[test]
    fn falling_far_behind_skips_forward_and_counts() {
        let mut clock = FrameClock::new(FrameRate::FPS_25, FakeTime::default());
        clock.wait(); // frame 0 at 0 ms
        clock.time().advance(Duration::from_millis(130)); // frames 1..3 missed
        let tick = clock.wait();
        assert_eq!(tick.index, 3);
        assert_eq!(tick.skipped, 2);
        assert_eq!(clock.skipped_total(), 2);
        assert_eq!(clock.wait().index, 4);
    }

    #[test]
    fn rate_change_restarts_numbering() {
        let mut clock = FrameClock::new(FrameRate::FPS_30, FakeTime::default());
        clock.wait();
        clock.wait();
        clock.set_rate(FrameRate::FPS_50);
        assert_eq!(clock.wait().index, 0);
        assert_eq!(clock.rate(), FrameRate::FPS_50);
    }
}
