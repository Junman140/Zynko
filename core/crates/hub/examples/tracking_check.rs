//! End-to-end check of auto tracking: a second hub (its own ports and NDI
//! names) takes an NDI camera, puts it on Program, turns tracking on, and
//! prints what tracking sees and the part of the picture sent to Program,
//! once a second. Feed it moving people, for example with
//! `cargo run -p zynko-ndi --example file_send -- walkers.avi "Zynko Test Walkers"`.
//!
//! cargo run --release -p zynko-hub --example tracking_check -- "Test Walkers" group|speaker|person [seconds]

use std::time::{Duration, Instant};

use zynko_hub::state::{HubCommand, InputKind};
use zynko_hub::tracking::{Follow, Shot, TrackSettings};
use zynko_hub::{Hub, HubConfig};

fn main() {
    let mut args = std::env::args().skip(1);
    let want = args.next().unwrap_or_else(|| "Test Walkers".into());
    let mode = args.next().unwrap_or_else(|| "group".into());
    let seconds: u64 = args.next().and_then(|s| s.parse().ok()).unwrap_or(30);
    let dir = std::env::temp_dir().join("zynko-tracking-check");
    let (hub, _events) = Hub::start(HubConfig {
        name: "Zynko Tracking Check".into(),
        port: 9800,
        data_dir: dir,
        test_pattern: false,
        program_name: "Zynko Track Check Program".into(),
        ..Default::default()
    })
    .expect("hub starts");

    // Wait for the camera to be offered, then add it.
    let start = Instant::now();
    let key = loop {
        let st = hub.state();
        if let Some(s) = st
            .available
            .iter()
            .find(|s| s.kind == InputKind::Ndi && s.key.contains(&want))
        {
            break s.key.clone();
        }
        if start.elapsed() > Duration::from_secs(20) {
            eprintln!("No NDI source matching {want:?}");
            std::process::exit(1);
        }
        std::thread::sleep(Duration::from_millis(300));
    };
    println!("Adding {key}");
    hub.command(HubCommand::AddSource {
        kind: InputKind::Ndi,
        key,
    });
    let input = loop {
        if let Some(i) = hub.state().inputs.iter().find(|i| i.kind == InputKind::Ndi) {
            break i.id;
        }
        std::thread::sleep(Duration::from_millis(200));
    };
    hub.command(HubCommand::Preview { input });
    hub.command(HubCommand::Cut);
    let follow = match mode.as_str() {
        "speaker" => Follow::Speaker,
        "person" => Follow::Person,
        _ => Follow::Group,
    };
    let mut settings = TrackSettings {
        follow,
        person: None,
        shot: Shot::Auto,
        movement: 0.5,
    };
    hub.command(HubCommand::Track {
        input,
        set: settings.clone(),
    });
    println!("Tracking ready: {}", hub.state().tracking_ready);
    let end = Instant::now() + Duration::from_secs(seconds);
    let mut picked = false;
    while Instant::now() < end {
        std::thread::sleep(Duration::from_secs(1));
        let st = hub.state();
        let Some(i) = st.inputs.iter().find(|i| i.id == input) else {
            continue;
        };
        let Some(t) = &i.tracking else {
            println!("{:>5.1}s  no tracking state", start.elapsed().as_secs_f32());
            continue;
        };
        // In person mode, pick the first person seen, as a click would.
        if follow == Follow::Person
            && !picked
            && let Some(p) = t.people.first()
        {
            settings.person = Some(p.id);
            hub.command(HubCommand::Track {
                input,
                set: settings.clone(),
            });
            picked = true;
            println!("Following person {}", p.id);
        }
        let [x, y, w, h] = t.frame;
        println!(
            "{:>5.1}s  in {:>4.1} fps  people {}  {:>5.1} detections/s  frame x {:.2} y {:.2} w {:.2} h {:.2}  {}  | Program live {:?} skipped {}",
            start.elapsed().as_secs_f32(),
            i.fps,
            t.people.len(),
            t.rate,
            x,
            y,
            w,
            h,
            t.status,
            st.program.live,
            st.program.skipped,
        );
    }
    for p in &st_people(&hub, input) {
        println!(
            "person {} at x {:.2} y {:.2} w {:.2} h {:.2}",
            p.0, p.1, p.2, p.3, p.4
        );
    }
}

fn st_people(hub: &Hub, input: u32) -> Vec<(u64, f32, f32, f32, f32)> {
    hub.state()
        .inputs
        .iter()
        .find(|i| i.id == input)
        .and_then(|i| i.tracking.as_ref())
        .map(|t| {
            t.people
                .iter()
                .map(|p| (p.id, p.x, p.y, p.w, p.h))
                .collect()
        })
        .unwrap_or_default()
}
