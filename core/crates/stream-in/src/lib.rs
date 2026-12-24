//! A camera that sends a compressed stream (the Zynko phone app, or any
//! SRT encoder such as a hardware box or OBS) becomes a hub input.
//!
//! The phone encodes H.264 or HEVC in hardware and sends it with AAC sound
//! in MPEG-TS over SRT: a tenth of the Wi-Fi that full NDI needs, and SRT
//! resends lost packets within its latency window. The hub runs FFmpeg to
//! receive and decode (in hardware where the PC has it), takes the picture
//! as BGRA on FFmpeg's output pipe and the sound as 48 kHz float on a
//! local socket. If the stream stops, FFmpeg is restarted and waits for
//! the camera to come back.

use std::io::{BufReader, Read};
use std::net::TcpListener;
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::thread::JoinHandle;
use std::time::Duration;

use zynko_engine::VideoFrame;

#[derive(Clone, Debug)]
pub struct StreamConfig {
    /// The port the hub listens on; the camera connects to it.
    pub port: u16,
    /// SRT latency: how long lost packets may be resent. 120 ms suits
    /// church Wi-Fi; raise it on a busy network.
    pub latency_ms: u32,
    /// Size the picture is delivered at (letterboxed if the shape differs).
    pub width: u32,
    pub height: u32,
    /// Path to the ffmpeg program (shipped with the hub on Windows).
    pub ffmpeg: PathBuf,
    /// An SRT passphrase both sides share, so nobody else on the network
    /// can feed or watch the camera (10 to 79 characters).
    pub passphrase: Option<String>,
}

impl Default for StreamConfig {
    fn default() -> Self {
        Self {
            port: 9710,
            // The phone asks for more on Wi-Fi; SRT uses the larger of the two.
            latency_ms: 40,
            width: 1920,
            height: 1080,
            ffmpeg: PathBuf::from("ffmpeg"),
            passphrase: None,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct StreamStats {
    pub video_frames: u64,
    pub audio_samples: u64,
    /// How many times the camera connected (1 is one unbroken session).
    pub sessions: u64,
    pub connected: bool,
}

type VideoFn = Box<dyn FnMut(VideoFrame) + Send>;
type AudioFn = Box<dyn FnMut(u32, &[&[f32]]) + Send>;

struct Shared {
    stop: AtomicBool,
    video: AtomicU64,
    audio: AtomicU64,
    sessions: AtomicU64,
    connected: AtomicBool,
    child: parking_lot_free::Slot,
    /// The picture size FFmpeg delivers, read when each session starts.
    /// Following the phone's own size avoids decoding a small picture
    /// into a large one; the engine scales it once, into Program.
    size: std::sync::atomic::AtomicU64,
    /// Turn every picture a half turn: the phone is held upside down from
    /// how its stream started. Takes effect on the next frame.
    turned: AtomicBool,
    /// Flip every picture left to right (the operator's mirror switch).
    mirrored: AtomicBool,
}

/// A tiny Mutex<Option<Child>> without pulling in a lock crate.
mod parking_lot_free {
    use std::process::Child;
    use std::sync::Mutex;

    #[derive(Default)]
    pub struct Slot(Mutex<Option<Child>>);

    impl Slot {
        pub fn set(&self, c: Option<Child>) {
            *self.0.lock().unwrap() = c;
        }
        /// Stops FFmpeg and reaps it, so no finished process is left behind.
        pub fn kill(&self) {
            if let Some(c) = self.0.lock().unwrap().as_mut() {
                let _ = c.kill();
                let _ = c.wait();
            }
        }
    }
}

pub struct StreamInput {
    shared: Arc<Shared>,
    thread: Option<JoinHandle<()>>,
}

impl StreamInput {
    /// Starts listening. `on_video` gets each decoded frame, `on_audio`
    /// each block of sound (48 kHz, left and right).
    pub fn listen(
        config: StreamConfig,
        on_video: impl FnMut(VideoFrame) + Send + 'static,
        on_audio: impl FnMut(u32, &[&[f32]]) + Send + 'static,
    ) -> std::io::Result<Self> {
        // Fail now, not later, if FFmpeg is missing.
        Command::new(&config.ffmpeg)
            .arg("-version")
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()?;
        let shared = Arc::new(Shared {
            stop: AtomicBool::new(false),
            video: AtomicU64::new(0),
            audio: AtomicU64::new(0),
            sessions: AtomicU64::new(0),
            connected: AtomicBool::new(false),
            child: Default::default(),
            size: AtomicU64::new(pack(config.width, config.height)),
            turned: AtomicBool::new(false),
            mirrored: AtomicBool::new(false),
        });
        let s = shared.clone();
        let mut on_video: VideoFn = Box::new(on_video);
        let mut on_audio: AudioFn = Box::new(on_audio);
        let thread = std::thread::Builder::new()
            .name(format!("zynko-stream-in {}", config.port))
            .spawn(move || {
                while !s.stop.load(Ordering::Relaxed) {
                    if let Err(e) = run_session(&config, &s, &mut on_video, &mut on_audio) {
                        eprintln!("stream input on port {}: {e}", config.port);
                    }
                    s.connected.store(false, Ordering::Relaxed);
                    if !s.stop.load(Ordering::Relaxed) {
                        std::thread::sleep(Duration::from_millis(300));
                    }
                }
            })?;
        Ok(Self {
            shared,
            thread: Some(thread),
        })
    }

    /// The size to decode to from the next session on. A phone restarts
    /// its stream when its size changes, so the new size applies at once.
    pub fn set_size(&self, width: u32, height: u32) {
        if width >= 16 && height >= 16 {
            self.shared
                .size
                .store(pack(width & !1, height & !1), Ordering::Relaxed);
        }
    }

    /// Turn the picture a half turn from the next frame on, with no restart.
    pub fn set_turned(&self, on: bool) {
        self.shared.turned.store(on, Ordering::Relaxed);
    }

    /// Flip the picture left to right from the next frame on, no restart.
    pub fn set_mirrored(&self, on: bool) {
        self.shared.mirrored.store(on, Ordering::Relaxed);
    }

    pub fn stats(&self) -> StreamStats {
        StreamStats {
            video_frames: self.shared.video.load(Ordering::Relaxed),
            audio_samples: self.shared.audio.load(Ordering::Relaxed),
            sessions: self.shared.sessions.load(Ordering::Relaxed),
            connected: self.shared.connected.load(Ordering::Relaxed),
        }
    }
}

impl Drop for StreamInput {
    fn drop(&mut self) {
        self.shared.stop.store(true, Ordering::Relaxed);
        self.shared.child.kill();
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

fn pack(w: u32, h: u32) -> u64 {
    ((w as u64) << 32) | h as u64
}

fn unpack(v: u64) -> (u32, u32) {
    ((v >> 32) as u32, v as u32)
}

fn srt_url(c: &StreamConfig) -> String {
    // tsbpd=0: hand each packet on as soon as it's in order, instead of
    // replaying it on the phone's own timestamps. Those timestamps are when
    // the camera took the frame, so any lag while the phone's encoder was
    // starting got locked in as delay for the whole session (measured at
    // 0.7 to 1.3 s). Lost packets are still resent; "latency" now only
    // tells the phone how long it may keep trying.
    let mut url = format!(
        "srt://0.0.0.0:{}?mode=listener&latency={}&transtype=live&tsbpd=0",
        c.port,
        c.latency_ms as u64 * 1000
    );
    if let Some(p) = &c.passphrase {
        url.push_str("&pbkeylen=16&passphrase=");
        url.push_str(&p.replace('&', "%26"));
    }
    url
}

/// The FFmpeg arguments: receive, decode, deliver BGRA on stdout and
/// 48 kHz stereo float to the local sound socket.
pub fn ffmpeg_args(c: &StreamConfig, audio_port: u16) -> Vec<String> {
    let (w, h) = (c.width, c.height);
    let vf = format!(
        "scale={w}:{h}:force_original_aspect_ratio=decrease,pad={w}:{h}:(ow-iw)/2:(oh-ih)/2,format=bgra"
    );
    [
        "-hide_banner",
        "-loglevel",
        "error",
        "-nostdin",
        // Software decoding: a phone's 1080p or smaller picture is cheap to
        // decode, and hardware decoders hold several frames before handing
        // one back. Slice threads only: frame threads hold one frame each.
        "-threads",
        "2",
        "-thread_type",
        "slice",
        // Not "nobuffer": it throws away the packets read while probing,
        // which is the first key frame and a second of picture.
        "-fflags",
        "discardcorrupt",
        "-flags",
        "low_delay",
        // No waiting in the MPEG-TS reader to reorder packets.
        "-max_delay",
        "0",
        "-probesize",
        "65536",
        "-analyzeduration",
        "300000",
        "-i",
        &srt_url(c),
        "-map",
        "0:v:0",
        "-vf",
        &vf,
        "-fps_mode",
        "passthrough",
        "-f",
        "rawvideo",
        "pipe:1",
        "-map",
        "0:a:0",
        "-ar",
        "48000",
        "-ac",
        "2",
        "-f",
        "f32le",
        &format!("tcp://127.0.0.1:{audio_port}"),
    ]
    .iter()
    .map(|s| s.to_string())
    .chain(
        // For checking a camera: ZYNKO_RECORD_TS=/path keeps a copy of the
        // stream exactly as it arrived.
        std::env::var("ZYNKO_RECORD_TS")
            .ok()
            .filter(|p| !p.is_empty())
            .map(|p| {
                ["-map", "0", "-c", "copy", "-f", "mpegts", "-y"]
                    .iter()
                    .map(|s| s.to_string())
                    .chain([format!("{p}.{}.ts", c.port)])
                    .collect::<Vec<_>>()
            })
            .unwrap_or_default(),
    )
    .collect()
}

fn run_session(
    c: &StreamConfig,
    s: &Arc<Shared>,
    on_video: &mut VideoFn,
    on_audio: &mut AudioFn,
) -> std::io::Result<()> {
    let (width, height) = unpack(s.size.load(Ordering::Relaxed));
    let c = &StreamConfig {
        width,
        height,
        ..c.clone()
    };
    let sound = TcpListener::bind("127.0.0.1:0")?;
    let audio_port = sound.local_addr()?.port();
    let mut child: Child = Command::new(&c.ffmpeg)
        .args(ffmpeg_args(c, audio_port))
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .spawn()?;
    let mut stdout = child.stdout.take().expect("piped stdout");
    s.child.set(Some(child));

    // Sound: FFmpeg connects once the stream is open.
    let audio_thread = {
        let s = s.clone();
        let mut on_audio = std::mem::replace(on_audio, Box::new(|_, _| {}));
        std::thread::spawn(move || {
            if let Ok((sock, _)) = sound.accept() {
                let mut r = BufReader::with_capacity(1 << 16, sock);
                let mut buf = vec![0u8; 480 * 2 * 4];
                let (mut l, mut rr) = (vec![0f32; 480], vec![0f32; 480]);
                while r.read_exact(&mut buf).is_ok() {
                    for (i, fr) in buf.chunks_exact(8).enumerate() {
                        l[i] = f32::from_le_bytes(fr[0..4].try_into().unwrap());
                        rr[i] = f32::from_le_bytes(fr[4..8].try_into().unwrap());
                    }
                    s.audio.fetch_add(480, Ordering::Relaxed);
                    on_audio(48_000, &[&l, &rr]);
                }
            }
            on_audio
        })
    };

    // Picture: fixed-size BGRA frames on stdout.
    let size = c.width as usize * c.height as usize * 4;
    let mut first = true;
    loop {
        let mut data = vec![0u8; size];
        if stdout.read_exact(&mut data).is_err() {
            break;
        }
        if first {
            first = false;
            s.sessions.fetch_add(1, Ordering::Relaxed);
            s.connected.store(true, Ordering::Relaxed);
        }
        s.video.fetch_add(1, Ordering::Relaxed);
        orient(
            &mut data,
            c.width as usize,
            s.turned.load(Ordering::Relaxed),
            s.mirrored.load(Ordering::Relaxed),
        );
        if let Some(f) = VideoFrame::from_bgra(c.width, c.height, data) {
            on_video(f);
        }
    }
    s.child.kill();
    s.child.set(None);
    // Unblock the sound thread if FFmpeg never connected to it.
    let _ = std::net::TcpStream::connect(("127.0.0.1", audio_port));
    if let Ok(cb) = audio_thread.join() {
        *on_audio = cb;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn listener_url_and_args() {
        let c = StreamConfig {
            passphrase: Some("church-cams-2026".into()),
            ..Default::default()
        };
        let a = ffmpeg_args(&c, 5555);
        let url = &a[a.iter().position(|x| x == "-i").unwrap() + 1];
        assert!(url.starts_with("srt://0.0.0.0:9710?mode=listener&latency=40000"));
        assert!(url.contains("passphrase=church-cams-2026"));
        assert!(a.contains(&"tcp://127.0.0.1:5555".to_string()));
        assert!(a.iter().any(|x| x.contains("scale=1920:1080")));
    }
}

/// Turns and mirrors a BGRA picture in place. A half turn and a mirror
/// together are just an upside-down flip.
fn orient(data: &mut [u8], width: usize, turned: bool, mirrored: bool) {
    match (turned, mirrored) {
        (false, false) => {}
        (true, false) => turn_half(data),
        (false, true) => mirror_rows(data, width),
        (true, true) => {
            turn_half(data);
            mirror_rows(data, width);
        }
    }
}

/// Flips each row of a BGRA picture left to right, in place.
fn mirror_rows(data: &mut [u8], width: usize) {
    if width == 0 {
        return;
    }
    for row in data.chunks_exact_mut(width * 4) {
        for i in 0..width / 2 {
            let j = width - 1 - i;
            for k in 0..4 {
                row.swap(i * 4 + k, j * 4 + k);
            }
        }
    }
}

/// Turns a BGRA picture a half turn in place: the last pixel becomes the
/// first. Upside down and left-right at once, which is exactly a phone held
/// the other way round.
fn turn_half(data: &mut [u8]) {
    let n = data.len() / 4;
    for i in 0..n / 2 {
        let j = n - 1 - i;
        for k in 0..4 {
            data.swap(i * 4 + k, j * 4 + k);
        }
    }
}

#[cfg(test)]
mod turn_tests {
    #[test]
    fn half_turn_reverses_pixels() {
        let mut d: Vec<u8> = (0..12).collect(); // 3 pixels
        super::turn_half(&mut d);
        assert_eq!(d, vec![8, 9, 10, 11, 4, 5, 6, 7, 0, 1, 2, 3]);
    }

    #[test]
    fn mirror_flips_each_row() {
        // 2x2 picture: pixels a b / c d, one byte each repeated 4 times.
        let px = |v: u8| [v; 4];
        let mut d: Vec<u8> = [px(1), px(2), px(3), px(4)].concat();
        super::mirror_rows(&mut d, 2);
        assert_eq!(d, [px(2), px(1), px(4), px(3)].concat());
        let mut d: Vec<u8> = [px(1), px(2), px(3), px(4)].concat();
        super::orient(&mut d, 2, true, true);
        assert_eq!(
            d,
            [px(3), px(4), px(1), px(2)].concat(),
            "turned + mirrored = upside down"
        );
    }
}
