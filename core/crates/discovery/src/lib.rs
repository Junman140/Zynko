pub mod endpoint;
pub mod mdns;
pub mod txt;

pub use endpoint::{DeviceEndpoint, EndpointSource, QrPayload};
pub use mdns::{
    Advertiser, Browser, CAMERA_SERVICE, DiscoveredService, HUB_SERVICE, ZYNKO_HUB_SERVICE,
};
pub use txt::{
    CameraAnnouncement, CameraTxt, DeviceIdentity, HubAnnouncement, HubTxt, Platform, TEXT_CAPS,
    TEXT_ID, TEXT_MODEL, TEXT_NAME, TEXT_NDI, TEXT_PAIRED, TEXT_PLATFORM, TEXT_PROTO,
};
