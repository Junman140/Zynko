//! Stream presets: the processing on the whole mix before it leaves the
//! hub. Switching preset crossfades between the old and new sound over
//! half a second, so it can be done mid-service.

use crate::dsp::{Biquad, Coeffs, Compressor, CompressorSettings};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Preset {
    /// One voice, clear and even: rumble cut, presence lifted, firm
    /// compression so a soft prayer and a shout land at similar levels.
    Preaching,
    /// Band and choir: full range, gentle glue compression, no presence lift.
    Music,
    /// Two or three people talking: like Preaching, a little warmer.
    Podcast,
    /// Nothing but the limiter.
    Flat,
}

impl Preset {
    pub const ALL: [Preset; 4] = [
        Preset::Preaching,
        Preset::Music,
        Preset::Podcast,
        Preset::Flat,
    ];

    pub fn name(self) -> &'static str {
        match self {
            Preset::Preaching => "Preaching",
            Preset::Music => "Music",
            Preset::Podcast => "Podcast",
            Preset::Flat => "Flat",
        }
    }

    pub(crate) fn chain(self) -> ChainSettings {
        match self {
            Preset::Preaching => ChainSettings {
                high_pass_hz: 90.0,
                low_shelf: (200.0, -2.0),
                presence: (3200.0, 1.0, 3.0),
                high_shelf: (9000.0, 1.0),
                compressor: Some(CompressorSettings {
                    threshold_db: -24.0,
                    ratio: 3.0,
                    attack_ms: 8.0,
                    release_ms: 180.0,
                    makeup_db: 6.0,
                }),
            },
            Preset::Music => ChainSettings {
                high_pass_hz: 35.0,
                low_shelf: (120.0, 0.0),
                presence: (3000.0, 1.0, 0.0),
                high_shelf: (10000.0, 1.5),
                compressor: Some(CompressorSettings {
                    threshold_db: -18.0,
                    ratio: 2.0,
                    attack_ms: 25.0,
                    release_ms: 250.0,
                    makeup_db: 3.0,
                }),
            },
            Preset::Podcast => ChainSettings {
                high_pass_hz: 75.0,
                low_shelf: (180.0, 1.0),
                presence: (3500.0, 1.2, 2.0),
                high_shelf: (9000.0, 0.0),
                compressor: Some(CompressorSettings {
                    threshold_db: -22.0,
                    ratio: 3.5,
                    attack_ms: 6.0,
                    release_ms: 150.0,
                    makeup_db: 5.0,
                }),
            },
            Preset::Flat => ChainSettings {
                high_pass_hz: 0.0,
                low_shelf: (120.0, 0.0),
                presence: (3000.0, 1.0, 0.0),
                high_shelf: (10000.0, 0.0),
                compressor: None,
            },
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct ChainSettings {
    pub high_pass_hz: f32,
    pub low_shelf: (f32, f32),
    pub presence: (f32, f32, f32),
    pub high_shelf: (f32, f32),
    pub compressor: Option<CompressorSettings>,
}

/// The preset's EQ and compressor on a stereo bus.
pub(crate) struct Chain {
    filters: [[Biquad; 4]; 2],
    compressor: Option<Compressor>,
}

impl Chain {
    pub fn new(s: ChainSettings) -> Self {
        let coeffs = [
            if s.high_pass_hz > 0.0 {
                Coeffs::high_pass(s.high_pass_hz, 0.707)
            } else {
                Coeffs::PASS
            },
            Coeffs::low_shelf(s.low_shelf.0, s.low_shelf.1),
            Coeffs::peak(s.presence.0, s.presence.1, s.presence.2),
            Coeffs::high_shelf(s.high_shelf.0, s.high_shelf.1),
        ];
        let side = coeffs.map(Biquad::new);
        Self {
            filters: [side, side],
            compressor: s.compressor.map(Compressor::new),
        }
    }

    pub fn reduction_db(&self) -> f32 {
        self.compressor.as_ref().map_or(0.0, |c| c.reduction_db)
    }

    pub fn process(&mut self, left: &mut [f32], right: &mut [f32]) {
        for f in &mut self.filters[0] {
            f.process(left);
        }
        for f in &mut self.filters[1] {
            f.process(right);
        }
        if let Some(c) = &mut self.compressor {
            c.process(&mut [left, right]);
        }
    }
}
