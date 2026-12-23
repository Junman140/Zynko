//! Latest frame per input, written by input threads and read by the render
//! thread. A dropout holds the last picture instead of flashing black; only
//! after `hold` with no frame does the input count as lost.

use std::collections::HashMap;
use std::sync::Arc;
use std::time::Duration;

use parking_lot::Mutex;

use crate::InputId;
use crate::frame::VideoFrame;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Sample {
    /// A frame arrived within `stale_after`.
    Fresh(Arc<VideoFrame>),
    /// No new frame lately: the last one is held on screen.
    Held(Arc<VideoFrame>),
    /// Nothing for longer than `hold`, or never: show the "no signal" slate.
    Lost,
}

impl Sample {
    pub fn frame(&self) -> Option<&Arc<VideoFrame>> {
        match self {
            Sample::Fresh(f) | Sample::Held(f) => Some(f),
            Sample::Lost => None,
        }
    }
}

struct Slot {
    frame: Arc<VideoFrame>,
    received: Duration,
    count: u64,
}

pub struct InputStore {
    slots: Mutex<HashMap<InputId, Slot>>,
    stale_after: Duration,
    hold: Duration,
}

impl InputStore {
    pub fn new(stale_after: Duration, hold: Duration) -> Self {
        Self {
            slots: Mutex::new(HashMap::new()),
            stale_after,
            hold,
        }
    }

    /// Stores the newest frame of an input. `now` is the engine time source's
    /// reading, so arrival times share the render clock's timeline.
    pub fn push(&self, input: InputId, frame: VideoFrame, now: Duration) {
        let mut slots = self.slots.lock();
        let count = slots.get(&input).map_or(0, |s| s.count) + 1;
        slots.insert(
            input,
            Slot {
                frame: Arc::new(frame),
                received: now,
                count,
            },
        );
    }

    pub fn remove(&self, input: InputId) {
        self.slots.lock().remove(&input);
    }

    /// Frames received so far for an input.
    pub fn received(&self, input: InputId) -> u64 {
        self.slots.lock().get(&input).map_or(0, |s| s.count)
    }

    pub fn sample(&self, input: InputId, now: Duration) -> Sample {
        let slots = self.slots.lock();
        let Some(slot) = slots.get(&input) else {
            return Sample::Lost;
        };
        let age = now.saturating_sub(slot.received);
        if age <= self.stale_after {
            Sample::Fresh(slot.frame.clone())
        } else if age <= self.hold {
            Sample::Held(slot.frame.clone())
        } else {
            Sample::Lost
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ms(v: u64) -> Duration {
        Duration::from_millis(v)
    }

    #[test]
    fn fresh_then_held_then_lost() {
        let store = InputStore::new(ms(200), ms(1000));
        let id = InputId(1);
        assert_eq!(store.sample(id, ms(0)), Sample::Lost);
        store.push(id, VideoFrame::solid(2, 2, [0, 0, 0, 255]), ms(100));
        assert!(matches!(store.sample(id, ms(250)), Sample::Fresh(_)));
        assert!(matches!(store.sample(id, ms(900)), Sample::Held(_)));
        assert_eq!(store.sample(id, ms(1101)), Sample::Lost);
        assert_eq!(store.received(id), 1);
    }

    #[test]
    fn a_wifi_blip_never_shows_black() {
        let store = InputStore::new(ms(200), ms(1000));
        let id = InputId(7);
        store.push(id, VideoFrame::solid(2, 2, [9, 9, 9, 255]), ms(0));
        // 400 ms without frames: still a picture, not the slate.
        assert!(store.sample(id, ms(400)).frame().is_some());
    }
}
