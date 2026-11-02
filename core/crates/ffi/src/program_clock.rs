use std::collections::VecDeque;
use std::sync::Arc;
use std::time::{Duration, Instant};

const NANOS_PER_SECOND: u128 = 1_000_000_000;
const MAX_PROGRAM_FPS: u64 = 240;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct FrameRate {
    numerator: u32,
    denominator: u32,
}

impl FrameRate {
    pub fn new(numerator: u32, denominator: u32) -> Result<Self, String> {
        if numerator == 0 || denominator == 0 {
            return Err("Program frame rate must be positive".to_string());
        }
        if u64::from(numerator) > MAX_PROGRAM_FPS * u64::from(denominator) {
            return Err(format!(
                "Program frame rate exceeds the {MAX_PROGRAM_FPS} fps limit"
            ));
        }
        let divisor = gcd(numerator, denominator);
        Ok(Self {
            numerator: numerator / divisor,
            denominator: denominator / divisor,
        })
    }
}

fn gcd(mut left: u32, mut right: u32) -> u32 {
    while right != 0 {
        (left, right) = (right, left % right);
    }
    left
}

#[derive(Clone, Copy, Debug)]
pub struct ProgramTick {
    pub frame_index: u64,
    pub scheduled_time_ns: u64,
    pub skipped_ticks: u64,
}

/// Monotonic, rational-rate program clock. Late consumers skip expired ticks
/// instead of trying to render a burst of stale output frames.
#[derive(Clone, Debug)]
pub struct ProgramClock {
    rate: FrameRate,
    epoch: Instant,
    next_frame_index: u64,
}

impl ProgramClock {
    pub fn new(rate: FrameRate, epoch: Instant) -> Self {
        Self {
            rate,
            epoch,
            next_frame_index: 0,
        }
    }

    pub fn rate(&self) -> FrameRate {
        self.rate
    }

    pub fn target_time_for_frame(
        &self,
        frame_index: u64,
        target_delay: Duration,
    ) -> Result<Instant, String> {
        if frame_index >= self.next_frame_index {
            return Err("Program tick has not been issued by this clock".to_string());
        }
        let scheduled = self
            .epoch
            .checked_add(Duration::from_nanos(self.frame_time_ns(frame_index)))
            .ok_or_else(|| "Program clock timestamp overflow".to_string())?;
        Ok(scheduled.checked_sub(target_delay).unwrap_or(self.epoch))
    }

    pub fn next_tick(&mut self, now: Instant) -> Option<ProgramTick> {
        let elapsed = now.checked_duration_since(self.epoch)?;
        let due_index = elapsed
            .as_nanos()
            .saturating_mul(u128::from(self.rate.numerator))
            / (NANOS_PER_SECOND * u128::from(self.rate.denominator));
        let due_index = due_index.min(u128::from(u64::MAX)) as u64;
        if due_index < self.next_frame_index {
            return None;
        }

        let skipped_ticks = due_index.saturating_sub(self.next_frame_index);
        let scheduled_time_ns = self.frame_time_ns(due_index);
        self.next_frame_index = due_index.saturating_add(1);
        Some(ProgramTick {
            frame_index: due_index,
            scheduled_time_ns,
            skipped_ticks,
        })
    }

    fn frame_time_ns(&self, frame_index: u64) -> u64 {
        let numerator = u128::from(frame_index)
            .saturating_mul(NANOS_PER_SECOND)
            .saturating_mul(u128::from(self.rate.denominator));
        let divisor = u128::from(self.rate.numerator);
        let rounded_up = numerator
            .saturating_add(divisor.saturating_sub(1))
            .checked_div(divisor)
            .unwrap_or(u128::MAX);
        rounded_up.min(u128::from(u64::MAX)) as u64
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum FrameDisposition {
    New,
    Repeated,
    Early,
}

#[derive(Clone, Debug)]
struct BufferedFrame<T> {
    frame_number: u64,
    captured_at: Instant,
    byte_size: usize,
    frame: Arc<T>,
}

#[derive(Clone, Debug)]
pub struct FrameSelection<T> {
    pub frame_number: u64,
    pub captured_at: Instant,
    pub disposition: FrameDisposition,
    pub dropped_frames: u64,
    pub frame: Arc<T>,
}

/// A per-input, byte- and count-bounded frame queue using the hub's monotonic
/// receive time. A program tick picks the newest frame at or before its target;
/// if the source is late, the previous frame is repeated rather than stalling.
#[derive(Clone, Debug)]
pub struct TimestampedFrameBuffer<T> {
    frames: VecDeque<BufferedFrame<T>>,
    max_frames: usize,
    max_bytes: usize,
    buffered_bytes: usize,
    last_selected: Option<BufferedFrame<T>>,
}

impl<T> TimestampedFrameBuffer<T> {
    pub fn new(max_frames: usize, max_bytes: usize) -> Self {
        Self {
            frames: VecDeque::new(),
            max_frames: max_frames.max(1),
            max_bytes: max_bytes.max(1),
            buffered_bytes: 0,
            last_selected: None,
        }
    }

    pub fn push(&mut self, frame_number: u64, captured_at: Instant, byte_size: usize, frame: T) {
        let buffered = BufferedFrame {
            frame_number,
            captured_at,
            byte_size,
            frame: Arc::new(frame),
        };
        let insertion_index = self
            .frames
            .partition_point(|existing| existing.captured_at <= captured_at);
        self.buffered_bytes = self.buffered_bytes.saturating_add(byte_size);
        self.frames.insert(insertion_index, buffered);

        while self.frames.len() > self.max_frames
            || (self.buffered_bytes > self.max_bytes && self.frames.len() > 1)
        {
            if let Some(oldest) = self.frames.pop_front() {
                self.buffered_bytes = self.buffered_bytes.saturating_sub(oldest.byte_size);
            }
        }
    }

    pub fn latest(&self) -> Option<Arc<T>> {
        self.frames.back().map(|frame| Arc::clone(&frame.frame))
    }

    pub fn len(&self) -> usize {
        self.frames.len()
    }

    pub fn is_empty(&self) -> bool {
        self.frames.is_empty()
    }

    pub fn buffered_bytes(&self) -> usize {
        self.buffered_bytes
    }
}

impl<T> TimestampedFrameBuffer<T>
where
    T: Clone,
{
    pub fn select_at(&mut self, target: Instant) -> Option<FrameSelection<T>> {
        let candidate = self
            .frames
            .iter()
            .rev()
            .find(|frame| frame.captured_at <= target)
            .cloned();

        let (selected, is_early) = match candidate {
            Some(frame) => (frame, false),
            None => match self.last_selected.clone() {
                Some(previous) => {
                    return Some(selection_from(previous, FrameDisposition::Repeated, 0));
                }
                None => (self.frames.front()?.clone(), true),
            },
        };

        if let Some(previous) = self.last_selected.as_ref()
            && selected.frame_number <= previous.frame_number
        {
            return Some(selection_from(
                previous.clone(),
                FrameDisposition::Repeated,
                0,
            ));
        }

        let dropped_frames = self.last_selected.as_ref().map_or(0, |previous| {
            selected
                .frame_number
                .saturating_sub(previous.frame_number)
                .saturating_sub(1)
        });
        let disposition = if is_early {
            FrameDisposition::Early
        } else {
            FrameDisposition::New
        };
        self.last_selected = Some(selected.clone());
        Some(selection_from(selected, disposition, dropped_frames))
    }
}

fn selection_from<T>(
    frame: BufferedFrame<T>,
    disposition: FrameDisposition,
    dropped_frames: u64,
) -> FrameSelection<T> {
    FrameSelection {
        frame_number: frame.frame_number,
        captured_at: frame.captured_at,
        disposition,
        dropped_frames,
        frame: frame.frame,
    }
}

#[cfg(test)]
mod tests {
    use super::{FrameDisposition, FrameRate, ProgramClock, TimestampedFrameBuffer};
    use std::time::{Duration, Instant};

    #[test]
    fn program_clock_emits_rational_ticks_without_early_frames() {
        let epoch = Instant::now();
        let rate = FrameRate::new(30_000, 1_001).unwrap();
        let mut clock = ProgramClock::new(rate, epoch);

        let first = clock.next_tick(epoch).unwrap();
        assert_eq!(first.frame_index, 0);
        assert_eq!(first.scheduled_time_ns, 0);
        assert_eq!(first.skipped_ticks, 0);
        assert!(clock.next_tick(epoch + Duration::from_millis(33)).is_none());

        let second_deadline = Duration::from_nanos(33_366_667);
        let second = clock.next_tick(epoch + second_deadline).unwrap();
        assert_eq!(second.frame_index, 1);
        assert_eq!(second.scheduled_time_ns, second_deadline.as_nanos() as u64);
        assert_eq!(second.skipped_ticks, 0);
    }

    #[test]
    fn program_clock_skips_missed_ticks_instead_of_bursting() {
        let epoch = Instant::now();
        let mut clock = ProgramClock::new(FrameRate::new(30, 1).unwrap(), epoch);
        assert_eq!(clock.next_tick(epoch).unwrap().frame_index, 0);

        let late = clock.next_tick(epoch + Duration::from_millis(100)).unwrap();
        assert_eq!(late.frame_index, 3);
        assert_eq!(late.skipped_ticks, 2);
    }

    #[test]
    fn frame_target_uses_the_exact_tick_time_for_every_input() {
        let epoch = Instant::now();
        let mut clock = ProgramClock::new(FrameRate::new(30, 1).unwrap(), epoch);
        let tick = clock.next_tick(epoch + Duration::from_millis(40)).unwrap();
        assert_eq!(tick.frame_index, 1);

        let target = clock
            .target_time_for_frame(tick.frame_index, Duration::from_millis(10))
            .unwrap();
        assert_eq!(
            target,
            epoch + Duration::from_nanos(33_333_334) - Duration::from_millis(10)
        );
        assert!(
            clock
                .target_time_for_frame(tick.frame_index + 1, Duration::ZERO)
                .is_err()
        );
    }

    #[test]
    fn frame_buffer_selects_latest_due_frame_and_counts_drops() {
        let epoch = Instant::now();
        let mut buffer = TimestampedFrameBuffer::new(8, 1024);
        buffer.push(1, epoch, 4, "one");
        buffer.push(2, epoch + Duration::from_millis(20), 4, "two");
        buffer.push(3, epoch + Duration::from_millis(30), 4, "three");

        let first = buffer.select_at(epoch + Duration::from_millis(10)).unwrap();
        assert_eq!(*first.frame, "one");
        assert_eq!(first.disposition, FrameDisposition::New);

        let next = buffer.select_at(epoch + Duration::from_millis(35)).unwrap();
        assert_eq!(*next.frame, "three");
        assert_eq!(next.disposition, FrameDisposition::New);
        assert_eq!(next.dropped_frames, 1);
    }

    #[test]
    fn late_input_repeats_the_last_frame_and_initial_future_frame_is_early() {
        let epoch = Instant::now();
        let mut buffer = TimestampedFrameBuffer::new(4, 1024);
        buffer.push(1, epoch + Duration::from_millis(10), 4, "early");

        let early = buffer.select_at(epoch).unwrap();
        assert_eq!(early.disposition, FrameDisposition::Early);
        assert_eq!(*early.frame, "early");

        buffer.push(2, epoch + Duration::from_millis(20), 4, "later");
        let repeated = buffer.select_at(epoch + Duration::from_millis(15)).unwrap();
        assert_eq!(repeated.disposition, FrameDisposition::Repeated);
        assert_eq!(*repeated.frame, "early");
    }

    #[test]
    fn frame_buffer_obeys_count_and_byte_limits() {
        let epoch = Instant::now();
        let mut buffer = TimestampedFrameBuffer::new(2, 8);
        buffer.push(1, epoch, 4, 1);
        buffer.push(2, epoch + Duration::from_millis(1), 4, 2);
        buffer.push(3, epoch + Duration::from_millis(2), 4, 3);
        assert_eq!(buffer.len(), 2);
        assert_eq!(buffer.buffered_bytes(), 8);
        assert_eq!(*buffer.latest().unwrap(), 3);

        buffer.push(4, epoch + Duration::from_millis(3), 12, 4);
        assert_eq!(buffer.len(), 1);
        assert_eq!(buffer.buffered_bytes(), 12);
    }

    #[test]
    fn frame_rate_rejects_invalid_or_unreasonable_rates() {
        assert!(FrameRate::new(0, 1).is_err());
        assert!(FrameRate::new(30, 0).is_err());
        assert!(FrameRate::new(241, 1).is_err());
        assert_eq!(
            FrameRate::new(60_000, 2_000).unwrap(),
            FrameRate::new(30, 1).unwrap()
        );
    }
}
