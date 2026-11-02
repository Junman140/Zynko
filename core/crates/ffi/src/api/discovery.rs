use std::time::Duration;

use zynko_discovery::{
    Browser, CAMERA_SERVICE, CameraTxt, DeviceEndpoint, DiscoveredService, EndpointSource,
    QrPayload,
};

/// A camera discovered over mDNS, flattened for the hub UI.
#[derive(Debug, Clone)]
pub struct DiscoveredCamera {
    pub full_name: String,
    pub host: String,
    pub port: u16,
    pub camera_id: String,
    pub name: String,
    pub platform: String,
    pub model: String,
    pub proto: u16,
    pub ndi_name: String,
    pub paired: bool,
    pub secure: bool,
    pub fingerprint: Option<String>,
}

fn service_to_camera(service: DiscoveredService) -> Result<DiscoveredCamera, String> {
    let txt = CameraTxt::from_properties(&service.txt)
        .map_err(|error| format!("bad camera TXT for {}: {error}", service.full_name))?;
    Ok(DiscoveredCamera {
        full_name: service.full_name,
        host: service.host,
        port: service.port,
        camera_id: txt.id,
        name: txt.name,
        platform: txt.platform.as_str().to_string(),
        model: txt.model,
        proto: txt.proto,
        ndi_name: txt.ndi_name,
        paired: txt.paired,
        secure: txt.secure,
        fingerprint: txt.fingerprint,
    })
}

/// Browse for cameras and wait up to `timeout_ms` for one to resolve.
///
/// Returns `None` when nothing resolved inside the window, which the hub treats
/// as "keep waiting" rather than an error. A discovery-denial or filtered-LAN
/// condition surfaces as `Err`, and the UI falls back to manual IP / QR.
#[flutter_rust_bridge::frb]
pub fn browse_next_camera(timeout_ms: u64) -> Result<Option<DiscoveredCamera>, String> {
    let browser = Browser::new(CAMERA_SERVICE).map_err(|error| error.to_string())?;
    match browser
        .recv_next(Duration::from_millis(timeout_ms))
        .map_err(|error| error.to_string())?
    {
        Some(service) => Ok(Some(service_to_camera(service)?)),
        None => Ok(None),
    }
}

/// Build a manual endpoint from a host string and port (the manual-IP fallback).
#[flutter_rust_bridge::frb(sync)]
pub fn manual_endpoint(host: String, port: u16) -> Result<DeviceEndpointFfi, String> {
    let endpoint = DeviceEndpoint::manual(host, port);
    Ok(DeviceEndpointFfi::from(endpoint))
}

/// Parse a `zynko:cam?h=...&p=...` QR payload into an endpoint (the QR fallback).
#[flutter_rust_bridge::frb(sync)]
pub fn parse_qr_endpoint(uri: String) -> Result<DeviceEndpointFfi, String> {
    let payload = QrPayload::parse(&uri).map_err(|error| error.to_string())?;
    Ok(DeviceEndpointFfi::from(payload.to_endpoint()))
}

/// Render an endpoint as the `zynko:cam?...` URI a camera shows for pairing.
#[flutter_rust_bridge::frb(sync)]
pub fn endpoint_qr_uri(host: String, port: u16) -> String {
    QrPayload::new(host, port).to_uri()
}

/// Render a QR address carrying the camera TLS identity but not the pairing PIN.
#[flutter_rust_bridge::frb(sync)]
pub fn secure_endpoint_qr_uri(host: String, port: u16, fingerprint: String) -> String {
    QrPayload::new(host, port)
        .with_fingerprint(fingerprint)
        .to_uri()
}

/// Flattened endpoint crossing the FFI boundary.
#[derive(Debug, Clone, PartialEq)]
pub struct DeviceEndpointFfi {
    pub host: String,
    pub port: u16,
    pub source: String,
    pub secure: bool,
    pub fingerprint: Option<String>,
}

impl From<DeviceEndpoint> for DeviceEndpointFfi {
    fn from(endpoint: DeviceEndpoint) -> Self {
        Self {
            host: endpoint.host,
            port: endpoint.port,
            source: match endpoint.source {
                EndpointSource::Mdns => "mdns",
                EndpointSource::Manual => "manual",
                EndpointSource::Qr => "qr",
            }
            .to_string(),
            secure: endpoint.secure,
            fingerprint: endpoint.fingerprint,
        }
    }
}
