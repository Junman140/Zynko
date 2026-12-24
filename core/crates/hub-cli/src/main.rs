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
//! Preview, `c` cut, `m` mix, `t` talk to all on/off (your microphone,
//! `--mic` names it), `beep` send a test tone, `z 2.0` zoom all, `q` quit.
//! Operators' talkback plays on this computer's speaker.
//!
//! Stream settings: `--height 720`, `--bitrate 6000`, `--codec hevc`, `--fps 30`.
//!
//! cargo run --release -p zynko-hub-cli -- --switch 5 --seconds 120

use std::collections::HashMap;
use std::io::{BufRead, Read, Write};
use std::path::PathBuf;
use std::process::{Child, ChildStdin, Command as Proc, Stdio};
use std::sync::Arc;
use std::sync::mpsc::{Receiver, channel};
use std::time::{Duration, Instant};

use parking_lot::Mutex;
use zynko_audio::{ChannelSettings, NETWORK_BUFFER_MS, Preset, SoundEngine, SoundInput};
use zynko_discovery::{Advertiser, DeviceIdentity, HubAnnouncement};
use zynko_engine::compositor::CpuCompositorConfig;
use zynko_engine::{Command, CpuCompositor, Engine, EngineConfig, FrameRate, InputId, testsrc};
use zynko_link::{
    HubLink, LinkConfig, LinkEvent, StreamAdapter, StreamSettings, VOICE_FRAME, VOICE_RATE,
};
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
    stream: StreamInput,
    last_samples: std::cell::Cell<u64>,
    last_frames: std::cell::Cell<u64>,
    /// Steps the phone's picture size to what it can keep up with.
    adapter: std::cell::RefCell<StreamAdapter>,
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

/// The hub operator's microphone, read through FFmpeg while Talk is on.
fn start_mic(link: Arc<HubLink>, mic: &str) -> std::io::Result<Child> {
    let mut args: Vec<String> = Vec::new();
    if cfg!(windows) {
        args.extend([
            "-f".into(),
            "dshow".into(),
            "-i".into(),
            format!("audio={mic}"),
        ]);
    } else {
        args.extend(["-f".into(), "pulse".into(), "-i".into(), mic.into()]);
    }
    let mut child = Proc::new("ffmpeg")
        .args([
            "-hide_banner",
            "-loglevel",
            "error",
            "-nostdin",
            "-fflags",
            "nobuffer",
        ])
        .args(&args)
        .args([
            "-ac",
            "1",
            "-ar",
            &VOICE_RATE.to_string(),
            "-f",
            "s16le",
            "pipe:1",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .spawn()?;
    let mut out = child.stdout.take().unwrap();
    std::thread::spawn(move || {
        let mut buf = vec![0u8; VOICE_FRAME * 2];
        let mut seq = 0u64;
        while out.read_exact(&mut buf).is_ok() {
            let samples: Vec<i16> = buf
                .chunks_exact(2)
                .map(|b| i16::from_le_bytes([b[0], b[1]]))
                .collect();
            link.send_voice_all(seq, &samples);
            seq += 1;
        }
    });
    Ok(child)
}

/// Sends a one-second tone to every phone, to check the earpiece.
fn send_beep(link: Arc<HubLink>) {
    std::thread::spawn(move || {
        for seq in 0..50u64 {
            let samples: Vec<i16> = (0..VOICE_FRAME)
                .map(|i| {
                    let t = (seq as usize * VOICE_FRAME + i) as f32 / VOICE_RATE as f32;
                    ((t * 600.0 * std::f32::consts::TAU).sin() * 9000.0) as i16
                })
                .collect();
            link.send_voice_all(seq, &samples);
            std::thread::sleep(Duration::from_millis(20));
        }
    });
}

/// The hub's speaker for the operators' voices, played through ffplay.
fn start_speaker() -> std::io::Result<(Child, ChildStdin)> {
    let mut child = Proc::new("ffplay")
        .args([
            "-hide_banner",
            "-loglevel",
            "error",
            "-nodisp",
            "-fflags",
            "nobuffer",
            "-flags",
            "low_delay",
            "-probesize",
            "32",
            "-f",
            "s16le",
            "-sample_rate",
        ])
        .arg(VOICE_RATE.to_string())
        .args(["-ch_layout", "mono", "-i", "pipe:0"])
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::inherit())
        .spawn()?;
    let stdin = child.stdin.take().unwrap();
    Ok((child, stdin))
}

/// This computer's own IPv4 addresses, read from the routing table's view
/// of each network the hub can reach.
fn local_addresses() -> Vec<String> {
    let mut out = Vec::new();
    // Linux and macOS: `hostname -I`/`ifconfig` differ, so ask the OS.
    if let Ok(o) = Proc::new(if cfg!(windows) {
        "ipconfig"
    } else {
        "hostname"
    })
    .args(if cfg!(windows) { vec![] } else { vec!["-I"] })
    .output()
    {
        let text = String::from_utf8_lossy(&o.stdout);
        for word in text.split_whitespace() {
            let w = word.trim_end_matches(|c: char| !c.is_ascii_digit());
            if let Ok(ip) = w.parse::<std::net::Ipv4Addr>()
                && !ip.is_loopback()
                && !ip.is_unspecified()
                && ip.octets()[3] != 255
                && !ip.to_string().starts_with("255.")
                && !out.contains(&ip.to_string())
            {
                out.push(ip.to_string());
            }
        }
    }
    out
}

fn level_db(samples: &[i16]) -> f32 {
    let peak = samples.iter().map(|s| s.unsigned_abs()).max().unwrap_or(0) as f32;
    20.0 * (peak.max(1.0) / 32768.0).log10()
}

fn main() {
    let name = arg("--name").unwrap_or_else(|| "Zynko Hub".into());
    let port: u16 = arg("--port").and_then(|s| s.parse().ok()).unwrap_or(9700);
    let seconds: Option<u64> = arg("--seconds").and_then(|s| s.parse().ok());
    let switch: Option<u64> = arg("--switch").and_then(|s| s.parse().ok());
    let accept_all = flag("--accept");
    let mic_name = arg("--mic").unwrap_or_else(|| "default".into());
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
    println!(
        "Open Zynko Camera on the phone, on the same Wi-Fi or on a USB cable with USB tethering on."
    );
    println!("If the phone doesn't find the hub, type one of these addresses on it:");
    for ip in local_addresses() {
        println!("  {ip}");
    }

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
    let mut mic: Option<Child> = None;
    let mut speaker: Option<(Child, ChildStdin)> = None;
    let mut heard: HashMap<String, (f32, u32)> = HashMap::new();
    // Each camera's NDI output is made once and kept across reconnects.
    let mut camera_outputs = std::collections::HashSet::new();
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
                    if camera_outputs.insert(camera) {
                        match ProgramSink::new(ndi.clone(), &format!("Zynko CAM {camera}"), rate) {
                            Ok(out) => engine.add_input_sink(input, Box::new(out)),
                            Err(e) => eprintln!("CAM {camera} NDI output: {e:?}"),
                        }
                    }
                    // A phone that comes back replaces its old stream.
                    if let Some(old) = cameras.lock().remove(&camera) {
                        sound.remove_input(old.sound.id());
                    }
                    // Phone sound arrives in bursts over the network.
                    let snd = sound.add_input_buffered(
                        ChannelSettings::microphone(&name),
                        2,
                        48_000,
                        NETWORK_BUFFER_MS,
                    );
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
                                    stream: s,
                                    last_samples: Default::default(),
                                    last_frames: Default::default(),
                                    adapter: std::cell::RefCell::new(StreamAdapter::new(&stream)),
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
                LinkEvent::Voice { device_id, samples } => {
                    let e = heard.entry(device_id).or_insert((-120.0, 0));
                    e.0 = e.0.max(level_db(&samples));
                    e.1 += 1;
                    if speaker.is_none() {
                        speaker = start_speaker()
                            .map_err(|e| eprintln!("Couldn't open the speaker: {e}"))
                            .ok();
                    }
                    if let Some((_, input)) = speaker.as_mut() {
                        let bytes: Vec<u8> = samples.iter().flat_map(|s| s.to_le_bytes()).collect();
                        if input.write_all(&bytes).is_err() {
                            speaker = None;
                        }
                    }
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
                    if talk {
                        match start_mic(link.clone(), &mic_name) {
                            Ok(c) => mic = Some(c),
                            Err(e) => eprintln!("Couldn't open the microphone: {e}"),
                        }
                    } else if let Some(mut c) = mic.take() {
                        let _ = c.kill();
                        let _ = c.wait();
                    }
                    println!("Talk to all {}", if talk { "on" } else { "off" });
                }
                Some("beep") => {
                    link.set_talk_all(true);
                    send_beep(link.clone());
                    println!("Sent a one-second tone to every phone.");
                    let l = link.clone();
                    std::thread::spawn(move || {
                        std::thread::sleep(Duration::from_millis(1200));
                        l.set_talk_all(false);
                    });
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
                // What arrived in the last 5 s, as a share of real time.
                let st = c.stream.stats();
                let fps = (st.video_frames - c.last_frames.get()) as f32 / 5.0;
                let snd =
                    (st.audio_samples - c.last_samples.get()) as f32 / (5.0 * 48_000.0) * 100.0;
                c.last_frames.set(st.video_frames);
                c.last_samples.set(st.audio_samples);
                if let Some(next) = c.adapter.borrow_mut().observe(fps) {
                    println!(
                        "       CAM {n} delivers {fps:.0} of {} fps: asking it for {}p at {} kbps",
                        next.fps, next.height, next.bitrate_kbps
                    );
                    link.set_stream(&c.device_id, next);
                }
                println!(
                    "{:>4.0} s  CAM {n} {}: {fps:.1} fps, sound {snd:.0}% of real time, {} frames in, sound buffer {:.0} ms, gaps {}, {}",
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
            for (d, (peak, frames)) in heard.drain() {
                let who = cameras
                    .lock()
                    .iter()
                    .find(|(_, c)| c.device_id == d)
                    .map(|(n, _)| format!("CAM {n}"))
                    .unwrap_or(d);
                println!(
                    "       Talkback from {who}: {:.1} s of voice, peak {peak:.0} dB",
                    frames as f32 * VOICE_FRAME as f32 / VOICE_RATE as f32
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
