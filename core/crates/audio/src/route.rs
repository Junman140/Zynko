//! Splitting a multi-channel interleaved feed (a soundcard, a USB desk)
//! into the mixer channels it feeds.

use crate::engine::SoundInput;

/// One channel (or a stereo pair starting at `first`) of the card into a
/// mixer input. Channels count from 0.
pub struct Route {
    pub first: usize,
    pub stereo: bool,
    pub input: SoundInput,
}

/// Splits the card's interleaved samples into each route's channels.
pub struct Deinterleaver {
    channels: usize,
    rate: u32,
    routes: Vec<Route>,
    planes: Vec<[Vec<f32>; 2]>,
}

impl Deinterleaver {
    pub fn new(channels: usize, rate: u32, routes: Vec<Route>) -> Self {
        let planes = routes.iter().map(|_| [Vec::new(), Vec::new()]).collect();
        Self {
            channels: channels.max(1),
            rate,
            routes,
            planes,
        }
    }

    pub fn feed(&mut self, samples: impl Iterator<Item = f32>) {
        for p in &mut self.planes {
            p[0].clear();
            p[1].clear();
        }
        for (i, x) in samples.enumerate() {
            let ch = i % self.channels;
            for (r, p) in self.routes.iter().zip(&mut self.planes) {
                if ch == r.first {
                    p[0].push(x);
                } else if r.stereo && ch == r.first + 1 {
                    p[1].push(x);
                }
            }
        }
        for (r, p) in self.routes.iter().zip(&self.planes) {
            if r.stereo && p[1].len() == p[0].len() {
                r.input.push_at(self.rate, &[&p[0], &p[1]]);
            } else {
                r.input.push_at(self.rate, &[&p[0]]);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{ChannelSettings, Preset, SoundEngine};

    #[test]
    fn routes_pick_their_channels() {
        let engine = SoundEngine::start(Preset::Flat);
        let pulpit = engine.add_input(ChannelSettings::microphone("Pulpit"), 1, 48_000);
        let band = engine.add_input(ChannelSettings::line("Band"), 2, 48_000);
        let mut d = Deinterleaver::new(
            4,
            48_000,
            vec![
                Route {
                    first: 0,
                    stereo: false,
                    input: pulpit.clone(),
                },
                Route {
                    first: 2,
                    stereo: true,
                    input: band.clone(),
                },
            ],
        );
        // 4-channel frames: [ch0, ch1, ch2, ch3] = [0.1, 0.9, 0.3, 0.4]
        let frames: Vec<f32> = (0..4800).flat_map(|_| [0.1, 0.9, 0.3, 0.4]).collect();
        d.feed(frames.iter().copied());
        assert_eq!(d.planes[0][0].len(), 4800);
        assert!(d.planes[0][0].iter().all(|x| *x == 0.1));
        assert!(d.planes[1][0].iter().all(|x| *x == 0.3));
        assert!(d.planes[1][1].iter().all(|x| *x == 0.4));
        assert!(pulpit.fill_ms() > 90.0 && band.fill_ms() > 90.0);
    }
}
