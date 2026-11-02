use std::time::{Duration, Instant};

use zynko_discovery::{
    Advertiser, Browser, CameraAnnouncement, CameraTxt, DeviceIdentity, HubAnnouncement, HubTxt,
    Platform,
};

fn camera_announcement() -> CameraAnnouncement {
    CameraAnnouncement {
        identity: DeviceIdentity {
            id: "test-camera-1".to_string(),
            name: "Test camera".to_string(),
        },
        platform: Platform::Android,
        model: "Test phone".to_string(),
        caps: vec!["ndi".to_string(), "lut".to_string()],
        ndi_name: "Zynko Test".to_string(),
        paired: false,
        secure: false,
        fingerprint: None,
    }
}

fn wait_for_service(
    browser: &Browser,
    id: &str,
    budget: Duration,
) -> Option<zynko_discovery::DiscoveredService> {
    let deadline = Instant::now() + budget;
    while Instant::now() < deadline {
        let Some(service) = browser
            .recv_next(Duration::from_millis(250))
            .expect("mDNS browse channel stays open")
        else {
            continue;
        };
        if service.txt.get("id").map(String::as_str) == Some(id) {
            return Some(service);
        }
    }
    None
}

#[test]
fn a_camera_announces_itself_and_the_hub_finds_it() {
    let announcement = camera_announcement();
    let _advertiser = Advertiser::advertise_camera(&announcement, 47381).expect("advertise");
    let browser = Browser::cameras().expect("browse");

    let service = wait_for_service(&browser, &announcement.identity.id, Duration::from_secs(10))
        .expect("camera should be discoverable on the local network");

    assert_eq!(service.port, 47381);
    let txt = CameraTxt::from_properties(&service.txt).expect("camera TXT parses");
    assert_eq!(txt.id, "test-camera-1");
    assert_eq!(txt.proto, zynko_proto::PROTOCOL_VERSION);
    assert_eq!(txt.caps, vec!["ndi", "lut"]);
}

#[test]
fn a_hub_announces_itself_and_a_camera_finds_it() {
    let announcement = HubAnnouncement {
        identity: DeviceIdentity {
            id: "test-hub-1".to_string(),
            name: "Test hub".to_string(),
        },
    };
    let _advertiser = Advertiser::advertise_hub(&announcement, 47382).expect("advertise");
    let browser = Browser::hubs().expect("browse");

    let service = wait_for_service(&browser, &announcement.identity.id, Duration::from_secs(10))
        .expect("hub should be discoverable on the local network");

    assert_eq!(service.port, 47382);
    let txt = HubTxt::from_properties(&service.txt).expect("hub TXT parses");
    assert_eq!(txt.id, "test-hub-1");
    assert_eq!(txt.proto, zynko_proto::PROTOCOL_VERSION);
}
