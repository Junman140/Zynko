//! A text-only Zynko hub, to test the new phone app end to end before the
//! hub's screens exist.
//!
//! - Announces itself on the Wi-Fi so the phone finds it ("_zynko._tcp").
//! - Pairs phones: prints the 6-digit code; type `a` and Enter to accept
//!   (or start with `--accept`, for a test on your own network only).
//! - Each phone sends H.264/HEVC + AAC over SRT to port 9700 + camera.
//! - The switcher, sound mixer and tally run as in the real hub. Program
//!   goes out on NDI as "Zynko Program", each camera as "Zynko CAM n".
//! - `--switch 5` cuts between the cameras (and a test pattern) every 5 s,
//!   so you can watch the tally border change on the phone.
//!
//! Typed commands: `a` accept, `r` reject, `1`..`9` put that camera on
//! Preview, `c` cut, `m` mix, `t` talk to all on/off, `z 2.0` zoom all,
//! `q` quit.
//!
//! cargo run --release -p zynko-hub-cli -- --switch 5 --seconds 120

use std::collections::HashMap;
use std::io::BufRead;
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::mpsc::{Receiver, channel};
use std::time::{Duration, Instant};

use parking_lot::Mutex;
use zynko_audio::{ChannelSettings, Preset, SoundEngine, SoundInput};
use zynko_discovery::{Advertiser, DeviceIdentity, HubAnnouncement};
use zynko_engine::compositor::CpuCompositorConfig;
use zynko_engine::{Command, CpuCompositor, Engine, EngineConfig, FrameRate, InputId, testsrc};
use zynko_link::{HubLink, LinkConfig, LinkEvent, StreamSettings};
use zynko_ndi::{Ndi, ProgramSink};
use zynko_pairing::CameraIdentity;
use zynko_stream_in::{StreamConfig, StreamInput};

fn arg(name: &str) -> Option<String> {
    let args: Vec<String> = std::env::args().collect();
    args.iter()
        .position(|a| a == name)
        .and_then(|i| args.get(i + 1).cloned())
}

fn flag(name: &str) -> bool {
    std::env::args().any(|a| a == name)
}

/// The hub keeps one certificate, so paired phones still trust it after a
/// restart.
fn load_identity(dir: &PathBuf, name: &str) -> CameraIdentity {
    let (cert, key) = (dir.join("hub-cert.der"), dir.join("hub-key.pem"));
    if let (Ok(c), Ok(k)) = (std::fs::read(&cert), std::fs::read_to_string(&key))
        && let Ok(id) = CameraIdentity::from_certificate_and_key_pem(c, k)
    {
        return id;
    }
    let id = CameraIdentity::generate(name).expect("hub certificate");
    std::fs::create_dir_all(dir).expect("data folder");
    std::fs::write(&cert, id.cert_der()).expect("save certificate");
    std::fs::write(&key, id.key_pem()).expect("save key");
    id
}

struct Camera {
    device_id: String,
    name: String,
    // Kept alive while the phone is connected.
    _stream: StreamInput,
    sound: SoundInput,
}

fn stdin_lines() -> Receiver<String> {
    let (tx, rx) = channel();
    std::thread::spawn(move || {
        for line in std::io::stdin().lock().lines().map_while(Result::ok) {
            if tx.send(line).is_err() {
                break;
            }
        }
    });
    rx
}

fn main() {
    let name = arg("--name").unwrap_or_else(|| "Zynko Hub".into());
    let port: u16 = arg("--port").and_then(|s| s.parse().ok()).unwrap_or(9700);
    let seconds: Option<u64> = arg("--seconds").and_then(|s| s.parse().ok());
    let switch: Option<u64> = arg("--switch").and_then(|s| s.parse().ok());
    let accept_all = flag("--accept");
    let fps: u32 = arg("--fps").and_then(|s| s.parse().ok()).unwrap_or(30);
    let data = arg("--data").map(PathBuf::from).unwrap_or_else(|| {
        let home = std::env::var_os("HOME")
            .or_else(|| std::env::var_os("USERPROFILE"))
            .unwrap_or_else(|| ".".into());
        PathBuf::from(home).join(".zynko-hub")
    });
    let rate = match fps {
        25 => FrameRate::FPS_25,
        50 => FrameRate::FPS_50,
        60 => FrameRate::FPS_60,
        _ => FrameRate::FPS_30,
    };

    // Video engine, Program out on NDI, sound mixer on the same output.
    let ndi = Ndi::get().expect("NDI runtime (install NDI Tools)");
    let engine = Arc::new(Engine::start(
        EngineConfig {
            rate,
            ..Default::default()
        },
        Box::new(CpuCompositor::new(CpuCompositorConfig {
            program: (1920, 1080),
            preview: (960, 540),
            multiview: None,
        })),
    ));
    let program = ProgramSink::new(ndi.clone(), "Zynko Program", rate).expect("NDI sender");
    let sound = SoundEngine::start(Preset::Preaching);
    sound.add_sink(Box::new(program.audio()));
    engine.add_sink(Box::new(program));

    // Input 9 is a test pattern, so a single phone has something to cut to.
    let bars = InputId(9);
    engine.add_input(bars);
    {
        let engine = engine.clone();
        let frames: Vec<_> = (0..8u64)
            .map(|i| testsrc::pattern(1280, 720, i * 4, 9))
            .collect();
        std::thread::spawn(move || {
            let mut i = 0usize;
            loop {
                engine.push_frame(bars, frames[i % frames.len()].clone());
                i += 1;
                std::thread::sleep(Duration::from_millis(1000 / fps as u64));
            }
        });
    }
    engine.command(Command::SetPreview(bars));
    engine.command(Command::Cut);

    // Control link and announcement.
    let identity = load_identity(&data, &name);
    let mut stream = StreamSettings {
        fps,
        ..Default::default()
    };
    // `--height 720` and `--bitrate 6000` (kbps) for a lighter phone stream.
    if let Some(h) = arg("--height").and_then(|s| s.parse::<u32>().ok()) {
        stream.height = h;
        stream.width = h * 16 / 9;
    }
    if let Some(b) = arg("--bitrate").and_then(|s| s.parse().ok()) {
        stream.bitrate_kbps = b;
    }
    if let Some(c) = arg("--codec") {
        stream.codec = c;
    }
    let (link, events) = HubLink::start(LinkConfig {
        port,
        hub_name: name.clone(),
        identity,
        store: Some(data.join("phones.json")),
        srt_base_port: port,
        stream: stream.clone(),
    })
    .expect("control link");
    let link = Arc::new(link);
    let _advert = Advertiser::advertise_zynko_hub(
        &HubAnnouncement {
            identity: DeviceIdentity {
                id: format!("zynko-hub-{}", &link.fingerprint()[..8]),
                name: name.clone(),
            },
        },
        link.port(),
    )
    .map_err(|e| eprintln!("Couldn't announce on the Wi-Fi ({e}); type the address on the phone."))
    .ok();
    println!(
        "{name} is ready on port {} ({}p{} at {} kbps {}).",
        link.port(),
        stream.height,
        stream.fps,
        stream.bitrate_kbps,
        stream.codec
    );
    println!("Open Zynko Camera on the phone, on the same Wi-Fi.");

    // camera number -> phone; the tally goes to the phone that is live.
    let cameras: Arc<Mutex<HashMap<u32, Camera>>> = Arc::default();
    engine.on_tally({
        let (link, cameras) = (link.clone(), cameras.clone());
        move |t| {
            for (n, cam) in cameras.lock().iter() {
                let id = InputId(*n);
                link.set_tally(&cam.device_id, t.live.contains(&id), t.next.contains(&id));
            }
        }
    });

    let lines = stdin_lines();
    let mut pending: Vec<String> = Vec::new();
    let mut talk = false;
    let start = Instant::now();
    let mut next_report = start + Duration::from_secs(5);
    let mut next_switch = switch.map(|s| start + Duration::from_secs(s));
    let mut on_phone = false;

    loop {
        if seconds.is_some_and(|s| start.elapsed() >= Duration::from_secs(s)) {
            break;
        }
        while let Ok(ev) = events.try_recv() {
            match ev {
                LinkEvent::PairRequest {
                    device_id,
                    name,
                    model,
                    code,
                } => {
                    println!(
                        "\nNew phone: {name} ({model}). Code {} {}.",
                        &code[..3],
                        &code[3..]
                    );
                    if accept_all {
                        println!("Accepting it (--accept).");
                        link.accept(&device_id);
                    } else {
                        println!(
                            "If the phone shows the same code, type a and Enter to accept, r to reject."
                        );
                        pending.push(device_id);
                    }
                }
                LinkEvent::Connected {
                    device_id,
                    camera,
                    name,
                    srt_port,
                    srt_passphrase,
                } => {
                    let input = InputId(camera);
                    engine.add_input(input);
                    match ProgramSink::new(ndi.clone(), &format!("Zynko CAM {camera}"), rate) {
                        Ok(out) => engine.add_input_sink(input, Box::new(out)),
                        Err(e) => eprintln!("CAM {camera} NDI output: {e:?}"),
                    }
                    let snd = sound.add_input(ChannelSettings::microphone(&name), 2, 48_000);
                    let input_stream = StreamInput::listen(
                        StreamConfig {
                            port: srt_port,
                            passphrase: Some(srt_passphrase),
                            width: stream.width,
                            height: stream.height,
                            ..Default::default()
                        },
                        {
                            let engine = engine.clone();
                            move |f| engine.push_frame(input, f)
                        },
                        {
                            let snd = snd.clone();
                            move |rate, planar| snd.push_at(rate, planar)
                        },
                    );
                    match input_stream {
                        Ok(s) => {
                            println!("CAM {camera} is {name}, sending to port {srt_port}.");
                            cameras.lock().insert(
                                camera,
                                Camera {
                                    device_id,
                                    name,
                                    _stream: s,
                                    sound: snd,
                                },
                            );
                            // Put the new phone on Preview so its border goes green.
                            engine.command(Command::SetPreview(input));
                        }
                        Err(e) => eprintln!("CAM {camera}: couldn't start FFmpeg: {e}"),
                    }
                }
                LinkEvent::Status { device_id, status } => {
                    let _ = (device_id, status);
                }
                LinkEvent::Talk { device_id, on } => {
                    let who = cameras
                        .lock()
                        .iter()
                        .find(|(_, c)| c.device_id == device_id)
                        .map(|(n, c)| format!("CAM {n} ({})", c.name))
                        .unwrap_or(device_id);
                    println!(
                        "{who} {}",
                        if on { "is talking" } else { "stopped talking" }
                    );
                }
                LinkEvent::Disconnected { device_id } => {
                    let mut cams = cameras.lock();
                    if let Some(n) = cams
                        .iter()
                        .find(|(_, c)| c.device_id == device_id)
                        .map(|(n, _)| *n)
                    {
                        let cam = cams.remove(&n).unwrap();
                        sound.remove_input(cam.sound.id());
                        // The input stays, so the engine holds the last
                        // picture and then shows black, as on a lost cable.
                        println!("CAM {n} ({}) left.", cam.name);
                    }
                }
            }
        }

        while let Ok(line) = lines.try_recv() {
            let line = line.trim();
            let mut words = line.split_whitespace();
            match words.next() {
                Some("a") => match pending.pop() {
                    Some(d) => link.accept(&d),
                    None => println!("No phone is waiting."),
                },
                Some("r") => {
                    if let Some(d) = pending.pop() {
                        link.reject(&d);
                    }
                }
                Some("c") => engine.command(Command::Cut),
                Some("m") => engine.command(Command::Auto { frames: 15 }),
                Some("t") => {
                    talk = !talk;
                    link.set_talk_all(talk);
                    println!("Talk to all {}", if talk { "on" } else { "off" });
                }
                Some("z") => {
                    let ratio: f32 = words.next().and_then(|s| s.parse().ok()).unwrap_or(1.0);
                    for c in cameras.lock().values() {
                        link.set_zoom(&c.device_id, ratio);
                    }
                }
                Some("q") => return,
                Some(n) if n.parse::<u32>().is_ok() => {
                    engine.command(Command::SetPreview(InputId(n.parse().unwrap())))
                }
                _ => {}
            }
        }

        if let Some(at) = next_switch
            && Instant::now() >= at
        {
            // Alternate between the first phone and the test pattern.
            if let Some(&n) = cameras.lock().keys().min() {
                let to = if on_phone { bars } else { InputId(n) };
                engine.command(Command::SetPreview(to));
                engine.command(Command::Cut);
                // Keep the other one on Preview so its border is green.
                engine.command(Command::SetPreview(if on_phone {
                    InputId(n)
                } else {
                    bars
                }));
                on_phone = !on_phone;
            }
            next_switch = Some(at + Duration::from_secs(switch.unwrap()));
        }

        if Instant::now() >= next_report {
            let s = engine.stats();
            let t = engine.tally();
            let m = sound.reading();
            for (n, c) in cameras.lock().iter() {
                let id = InputId(*n);
                println!(
                    "{:>4.0} s  CAM {n} {}: {} frames in, sound buffer {:.0} ms, gaps {}, {}",
                    start.elapsed().as_secs_f32(),
                    c.name,
                    engine.frames_received(id),
                    c.sound.fill_ms(),
                    c.sound.underruns(),
                    if t.live.contains(&id) {
                        "LIVE"
                    } else if t.next.contains(&id) {
                        "next"
                    } else {
                        "off air"
                    }
                );
            }
            println!(
                "       Program: {} frames, {} skipped by the clock; mix peak {:.0} dB",
                s.frames, s.skipped, m.master.peak_db
            );
            next_report += Duration::from_secs(5);
        }
        std::thread::sleep(Duration::from_millis(20));
    }
}
