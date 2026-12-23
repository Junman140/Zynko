//! The switcher state machine. Transitions advance once per rendered frame,
//! so a 1 s mix at 30 fps is exactly 30 frames whatever the wall clock does.

use crate::InputId;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Command {
    /// Put an input on Preview (the next shot).
    SetPreview(InputId),
    /// Swap Preview and Program now. Finishes a running mix at once.
    Cut,
    /// Mix from Program to Preview over this many frames (0 = cut).
    Auto { frames: u32 },
    /// Fade the whole Program to black, or back from black, over `frames`.
    FadeToBlack { frames: u32 },
    /// An input went away for good.
    RemoveInput(InputId),
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Mix {
    from: Option<InputId>,
    to: InputId,
    total: u32,
    done: u32,
}

/// Who is live and who is next, as sent to camera operators.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Tally {
    pub live: Vec<InputId>,
    pub next: Vec<InputId>,
}

#[derive(Clone, Debug, Default)]
pub struct Switcher {
    preview: Option<InputId>,
    program: Option<InputId>,
    mix: Option<Mix>,
    /// 0 = picture fully visible, 1 = fully black.
    black: f32,
    black_target: f32,
    black_step: f32,
}

impl Switcher {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn preview(&self) -> Option<InputId> {
        self.preview
    }

    pub fn program(&self) -> Option<InputId> {
        self.program
    }

    pub fn in_transition(&self) -> bool {
        self.mix.is_some()
    }

    /// How black Program is, 0 to 1.
    pub fn black_level(&self) -> f32 {
        self.black
    }

    /// True once fade to black has been asked for (even mid-fade).
    pub fn fading_to_black(&self) -> bool {
        self.black_target > 0.5
    }

    pub fn apply(&mut self, command: Command) {
        match command {
            Command::SetPreview(id) => self.preview = Some(id),
            Command::Cut => {
                if let Some(mix) = self.mix.take() {
                    self.finish(mix);
                } else if let Some(next) = self.preview.filter(|p| Some(*p) != self.program) {
                    self.preview = self.program;
                    self.program = Some(next);
                }
            }
            Command::Auto { frames } => {
                if self.mix.is_some() {
                    return;
                }
                let Some(to) = self.preview.filter(|p| Some(*p) != self.program) else {
                    return;
                };
                if frames == 0 {
                    self.apply(Command::Cut);
                } else {
                    self.mix = Some(Mix {
                        from: self.program,
                        to,
                        total: frames,
                        done: 0,
                    });
                }
            }
            Command::FadeToBlack { frames } => {
                self.black_target = if self.black_target > 0.5 { 0.0 } else { 1.0 };
                if frames == 0 {
                    self.black = self.black_target;
                    self.black_step = 0.0;
                } else {
                    self.black_step = 1.0 / frames as f32;
                }
            }
            Command::RemoveInput(id) => {
                if let Some(mix) = self.mix {
                    if mix.to == id {
                        self.mix = None;
                    } else if mix.from == Some(id) {
                        self.mix = None;
                        self.program = Some(mix.to);
                        self.preview = None;
                    }
                }
                if self.program == Some(id) {
                    self.program = None;
                }
                if self.preview == Some(id) {
                    self.preview = None;
                }
            }
        }
    }

    fn finish(&mut self, mix: Mix) {
        self.program = Some(mix.to);
        self.preview = mix.from;
    }

    /// Advances transitions by one rendered frame.
    pub fn tick(&mut self) {
        if let Some(mut mix) = self.mix {
            mix.done += 1;
            if mix.done >= mix.total {
                self.mix = None;
                self.finish(mix);
            } else {
                self.mix = Some(mix);
            }
        }
        if self.black != self.black_target {
            let step = self.black_step.max(f32::EPSILON);
            self.black = if self.black < self.black_target {
                (self.black + step).min(self.black_target)
            } else {
                (self.black - step).max(self.black_target)
            };
        }
    }

    /// Program layers bottom to top with their opacity, for the current frame.
    pub fn program_layers(&self) -> Vec<(InputId, f32)> {
        match self.mix {
            Some(mix) => {
                let t = mix.done as f32 / mix.total as f32;
                let mut layers = Vec::with_capacity(2);
                if let Some(from) = mix.from {
                    layers.push((from, 1.0));
                }
                layers.push((mix.to, if mix.from.is_some() { t } else { 1.0 }));
                layers
            }
            None => self.program.map(|p| vec![(p, 1.0)]).unwrap_or_default(),
        }
    }

    /// Fully black means nobody is on air, so no red tally then.
    pub fn tally(&self) -> Tally {
        let mut live = Vec::new();
        if self.black < 1.0 {
            match self.mix {
                Some(mix) => {
                    live.extend(mix.from);
                    live.push(mix.to);
                }
                None => live.extend(self.program),
            }
        }
        let next = self
            .preview
            .filter(|p| !live.contains(p) && self.mix.is_none_or(|m| m.to != *p))
            .into_iter()
            .collect();
        Tally { live, next }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const A: InputId = InputId(1);
    const B: InputId = InputId(2);
    const C: InputId = InputId(3);

    fn live_on(a: InputId, preview: InputId) -> Switcher {
        let mut s = Switcher::new();
        s.apply(Command::SetPreview(a));
        s.apply(Command::Cut);
        s.apply(Command::SetPreview(preview));
        s
    }

    #[test]
    fn cut_swaps_preview_and_program() {
        let mut s = live_on(A, B);
        assert_eq!((s.program(), s.preview()), (Some(A), Some(B)));
        s.apply(Command::Cut);
        assert_eq!((s.program(), s.preview()), (Some(B), Some(A)));
    }

    #[test]
    fn auto_is_frame_accurate() {
        let mut s = live_on(A, B);
        s.apply(Command::Auto { frames: 30 });
        for frame in 0..29 {
            assert!(s.in_transition(), "frame {frame}");
            s.tick();
        }
        assert_eq!(s.program_layers(), vec![(A, 1.0), (B, 29.0 / 30.0)]);
        s.tick();
        assert!(!s.in_transition());
        assert_eq!((s.program(), s.preview()), (Some(B), Some(A)));
    }

    #[test]
    fn cut_during_a_mix_finishes_it() {
        let mut s = live_on(A, B);
        s.apply(Command::Auto { frames: 30 });
        s.tick();
        s.apply(Command::Cut);
        assert_eq!((s.program(), s.preview()), (Some(B), Some(A)));
        assert!(!s.in_transition());
    }

    #[test]
    fn auto_with_nothing_new_on_preview_does_nothing() {
        let mut s = live_on(A, A);
        s.apply(Command::Auto { frames: 10 });
        assert!(!s.in_transition());
    }

    #[test]
    fn both_sources_are_live_during_a_mix() {
        let mut s = live_on(A, B);
        s.apply(Command::Auto { frames: 10 });
        s.tick();
        assert_eq!(
            s.tally(),
            Tally {
                live: vec![A, B],
                next: vec![]
            }
        );
    }

    #[test]
    fn fade_to_black_is_gradual_and_clears_red_tally() {
        let mut s = live_on(A, B);
        s.apply(Command::FadeToBlack { frames: 4 });
        s.tick();
        assert_eq!(s.black_level(), 0.25);
        assert_eq!(s.tally().live, vec![A]);
        for _ in 0..3 {
            s.tick();
        }
        assert_eq!(s.black_level(), 1.0);
        assert!(s.tally().live.is_empty());
        assert_eq!(s.tally().next, vec![B]);
    }

    #[test]
    fn cut_while_black_stays_black() {
        let mut s = live_on(A, B);
        s.apply(Command::FadeToBlack { frames: 0 });
        s.apply(Command::Cut);
        assert_eq!(s.program(), Some(B));
        assert_eq!(s.black_level(), 1.0);
    }

    #[test]
    fn fade_back_from_black() {
        let mut s = live_on(A, B);
        s.apply(Command::FadeToBlack { frames: 0 });
        s.apply(Command::FadeToBlack { frames: 2 });
        s.tick();
        s.tick();
        assert_eq!(s.black_level(), 0.0);
    }

    #[test]
    fn removing_the_live_source_mid_mix_lands_on_the_target() {
        let mut s = live_on(A, B);
        s.apply(Command::Auto { frames: 10 });
        s.apply(Command::RemoveInput(A));
        assert_eq!((s.program(), s.preview()), (Some(B), None));
        assert!(!s.in_transition());
    }

    #[test]
    fn removing_an_unrelated_input_changes_nothing() {
        let mut s = live_on(A, B);
        s.apply(Command::RemoveInput(C));
        assert_eq!((s.program(), s.preview()), (Some(A), Some(B)));
    }
}
