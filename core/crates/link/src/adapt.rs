//! Picks the largest picture each phone can keep up with.
//!
//! The hub measures how many frames a phone really delivers. A phone that
//! falls well short of the frame rate for three readings in a row is asked
//! for the next step down; one that has been steady for a long while is
//! asked to try the next step up again. A step that failed waits twice as
//! long before the next try, so a phone doesn't flip back and forth.
//!
//! Below 720p the steps lower only the bitrate: the phone applies that
//! live, with no restart and no gap. (Many phone cameras have no smaller
//! 16:9 size anyway.) A change of size, which restarts the phone's stream,
//! never happens while that camera is on Program: it waits until it's off.

use crate::StreamSettings;

/// Sizes to try, largest first, with a bitrate that suits each.
const LADDER: [(u32, u32); 4] = [(1080, 12_000), (720, 6_000), (720, 4_000), (720, 2_500)];

/// Below this share of the frame rate counts as falling short.
const SHORT: f32 = 0.85;
/// At or above this share counts as keeping up.
const STEADY: f32 = 0.97;
/// Readings in a row before stepping down.
const DOWN_AFTER: u32 = 3;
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
            let last = ladder.last().unwrap_or(start);
            if h < start.height || (h == last.height && kbps < last.bitrate_kbps) {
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
    ///
    /// `on_air`: the camera is on Program now. A step that changes the size
    /// waits until it isn't; a bitrate-only step goes ahead.
    pub fn observe(&mut self, fps: f32, on_air: bool) -> Option<StreamSettings> {
        if self.settling {
            self.settling = false;
            return None;
        }
        let target = self.current().fps as f32;
        if fps < target * SHORT {
            self.short += 1;
            self.steady = 0;
            if self.short >= DOWN_AFTER
                && self.level + 1 < self.ladder.len()
                && !(on_air && self.resizes(self.level + 1))
            {
                // This step failed: wait longer before trying it again.
                self.up_after[self.level] = self.up_after[self.level].saturating_mul(2);
                return Some(self.change(self.level + 1));
            }
        } else {
            self.short = 0;
            if fps >= target * STEADY {
                self.steady += 1;
                if self.level > 0
                    && self.steady >= self.up_after[self.level - 1]
                    && !(on_air && self.resizes(self.level - 1))
                {
                    return Some(self.change(self.level - 1));
                }
            }
        }
        None
    }

    /// Going to `level` changes the size or frame rate (a restart).
    fn resizes(&self, level: usize) -> bool {
        let (a, b) = (&self.ladder[self.level], &self.ladder[level]);
        a.width != b.width || a.height != b.height || a.fps != b.fps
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
    fn steps_down_to_720p_then_lowers_only_the_bitrate() {
        let mut a = StreamAdapter::new(&start());
        assert_eq!(
            a.observe(12.0, false),
            None,
            "first reading is the phone starting"
        );
        assert_eq!(a.observe(12.0, false), None);
        assert_eq!(
            a.observe(12.0, false),
            None,
            "two short readings aren't enough"
        );
        let s = a.observe(12.0, false).unwrap();
        assert_eq!((s.height, s.bitrate_kbps), (720, 6_000));
        a.observe(18.0, false); // settling
        for _ in 0..2 {
            a.observe(19.0, false);
        }
        let s = a.observe(20.0, false).unwrap();
        assert_eq!((s.width, s.height, s.bitrate_kbps), (1280, 720, 4_000));
        a.observe(30.0, false);
        for _ in 0..10 {
            assert_eq!(a.observe(30.0, false), None, "steady");
        }
        assert_eq!(a.current().height, 720);
    }

    #[test]
    fn no_size_change_while_on_air() {
        let mut a = StreamAdapter::new(&start());
        a.observe(10.0, true);
        for _ in 0..10 {
            assert_eq!(
                a.observe(10.0, true),
                None,
                "1080p to 720p waits while live"
            );
        }
        assert_eq!(
            a.observe(10.0, false).unwrap().height,
            720,
            "goes once off air"
        );
        a.observe(10.0, true); // settling
        a.observe(10.0, true);
        a.observe(10.0, true);
        let s = a.observe(10.0, true).unwrap();
        assert_eq!(
            (s.height, s.bitrate_kbps),
            (720, 4_000),
            "bitrate-only goes live"
        );
    }

    #[test]
    fn tries_the_step_up_again_later_and_waits_longer_after_a_failure() {
        let mut a = StreamAdapter::new(&start());
        a.observe(30.0, false);
        a.observe(10.0, false);
        a.observe(10.0, false);
        assert_eq!(a.observe(10.0, false).unwrap().height, 720);
        a.observe(30.0, false); // settling
        let mut n = 0;
        let up = loop {
            n += 1;
            if let Some(s) = a.observe(30.0, false) {
                break s;
            }
            assert!(n < 200);
        };
        assert_eq!(up.height, 1080);
        assert_eq!(n, 48);
    }

    #[test]
    fn never_goes_below_the_last_step() {
        let mut a = StreamAdapter::new(&start());
        for _ in 0..60 {
            a.observe(3.0, false);
        }
        assert_eq!((a.current().height, a.current().bitrate_kbps), (720, 2_500));
    }
}
