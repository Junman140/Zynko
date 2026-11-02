use std::time::{Duration, Instant};

use zynko_proto::Message;

/// Sender-side slider throttle (Part 6.6 rule 4): at most one message per
/// window is sent immediately; everything else in the window coalesces to the
/// newest payload, flushed on the next window tick.
#[derive(Debug)]
pub struct SliderThrottle {
    window: Duration,
    last_sent: Option<Instant>,
    pending: Option<Message>,
}

impl SliderThrottle {
    pub fn new(window: Duration) -> Self {
        Self {
            window,
            last_sent: None,
            pending: None,
        }
    }

    /// Returns the message to send now, or stores it as the newest pending.
    pub fn submit(&mut self, now: Instant, message: Message) -> Option<Message> {
        if self.ready(now) {
            self.last_sent = Some(now);
            self.pending = None;
            Some(message)
        } else {
            self.pending = Some(message);
            None
        }
    }

    /// Returns the newest pending message once the window has elapsed.
    pub fn flush(&mut self, now: Instant) -> Option<Message> {
        if self.ready(now) && self.pending.is_some() {
            self.last_sent = Some(now);
            self.pending.take()
        } else {
            None
        }
    }

    pub fn has_pending(&self) -> bool {
        self.pending.is_some()
    }

    fn ready(&self, now: Instant) -> bool {
        self.last_sent
            .map(|last| now.saturating_duration_since(last) >= self.window)
            .unwrap_or(true)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use zynko_proto::{PROTOCOL_VERSION, unix_time_ms};

    fn slider(iso: u32) -> Message {
        Message {
            v: PROTOCOL_VERSION,
            id: format!("iso-{iso}"),
            kind: zynko_proto::MessageType::Cmd,
            name: "camera.set".to_string(),
            ts: unix_time_ms(),
            payload: Some(json!({ "iso": iso })),
            ok: None,
            error: None,
        }
    }

    #[test]
    fn burst_coalesces_to_newest_and_sends_at_most_one_per_window() {
        let window = Duration::from_millis(33);
        let mut throttle = SliderThrottle::new(window);
        let start = Instant::now();

        let first = throttle.submit(start, slider(100));
        assert!(first.is_some(), "first message sends immediately");

        for iso in 101..=200 {
            let now = start + Duration::from_millis(1);
            assert!(
                throttle.submit(now, slider(iso)).is_none(),
                "in-window messages must coalesce"
            );
        }

        assert!(throttle.flush(start + Duration::from_millis(10)).is_none());
        let flushed = throttle
            .flush(start + Duration::from_millis(34))
            .expect("flush after window");
        assert_eq!(
            flushed.payload.unwrap()["iso"],
            json!(200),
            "only the newest value survives"
        );

        assert!(throttle.flush(start + Duration::from_millis(35)).is_none());

        let after_window = start + Duration::from_millis(70);
        assert!(throttle.submit(after_window, slider(300)).is_some());
    }
}
