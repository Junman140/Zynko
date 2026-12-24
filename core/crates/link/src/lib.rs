//! The hub's control link to each Zynko phone.
//!
//! A phone finds the hub (mDNS, or the address typed in) and opens TLS to
//! it. The first time, the phone and the hub both show a six-digit code
//! made from the hub's certificate and the phone's nonce; the hub operator
//! checks they match and taps Accept. The phone then keeps a token and
//! pins the hub's certificate, so later it reconnects by itself. Over the
//! link the hub sends tally, zoom and talkback state and the phone sends
//! its status; the picture itself goes over SRT (`zynko-stream-in`).

pub mod adapt;
pub mod messages;
pub mod store;

use std::collections::HashMap;
use std::io::{BufRead, BufReader, ErrorKind, Write};
use std::net::{TcpListener, TcpStream};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use rand::RngCore;
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use zynko_pairing::CameraIdentity;

pub use adapt::StreamAdapter;
pub use messages::{
    HubMsg, LINK_VERSION, PhoneMsg, PhoneStatus, StreamSettings, VOICE_FRAME, VOICE_RATE,
    decode_voice, encode_voice, pairing_code,
};
pub use store::{PairedPhone, PhoneStore};

pub struct LinkConfig {
    /// TCP port for the link; 0 picks a free one.
    pub port: u16,
    pub hub_name: String,
    pub identity: CameraIdentity,
    /// Where paired phones are remembered; None keeps them in memory.
    pub store: Option<PathBuf>,
    /// Camera n sends its picture to `srt_base_port + n`.
    pub srt_base_port: u16,
    pub stream: StreamSettings,
}

#[derive(Clone, Debug, PartialEq)]
pub enum LinkEvent {
    /// A new phone wants to pair: show `code` and ask the operator.
    PairRequest {
        device_id: String,
        name: String,
        model: String,
        code: String,
    },
    Connected {
        device_id: String,
        camera: u32,
        name: String,
        srt_port: u16,
        srt_passphrase: String,
    },
    Status {
        device_id: String,
        status: PhoneStatus,
    },
    Talk {
        device_id: String,
        on: bool,
    },
    /// A camera operator's voice (16 kHz mono) while they hold Talk.
    Voice {
        device_id: String,
        samples: Vec<i16>,
    },
    Disconnected {
        device_id: String,
    },
}

enum Decision {
    Accept,
    Reject,
}

struct Conn {
    out: Sender<HubMsg>,
}

struct Shared {
    stop: AtomicBool,
    store: Mutex<PhoneStore>,
    conns: Mutex<HashMap<String, Conn>>,
    pending: Mutex<HashMap<String, Sender<Decision>>>,
    events: Mutex<Sender<LinkEvent>>,
    hub_name: String,
    fingerprint: String,
    srt_base_port: u16,
    stream: StreamSettings,
}

pub struct HubLink {
    shared: Arc<Shared>,
    port: u16,
    thread: Option<JoinHandle<()>>,
}

fn random_hex(bytes: usize) -> String {
    let mut b = vec![0u8; bytes];
    rand::thread_rng().fill_bytes(&mut b);
    b.iter().map(|x| format!("{x:02x}")).collect()
}

fn tls_config(identity: &CameraIdentity) -> std::io::Result<Arc<rustls::ServerConfig>> {
    let cert = CertificateDer::from(identity.cert_der().to_vec());
    let key = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(identity.key_der().to_vec()));
    rustls::ServerConfig::builder_with_provider(Arc::new(rustls::crypto::ring::default_provider()))
        .with_protocol_versions(rustls::DEFAULT_VERSIONS)
        .and_then(|b| b.with_no_client_auth().with_single_cert(vec![cert], key))
        .map(Arc::new)
        .map_err(|e| std::io::Error::other(e.to_string()))
}

impl HubLink {
    pub fn start(config: LinkConfig) -> std::io::Result<(Self, Receiver<LinkEvent>)> {
        let tls = tls_config(&config.identity)?;
        let listener = TcpListener::bind(("0.0.0.0", config.port))?;
        let port = listener.local_addr()?.port();
        listener.set_nonblocking(true)?;
        let (tx, rx) = channel();
        let shared = Arc::new(Shared {
            stop: AtomicBool::new(false),
            store: Mutex::new(PhoneStore::open(config.store)),
            conns: Mutex::new(HashMap::new()),
            pending: Mutex::new(HashMap::new()),
            events: Mutex::new(tx),
            hub_name: config.hub_name,
            fingerprint: config.identity.fingerprint().to_string(),
            srt_base_port: config.srt_base_port,
            stream: config.stream,
        });
        let s = shared.clone();
        let thread = std::thread::Builder::new()
            .name("zynko-link".into())
            .spawn(move || {
                while !s.stop.load(Ordering::Relaxed) {
                    match listener.accept() {
                        Ok((sock, _)) => {
                            let (s, tls) = (s.clone(), tls.clone());
                            std::thread::spawn(move || {
                                let _ = serve(sock, tls, &s);
                            });
                        }
                        Err(e) if e.kind() == ErrorKind::WouldBlock => {
                            std::thread::sleep(Duration::from_millis(50));
                        }
                        Err(_) => std::thread::sleep(Duration::from_millis(200)),
                    }
                }
            })?;
        Ok((
            Self {
                shared,
                port,
                thread: Some(thread),
            },
            rx,
        ))
    }

    pub fn port(&self) -> u16 {
        self.port
    }

    pub fn fingerprint(&self) -> &str {
        &self.shared.fingerprint
    }

    /// The operator says the codes match.
    pub fn accept(&self, device_id: &str) {
        if let Some(tx) = self.shared.pending.lock().unwrap().remove(device_id) {
            let _ = tx.send(Decision::Accept);
        }
    }

    pub fn reject(&self, device_id: &str) {
        if let Some(tx) = self.shared.pending.lock().unwrap().remove(device_id) {
            let _ = tx.send(Decision::Reject);
        }
    }

    /// Forgets a phone: it has to pair again.
    pub fn forget(&self, device_id: &str) {
        self.shared.store.lock().unwrap().remove(device_id);
        self.shared.conns.lock().unwrap().remove(device_id);
    }

    pub fn paired(&self) -> Vec<(String, PairedPhone)> {
        self.shared
            .store
            .lock()
            .unwrap()
            .all()
            .map(|(k, v)| (k.clone(), v.clone()))
            .collect()
    }

    fn send(&self, device_id: &str, msg: HubMsg) -> bool {
        self.shared
            .conns
            .lock()
            .unwrap()
            .get(device_id)
            .map(|c| c.out.send(msg).is_ok())
            .unwrap_or(false)
    }

    pub fn set_tally(&self, device_id: &str, live: bool, next: bool) -> bool {
        self.send(device_id, HubMsg::Tally { live, next })
    }

    pub fn set_zoom(&self, device_id: &str, ratio: f32) -> bool {
        self.send(device_id, HubMsg::Zoom { ratio })
    }

    pub fn set_talk(&self, device_id: &str, on: bool) -> bool {
        self.send(device_id, HubMsg::Talk { on })
    }

    /// Mirror one camera's picture or not; the phone applies it to its
    /// preview and reports it back, and the hub then flips its picture.
    pub fn set_mirror(&self, device_id: &str, on: bool) -> bool {
        self.send(device_id, HubMsg::Mirror { on })
    }

    /// Talk to every connected phone at once.
    pub fn set_talk_all(&self, on: bool) {
        for c in self.shared.conns.lock().unwrap().values() {
            let _ = c.out.send(HubMsg::Talk { on });
        }
    }

    /// Sends the hub operator's voice (16 kHz mono, any length; 20 ms is
    /// usual) to one phone.
    pub fn send_voice(&self, device_id: &str, seq: u64, samples: &[i16]) -> bool {
        self.send(
            device_id,
            HubMsg::Voice {
                seq,
                pcm: encode_voice(samples),
            },
        )
    }

    /// Sends the hub operator's voice to every connected phone.
    pub fn send_voice_all(&self, seq: u64, samples: &[i16]) {
        let pcm = encode_voice(samples);
        for c in self.shared.conns.lock().unwrap().values() {
            let _ = c.out.send(HubMsg::Voice {
                seq,
                pcm: pcm.clone(),
            });
        }
    }

    /// Asks a phone to send its picture with new settings.
    pub fn set_stream(&self, device_id: &str, stream: StreamSettings) -> bool {
        self.send(device_id, HubMsg::Stream { stream })
    }

    pub fn request_key_frame(&self, device_id: &str) -> bool {
        self.send(device_id, HubMsg::KeyFrame)
    }

    pub fn connected(&self) -> Vec<String> {
        self.shared.conns.lock().unwrap().keys().cloned().collect()
    }
}

impl Drop for HubLink {
    fn drop(&mut self) {
        self.shared.stop.store(true, Ordering::Relaxed);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

type Tls = rustls::StreamOwned<rustls::ServerConnection, TcpStream>;

fn write_msg(stream: &mut Tls, msg: &HubMsg) -> std::io::Result<()> {
    let mut line = serde_json::to_vec(msg)?;
    line.push(b'\n');
    stream.write_all(&line)?;
    stream.flush()
}

/// Reads one line, waiting up to `wait`. Ok(None) means nothing yet.
fn read_msg(
    reader: &mut BufReader<Tls>,
    partial: &mut String,
) -> std::io::Result<Option<PhoneMsg>> {
    match reader.read_line(partial) {
        Ok(0) => Err(ErrorKind::UnexpectedEof.into()),
        Ok(_) => {
            let line = std::mem::take(partial);
            serde_json::from_str(line.trim())
                .map(Some)
                .map_err(|e| std::io::Error::new(ErrorKind::InvalidData, e))
        }
        Err(e) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => Ok(None),
        Err(e) => Err(e),
    }
}

fn serve(sock: TcpStream, tls: Arc<rustls::ServerConfig>, s: &Arc<Shared>) -> std::io::Result<()> {
    sock.set_nodelay(true)?;
    sock.set_nonblocking(false)?;
    sock.set_read_timeout(Some(Duration::from_millis(40)))?;
    let conn = rustls::ServerConnection::new(tls).map_err(std::io::Error::other)?;
    let mut reader = BufReader::new(rustls::StreamOwned::new(conn, sock));
    let mut partial = String::new();

    // Hello within 5 seconds.
    let start = Instant::now();
    let hello = loop {
        if let Some(m) = read_msg(&mut reader, &mut partial)? {
            break m;
        }
        if start.elapsed() > Duration::from_secs(5) {
            return Err(ErrorKind::TimedOut.into());
        }
    };
    let PhoneMsg::Hello {
        version,
        device_id,
        name,
        model,
        token,
        nonce,
    } = hello
    else {
        return Err(ErrorKind::InvalidData.into());
    };
    if version != LINK_VERSION {
        let reason = format!(
            "This phone app uses link version {version}; the hub uses {LINK_VERSION}. Update both to the same Zynko release."
        );
        write_msg(reader.get_mut(), &HubMsg::Rejected { reason })?;
        return Ok(());
    }

    let known = token
        .as_deref()
        .and_then(|t| s.store.lock().unwrap().check(&device_id, t).cloned());
    let (phone, new_token) = match known {
        Some(p) => (p, None),
        None => {
            // Pairing: both sides show the code; wait for the operator.
            let code = pairing_code(&s.fingerprint, &nonce);
            write_msg(reader.get_mut(), &HubMsg::Pairing { code: code.clone() })?;
            let (dtx, drx) = channel();
            s.pending.lock().unwrap().insert(device_id.clone(), dtx);
            let _ = s.events.lock().unwrap().send(LinkEvent::PairRequest {
                device_id: device_id.clone(),
                name: name.clone(),
                model: model.clone(),
                code,
            });
            let decision = loop {
                match drx.recv_timeout(Duration::from_millis(200)) {
                    Ok(d) => break d,
                    Err(std::sync::mpsc::RecvTimeoutError::Timeout) => {
                        if s.stop.load(Ordering::Relaxed) {
                            return Ok(());
                        }
                        // Keep the phone's link alive while the operator
                        // decides (it gives up after 6 s of silence), and
                        // notice the phone giving up.
                        match read_msg(&mut reader, &mut partial) {
                            Ok(Some(PhoneMsg::Ping { n })) => {
                                if write_msg(reader.get_mut(), &HubMsg::Pong { n }).is_err() {
                                    s.pending.lock().unwrap().remove(&device_id);
                                    return Ok(());
                                }
                            }
                            Ok(_) => {}
                            Err(_) => {
                                s.pending.lock().unwrap().remove(&device_id);
                                return Ok(());
                            }
                        }
                    }
                    Err(_) => return Ok(()),
                }
            };
            if let Decision::Reject = decision {
                write_msg(
                    reader.get_mut(),
                    &HubMsg::Rejected {
                        reason: "The hub operator turned down this phone.".into(),
                    },
                )?;
                return Ok(());
            }
            let token = random_hex(32);
            let mut store = s.store.lock().unwrap();
            let camera = store
                .get(&device_id)
                .map(|p| p.camera)
                .unwrap_or_else(|| store.next_camera());
            let phone = PairedPhone {
                name: name.clone(),
                model: model.clone(),
                camera,
                token_sha256: store::hash_token(&token),
                srt_passphrase: random_hex(16),
            };
            store.insert(&device_id, phone.clone());
            (phone, Some(token))
        }
    };

    let srt_port = s.srt_base_port + phone.camera as u16;
    write_msg(
        reader.get_mut(),
        &HubMsg::Welcome {
            token: new_token,
            camera: phone.camera,
            hub_name: s.hub_name.clone(),
            srt_port,
            srt_passphrase: phone.srt_passphrase.clone(),
            stream: s.stream.clone(),
            addresses: local_addresses(),
        },
    )?;
    let (otx, orx) = channel::<HubMsg>();
    s.conns
        .lock()
        .unwrap()
        .insert(device_id.clone(), Conn { out: otx });
    let send_event = |e: LinkEvent| {
        let _ = s.events.lock().unwrap().send(e);
    };
    send_event(LinkEvent::Connected {
        device_id: device_id.clone(),
        camera: phone.camera,
        name: name.clone(),
        srt_port,
        srt_passphrase: phone.srt_passphrase.clone(),
    });

    // Running: forward hub messages out, phone messages in, ping every 2 s,
    // drop the phone after 6 s of silence.
    let mut last_heard = Instant::now();
    let mut last_ping = Instant::now();
    let mut n = 0u64;
    let result = loop {
        if s.stop.load(Ordering::Relaxed) {
            break Ok(());
        }
        let mut failed = None;
        while let Ok(m) = orx.try_recv() {
            if let Err(e) = write_msg(reader.get_mut(), &m) {
                failed = Some(e);
                break;
            }
        }
        if let Some(e) = failed {
            break Err(e);
        }
        if last_ping.elapsed() > Duration::from_secs(2) {
            n += 1;
            if let Err(e) = write_msg(reader.get_mut(), &HubMsg::Ping { n }) {
                break Err(e);
            }
            last_ping = Instant::now();
        }
        match read_msg(&mut reader, &mut partial) {
            Ok(Some(m)) => {
                last_heard = Instant::now();
                match m {
                    PhoneMsg::Status(status) => send_event(LinkEvent::Status {
                        device_id: device_id.clone(),
                        status,
                    }),
                    PhoneMsg::Talk { on } => send_event(LinkEvent::Talk {
                        device_id: device_id.clone(),
                        on,
                    }),
                    PhoneMsg::Voice { pcm, .. } => {
                        if let Some(samples) = decode_voice(&pcm) {
                            send_event(LinkEvent::Voice {
                                device_id: device_id.clone(),
                                samples,
                            });
                        }
                    }
                    PhoneMsg::Ping { n } => {
                        if let Err(e) = write_msg(reader.get_mut(), &HubMsg::Pong { n }) {
                            break Err(e);
                        }
                    }
                    PhoneMsg::Pong { .. } | PhoneMsg::Hello { .. } => {}
                }
            }
            Ok(None) => {
                if last_heard.elapsed() > Duration::from_secs(6) {
                    break Err(ErrorKind::TimedOut.into());
                }
            }
            Err(e) => break Err(e),
        }
    };
    // Only remove our own entry (a reconnect may already have replaced it):
    // once our receiver is gone, sending on our entry fails.
    drop(orx);
    {
        let mut conns = s.conns.lock().unwrap();
        if conns
            .get(&device_id)
            .map(|c| c.out.send(HubMsg::Ping { n: 0 }).is_err())
            .unwrap_or(false)
        {
            conns.remove(&device_id);
        }
    }
    send_event(LinkEvent::Disconnected { device_id });
    result
}

/// This computer's IPv4 addresses that phones can reach it on.
pub fn local_addresses() -> Vec<String> {
    let mut out = Vec::new();
    let o = if cfg!(windows) {
        std::process::Command::new("ipconfig").output()
    } else {
        std::process::Command::new("hostname").arg("-I").output()
    };
    if let Ok(o) = o {
        let text = String::from_utf8_lossy(&o.stdout);
        for word in text.split_whitespace() {
            let w = word.trim_end_matches(|c: char| !c.is_ascii_digit());
            if let Ok(ip) = w.parse::<std::net::Ipv4Addr>()
                && !ip.is_loopback()
                && !ip.is_unspecified()
                && ip.octets()[3] != 255
                && ip.octets()[0] != 255
                && !out.contains(&ip.to_string())
            {
                out.push(ip.to_string());
            }
        }
    }
    out
}
