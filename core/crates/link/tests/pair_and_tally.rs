//! A phone pairs by matching codes, gets its stream settings, receives
//! tally and zoom, and later reconnects with its token without pairing.

use std::io::{BufRead, BufReader, Write};
use std::net::TcpStream;
use std::sync::Arc;
use std::time::Duration;

use rustls::pki_types::ServerName;
use zynko_link::{
    HubLink, HubMsg, LINK_VERSION, LinkConfig, LinkEvent, PhoneMsg, StreamSettings, pairing_code,
};
use zynko_pairing::{CameraIdentity, PinnedIdentity};

type Tls = rustls::StreamOwned<rustls::ClientConnection, TcpStream>;

fn connect(port: u16, fingerprint: &str) -> BufReader<Tls> {
    let config =
        zynko_client::pinned_client_config(&PinnedIdentity::from_fingerprint(fingerprint)).unwrap();
    let conn =
        rustls::ClientConnection::new(config, ServerName::try_from("zynko-hub").unwrap()).unwrap();
    let sock = TcpStream::connect(("127.0.0.1", port)).unwrap();
    sock.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
    BufReader::new(rustls::StreamOwned::new(conn, sock))
}

fn send(r: &mut BufReader<Tls>, m: &PhoneMsg) {
    let mut line = serde_json::to_vec(m).unwrap();
    line.push(b'\n');
    r.get_mut().write_all(&line).unwrap();
    r.get_mut().flush().unwrap();
}

/// Next message that is not a ping.
fn recv(r: &mut BufReader<Tls>) -> HubMsg {
    loop {
        let mut line = String::new();
        r.read_line(&mut line).unwrap();
        let m: HubMsg = serde_json::from_str(line.trim()).unwrap();
        if !matches!(m, HubMsg::Ping { .. }) {
            return m;
        }
    }
}

fn hello(token: Option<String>, nonce: &str) -> PhoneMsg {
    PhoneMsg::Hello {
        version: LINK_VERSION,
        device_id: "phone-abc".into(),
        name: "Pulpit".into(),
        model: "vivo V2419".into(),
        token,
        nonce: nonce.into(),
    }
}

#[test]
fn pair_then_tally_then_reconnect() {
    let identity = CameraIdentity::generate("zynko-hub").unwrap();
    let fingerprint = identity.fingerprint().to_string();
    let (link, events) = HubLink::start(LinkConfig {
        port: 0,
        hub_name: "Zynko Hub".into(),
        identity,
        store: None,
        srt_base_port: 9700,
        stream: StreamSettings::default(),
    })
    .unwrap();
    let link = Arc::new(link);

    // First time: pairing.
    let mut phone = connect(link.port(), &fingerprint);
    send(&mut phone, &hello(None, "nonce-1"));
    let HubMsg::Pairing { code } = recv(&mut phone) else {
        panic!("expected pairing")
    };
    assert_eq!(
        code,
        pairing_code(&fingerprint, "nonce-1"),
        "phone can compute the same code"
    );
    let ev = events.recv_timeout(Duration::from_secs(2)).unwrap();
    let LinkEvent::PairRequest {
        device_id,
        code: hub_code,
        ..
    } = ev
    else {
        panic!("{ev:?}")
    };
    assert_eq!(hub_code, code);
    // The phone's link stays alive while the operator compares codes.
    for n in 1..=3 {
        std::thread::sleep(Duration::from_millis(300));
        send(&mut phone, &PhoneMsg::Ping { n });
        assert_eq!(recv(&mut phone), HubMsg::Pong { n }, "pong while pairing");
    }
    link.accept(&device_id);
    let HubMsg::Welcome {
        token,
        camera,
        srt_port,
        srt_passphrase,
        ..
    } = recv(&mut phone)
    else {
        panic!("expected welcome")
    };
    let token = token.expect("a new token");
    assert_eq!((camera, srt_port), (1, 9701));
    assert_eq!(srt_passphrase.len(), 32);
    assert!(matches!(
        events.recv_timeout(Duration::from_secs(2)).unwrap(),
        LinkEvent::Connected { camera: 1, .. }
    ));

    // Tally, zoom and talk from the hub; talk-back from the phone.
    assert!(link.set_tally("phone-abc", true, false));
    assert_eq!(
        recv(&mut phone),
        HubMsg::Tally {
            live: true,
            next: false
        }
    );
    link.set_zoom("phone-abc", 2.5);
    assert_eq!(recv(&mut phone), HubMsg::Zoom { ratio: 2.5 });
    link.set_talk_all(true);
    assert_eq!(recv(&mut phone), HubMsg::Talk { on: true });
    send(&mut phone, &PhoneMsg::Talk { on: true });
    let ev = events.recv_timeout(Duration::from_secs(2)).unwrap();
    assert_eq!(
        ev,
        LinkEvent::Talk {
            device_id: "phone-abc".into(),
            on: true
        }
    );
    // Voice both ways: 20 ms frames of 16 kHz mono.
    let frame: Vec<i16> = (0..320)
        .map(|i| ((i as f32 * 0.17).sin() * 8000.0) as i16)
        .collect();
    for seq in 0..5 {
        send(
            &mut phone,
            &PhoneMsg::Voice {
                seq,
                pcm: zynko_link::encode_voice(&frame),
            },
        );
    }
    for _ in 0..5 {
        let ev = events.recv_timeout(Duration::from_secs(2)).unwrap();
        assert_eq!(
            ev,
            LinkEvent::Voice {
                device_id: "phone-abc".into(),
                samples: frame.clone()
            }
        );
    }
    assert!(link.send_voice("phone-abc", 9, &frame));
    let HubMsg::Voice { seq, pcm } = recv(&mut phone) else {
        panic!("expected voice")
    };
    assert_eq!(seq, 9);
    assert_eq!(zynko_link::decode_voice(&pcm), Some(frame.clone()));
    drop(phone);
    assert!(matches!(
        events.recv_timeout(Duration::from_secs(3)).unwrap(),
        LinkEvent::Disconnected { .. }
    ));

    // Later: the token reconnects with no pairing and the same camera.
    let mut phone = connect(link.port(), &fingerprint);
    send(&mut phone, &hello(Some(token), "nonce-2"));
    let HubMsg::Welcome { token, camera, .. } = recv(&mut phone) else {
        panic!("expected welcome")
    };
    assert_eq!((token, camera), (None, 1));

    // A wrong token has to pair again.
    let mut other = connect(link.port(), &fingerprint);
    send(&mut other, &hello(Some("wrong".into()), "nonce-3"));
    assert!(matches!(recv(&mut other), HubMsg::Pairing { .. }));
}
