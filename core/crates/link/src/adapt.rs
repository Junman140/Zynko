//! Picks the largest picture each phone can keep up with.
//!
//! The hub measures how many frames a phone really delivers. A phone that
//! falls well short of the frame rate for two readings in a row is asked
//! for the next size down; one that has been steady for a long while is
//! asked to try the next size up again. A size that failed waits twice as
//! long before the next try, so a phone doesn't flip back and forth.

use crate::StreamSettings;

/// Sizes to try, largest first, with a bitrate that suits each.
const LADDER: [(u32, u32); 4] = [(1080, 12_000), (720, 6_000), (540, 4_000), (360, 2_000)];

/// Below this share of the frame rate counts as falling short.
const SHORT: f32 = 0.85;
/// At or above this share counts as keeping up.
const STEADY: f32 = 0.97;
/// Readings in a row before stepping down.
const DOWN_AFTER: u32 = 2;
/// Steady readings before the first try of the next size up.
const UP_AFTER: u32 = 24;

#[derive(Clone, Debug)]
pub struct StreamAdapter {
    ladder: Vec<StreamSettings>,
    level: usize,
    short: u32,
    steady: u32,
    /// Steady readings needed before trying each level again.
    up_after: Vec<u32>,
    /// The reading right after a change is the phone restarting; skip it.
    settling: bool,
}

impl StreamAdapter {
    /// `start` is what the hub asks for first; the ladder runs from there
    /// down, keeping its frame rate, codec and key-frame spacing.
    pub fn new(start: &StreamSettings) -> Self {
        let mut ladder = vec![start.clone()];
        for (h, kbps) in LADDER {
            if h < start.height {
                ladder.push(StreamSettings {
                    width: h * 16 / 9,
                    height: h,
                    bitrate_kbps: kbps.min(start.bitrate_kbps),
                    ..start.clone()
                });
            }
        }
        let n = ladder.len();
        Self {
            ladder,
            level: 0,
            short: 0,
            steady: 0,
            up_after: vec![UP_AFTER; n],
            settling: true,
        }
    }

    pub fn current(&self) -> &StreamSettings {
        &self.ladder[self.level]
    }

    /// One reading: the frames a second the phone delivered over the last
    /// few seconds. Returns new settings to send when it's time to change.
    pub fn observe(&mut self, fps: f32) -> Option<StreamSettings> {
        if self.settling {
            self.settling = false;
            return None;
        }
        let target = self.current().fps as f32;
        if fps < target * SHORT {
            self.short += 1;
            self.steady = 0;
            if self.short >= DOWN_AFTER && self.level + 1 < self.ladder.len() {
                // This size failed: wait longer before trying it again.
                self.up_after[self.level] = self.up_after[self.level].saturating_mul(2);
                return Some(self.change(self.level + 1));
            }
        } else {
            self.short = 0;
            if fps >= target * STEADY {
                self.steady += 1;
                if self.level > 0 && self.steady >= self.up_after[self.level - 1] {
                    return Some(self.change(self.level - 1));
                }
            }
        }
        None
    }

    fn change(&mut self, level: usize) -> StreamSettings {
        self.level = level;
        self.short = 0;
        self.steady = 0;
        self.settling = true;
        self.current().clone()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn start() -> StreamSettings {
        StreamSettings {
            width: 1920,
            height: 1080,
            fps: 30,
            bitrate_kbps: 12_000,
            codec: "h264".into(),
            key_frame_s: 1,
        }
    }

    #[test]
    fn steps_down_to_a_size_the_phone_keeps_up_with() {
        let mut a = StreamAdapter::new(&start());
        assert_eq!(a.observe(12.0), None, "first reading is the phone starting");
        assert_eq!(a.observe(12.0), None, "one short reading isn't enough");
        assert_eq!(a.observe(12.0).unwrap().height, 720);
        assert_eq!(a.observe(18.0), None, "settling");
        a.observe(19.0);
        assert_eq!(a.observe(20.0).unwrap().height, 540);
        a.observe(30.0);
        for _ in 0..10 {
            assert_eq!(a.observe(30.0), None, "steady at 540p");
        }
        assert_eq!(a.current().height, 540);
        assert_eq!(a.current().bitrate_kbps, 4_000);
        assert_eq!(a.current().width, 960);
    }

    #[test]
    fn tries_the_size_up_again_later_and_waits_longer_after_a_failure() {
        let mut a = StreamAdapter::new(&start());
        a.observe(30.0);
        a.observe(10.0);
        assert_eq!(a.observe(10.0).unwrap().height, 720);
        a.observe(30.0); // settling
        // 1080p failed once, so it waits 2 x 24 steady readings.
        let mut n = 0;
        let up = loop {
            n += 1;
            if let Some(s) = a.observe(30.0) {
                break s;
            }
            assert!(n < 200);
        };
        assert_eq!(up.height, 1080);
        assert_eq!(n, 48);
    }

    #[test]
    fn never_goes_below_the_smallest_size() {
        let mut a = StreamAdapter::new(&start());
        for _ in 0..40 {
            a.observe(3.0);
        }
        assert_eq!(a.current().height, 360);
    }

    #[test]
    fn a_small_start_has_a_short_ladder() {
        let s = StreamSettings {
            width: 1280,
            height: 720,
            bitrate_kbps: 6_000,
            ..start()
        };
        let mut a = StreamAdapter::new(&s);
        a.observe(5.0);
        a.observe(5.0);
        assert_eq!(a.observe(5.0).unwrap().height, 540);
    }
}
