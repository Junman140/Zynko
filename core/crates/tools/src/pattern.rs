/// Animated test-pattern frames the fake camera generates so a visible signal
/// confirms the pipeline is alive without a phone.
#[derive(Clone, Debug, PartialEq)]
pub struct PatternFrame {
    /// Monotonic frame counter starting at 0.
    pub index: u64,
    /// Horizontal sweep position in [0, 1).
    pub sweep: f64,
    /// Current tally color as an RGB triple.
    pub rgb: [u8; 3],
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TestPattern {
    /// Moving vertical bar across a grey field.
    SweepBars,
    /// Static SMPTE-like color bars.
    ColorBars,
    /// Frame counter as a coarse brightness level.
    FrameCounter,
}

impl TestPattern {
    pub fn next_frame(&self, index: u64, tally_rgb: [u8; 3]) -> PatternFrame {
        let sweep = (index as f64 * 0.05) % 1.0;
        let rgb = match self {
            Self::SweepBars => tally_rgb,
            Self::ColorBars => static_bar(index),
            Self::FrameCounter => {
                let level = (index % 256) as u8;
                [level, level, level]
            }
        };
        PatternFrame { index, sweep, rgb }
    }
}

fn static_bar(index: u64) -> [u8; 3] {
    // Cycle through the classic SMPTE primaries keyed on frame index.
    match index % 7 {
        0 => [191, 191, 191],
        1 => [191, 191, 0],
        2 => [0, 191, 191],
        3 => [0, 191, 0],
        4 => [191, 0, 191],
        5 => [191, 0, 0],
        _ => [0, 0, 191],
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sweep_bars_repeat_and_track_index() {
        let pattern = TestPattern::SweepBars;
        let first = pattern.next_frame(0, [255, 0, 0]);
        assert_eq!(first.index, 0);
        assert_eq!(first.sweep, 0.0);
        assert_eq!(first.rgb, [255, 0, 0]);

        let later = pattern.next_frame(21, [255, 0, 0]);
        assert_eq!(later.index, 21);
        assert!(later.sweep > 0.0 && later.sweep < 1.0);
    }

    #[test]
    fn color_bars_cycle_through_primaries() {
        let pattern = TestPattern::ColorBars;
        let bars: Vec<_> = (0..7)
            .map(|i| pattern.next_frame(i, [0, 0, 0]).rgb)
            .collect();
        assert_eq!(bars[0], [191, 191, 191]);
        assert_eq!(bars[1], [191, 191, 0]);
        assert_eq!(bars[6], [0, 0, 191]);
    }

    #[test]
    fn frame_counter_wraps_at_256() {
        let pattern = TestPattern::FrameCounter;
        let last = pattern.next_frame(255, [0, 0, 0]);
        assert_eq!(last.rgb, [255, 255, 255]);
        let wrapped = pattern.next_frame(256, [0, 0, 0]);
        assert_eq!(wrapped.rgb, [0, 0, 0]);
    }
}
