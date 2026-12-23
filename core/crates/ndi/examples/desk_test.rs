//! The church sound desk into Zynko: lists the computer's sound inputs,
//! opens one (the default, or --device "name"), mixes its first two
//! channels as "Desk" with the chosen preset, and sends the mix over NDI
//! as "Zynko Sound" so vMix or OBS can check it. Prints meters every second.
//!
//! cargo run --release -p zynko-ndi --features soundcard --example desk_test -- --preset preaching --seconds 60

use std::time::{Duration, Instant};

use zynko_audio::soundcard::{Soundcard, list_inputs};
use zynko_audio::{ChannelSettings, Preset, Route, SoundEngine, WavSink};
use zynko_ndi::{Ndi, Sender, SenderOptions};

fn arg(name: &str) -> Option<String> {
    let args: Vec<String> = std::env::args().collect();
    args.iter()
        .position(|a| a == name)
        .and_then(|i| args.get(i + 1).cloned())
}

struct NdiSound(Sender);
impl zynko_audio::AudioSink for NdiSound {
    fn send(&mut self, left: &[f32], right: &[f32]) {
        self.0.send_audio(zynko_audio::SAMPLE_RATE, &[left, right]);
    }
}

fn main() {
    println!("Sound inputs on this computer:");
    for d in list_inputs() {
        println!(
            "  {}{} ({} channels, {} Hz)",
            d.name,
            if d.is_default { " [default]" } else { "" },
            d.channels,
            d.sample_rate
        );
    }
    let device = arg("--device");
    let preset = match arg("--preset").as_deref() {
        Some("music") => Preset::Music,
        Some("podcast") => Preset::Podcast,
        Some("flat") => Preset::Flat,
        _ => Preset::Preaching,
    };
    let seconds: u64 = arg("--seconds").and_then(|s| s.parse().ok()).unwrap_or(60);
    let (rate, channels) = Soundcard::rate_of(device.as_deref()).expect("that sound input");

    let sound = SoundEngine::start(preset);
    let ndi = Ndi::get().expect("NDI runtime");
    sound.add_sink(Box::new(NdiSound(
        Sender::new(
            ndi,
            &SenderOptions {
                name: "Zynko Sound".into(),
                clock_video: false,
                opaque: true,
            },
        )
        .expect("NDI sender"),
    )));
    if let Some(path) = arg("--record") {
        sound.add_sink(Box::new(
            WavSink::create(path.as_ref()).expect("recording file"),
        ));
    }
    let stereo = channels >= 2;
    let desk = sound.add_input(
        ChannelSettings::line("Desk"),
        if stereo { 2 } else { 1 },
        rate,
    );
    let card = Soundcard::open(
        device.as_deref(),
        vec![Route {
            first: 0,
            stereo,
            input: desk.clone(),
        }],
    )
    .expect("open the sound input");
    println!(
        "Mixing {} ({} Hz) with the {} preset; NDI source \"Zynko Sound\".",
        card.info.name,
        rate,
        preset.name()
    );

    let start = Instant::now();
    while start.elapsed() < Duration::from_secs(seconds) {
        std::thread::sleep(Duration::from_secs(1));
        let m = sound.reading();
        let ch = m.channels.first().copied().unwrap_or_default();
        println!(
            "{:>3.0} s: desk {:>5.1} dB peak{}, mix {:>5.1} dB peak / {:>5.1} dB loudness, compressing {:.1} dB, limiting {:.1} dB, buffer {:.0} ms, gaps {}",
            start.elapsed().as_secs_f32(),
            ch.peak_db,
            if ch.clipped { " CLIPPING" } else { "" },
            m.master.peak_db,
            m.master.rms_db,
            m.compression_db,
            m.limiting_db,
            desk.fill_ms(),
            desk.underruns()
        );
    }
}
