//! What to draw this frame, worked out from the switcher and the per-input
//! framing (auto tracking crops). The compositor only follows the plan.

use std::collections::HashMap;

use crate::InputId;
use crate::switcher::Switcher;

/// A part of a source frame, in 0..1 coordinates. Auto tracking moves it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Crop {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

impl Crop {
    pub const FULL: Self = Self {
        x: 0.0,
        y: 0.0,
        w: 1.0,
        h: 1.0,
    };

    /// Keeps the crop inside the frame and at least 5% wide.
    pub fn clamped(self) -> Self {
        let w = self.w.clamp(0.05, 1.0);
        let h = self.h.clamp(0.05, 1.0);
        Self {
            x: self.x.clamp(0.0, 1.0 - w),
            y: self.y.clamp(0.0, 1.0 - h),
            w,
            h,
        }
    }
}

impl Default for Crop {
    fn default() -> Self {
        Self::FULL
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Layer {
    pub input: InputId,
    pub opacity: f32,
    pub crop: Crop,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TileState {
    Live,
    Next,
    Idle,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct MultiviewTile {
    pub input: InputId,
    pub state: TileState,
    pub crop: Crop,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Plan {
    /// Program layers, bottom to top.
    pub program: Vec<Layer>,
    /// Fade-to-black amount over Program, 0 to 1.
    pub black: f32,
    /// What Preview shows (with its tracking crop), if anything.
    pub preview: Option<Layer>,
    /// Every input in order, with its tally colour.
    pub tiles: Vec<MultiviewTile>,
}

impl Plan {
    pub fn build(switcher: &Switcher, inputs: &[InputId], crops: &HashMap<InputId, Crop>) -> Self {
        let crop = |id: InputId| crops.get(&id).copied().unwrap_or_default().clamped();
        let tally = switcher.tally();
        let program = switcher
            .program_layers()
            .into_iter()
            .map(|(input, opacity)| Layer {
                input,
                opacity,
                crop: crop(input),
            })
            .collect();
        let preview = switcher.preview().map(|input| Layer {
            input,
            opacity: 1.0,
            crop: crop(input),
        });
        let tiles = inputs
            .iter()
            .map(|&input| MultiviewTile {
                input,
                state: if tally.live.contains(&input) {
                    TileState::Live
                } else if tally.next.contains(&input) {
                    TileState::Next
                } else {
                    TileState::Idle
                },
                crop: crop(input),
            })
            .collect();
        Self {
            program,
            black: switcher.black_level(),
            preview,
            tiles,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::switcher::Command;

    #[test]
    fn plan_carries_crops_and_tally() {
        let (a, b, c) = (InputId(1), InputId(2), InputId(3));
        let mut s = Switcher::new();
        s.apply(Command::SetPreview(a));
        s.apply(Command::Cut);
        s.apply(Command::SetPreview(b));
        let crops = HashMap::from([(
            a,
            Crop {
                x: 0.25,
                y: 0.25,
                w: 0.5,
                h: 0.5,
            },
        )]);
        let plan = Plan::build(&s, &[a, b, c], &crops);
        assert_eq!(plan.program.len(), 1);
        assert_eq!(plan.program[0].crop.w, 0.5);
        assert_eq!(plan.preview.unwrap().input, b);
        let states: Vec<_> = plan.tiles.iter().map(|t| t.state).collect();
        assert_eq!(
            states,
            vec![TileState::Live, TileState::Next, TileState::Idle]
        );
    }

    #[test]
    fn crops_are_kept_inside_the_frame() {
        let c = Crop {
            x: 0.9,
            y: -0.2,
            w: 0.5,
            h: 2.0,
        }
        .clamped();
        assert_eq!(
            c,
            Crop {
                x: 0.5,
                y: 0.0,
                w: 0.5,
                h: 1.0
            }
        );
    }
}
