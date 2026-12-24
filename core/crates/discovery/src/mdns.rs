use std::collections::HashMap;
use std::fmt;
use std::net::{IpAddr, Ipv4Addr, UdpSocket};
use std::time::{Duration, Instant};

use flume::RecvTimeoutError;
use mdns_sd::{Receiver, ServiceDaemon, ServiceEvent, ServiceInfo};

use crate::txt::{CameraAnnouncement, HubAnnouncement};

pub const CAMERA_SERVICE: &str = "_bcam._tcp.local.";
pub const HUB_SERVICE: &str = "_bhub._tcp.local.";
/// The rebuilt hub's control link (zynko-link), which the new phone app looks for.
pub const ZYNKO_HUB_SERVICE: &str = "_zynko._tcp.local.";

#[derive(Debug)]
pub enum DiscoveryError {
    Daemon(String),
    Service(String),
    NoNetworkInterface,
    Io(std::io::Error),
}

impl fmt::Display for DiscoveryError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Daemon(message) => write!(formatter, "mDNS daemon error: {message}"),
            Self::Service(message) => write!(formatter, "mDNS service error: {message}"),
            Self::NoNetworkInterface => {
                write!(formatter, "no non-loopback network interface for mDNS")
            }
            Self::Io(error) => write!(formatter, "network interface error: {error}"),
        }
    }
}

impl std::error::Error for DiscoveryError {}

pub struct DiscoveredService {
    pub full_name: String,
    pub host: String,
    pub port: u16,
    pub txt: HashMap<String, String>,
}

pub struct Advertiser {
    daemon: ServiceDaemon,
    fullname: String,
}

impl Advertiser {
    pub fn advertise_camera(
        announcement: &CameraAnnouncement,
        port: u16,
    ) -> Result<Self, DiscoveryError> {
        Self::register(
            CAMERA_SERVICE,
            &announcement.identity.id,
            port,
            announcement.to_txt(),
        )
    }

    pub fn advertise_hub(
        announcement: &HubAnnouncement,
        port: u16,
    ) -> Result<Self, DiscoveryError> {
        Self::register(
            HUB_SERVICE,
            &announcement.identity.id,
            port,
            announcement.to_txt(),
        )
    }

    /// Announces the rebuilt hub's control link so new phones find it.
    pub fn advertise_zynko_hub(
        announcement: &HubAnnouncement,
        port: u16,
    ) -> Result<Self, DiscoveryError> {
        // Announce on every network the hub is on (Wi-Fi, Ethernet and a
        // phone's USB cable), not just the one with internet.
        let instance = announcement.identity.id.as_str();
        let daemon =
            ServiceDaemon::new().map_err(|error| DiscoveryError::Daemon(error.to_string()))?;
        let service = ServiceInfo::new(
            ZYNKO_HUB_SERVICE,
            instance,
            format!("{instance}.local.").as_str(),
            "",
            port,
            announcement
                .to_txt()
                .into_iter()
                .collect::<HashMap<String, String>>(),
        )
        .map_err(|error| DiscoveryError::Service(error.to_string()))?
        .enable_addr_auto();
        let fullname = service.get_fullname().to_string();
        daemon
            .register(service)
            .map_err(|error| DiscoveryError::Service(error.to_string()))?;
        Ok(Self { daemon, fullname })
    }

    fn register(
        service_type: &str,
        instance: &str,
        port: u16,
        properties: Vec<(String, String)>,
    ) -> Result<Self, DiscoveryError> {
        let daemon =
            ServiceDaemon::new().map_err(|error| DiscoveryError::Daemon(error.to_string()))?;
        let host_ip = local_ipv4()?;
        let service = ServiceInfo::new(
            service_type,
            instance,
            format!("{instance}.local.").as_str(),
            IpAddr::V4(host_ip),
            port,
            properties.into_iter().collect::<HashMap<String, String>>(),
        )
        .map_err(|error| DiscoveryError::Service(error.to_string()))?;
        let fullname = service.get_fullname().to_string();
        daemon
            .register(service)
            .map_err(|error| DiscoveryError::Service(error.to_string()))?;
        Ok(Self { daemon, fullname })
    }

    pub fn fullname(&self) -> &str {
        &self.fullname
    }
}

impl Drop for Advertiser {
    fn drop(&mut self) {
        let _ = self.daemon.unregister(&self.fullname);
        let _ = self.daemon.shutdown();
    }
}

pub struct Browser {
    daemon: ServiceDaemon,
    receiver: Receiver<ServiceEvent>,
}

impl Browser {
    pub fn new(service_type: &str) -> Result<Self, DiscoveryError> {
        let daemon =
            ServiceDaemon::new().map_err(|error| DiscoveryError::Daemon(error.to_string()))?;
        let receiver = daemon
            .browse(service_type)
            .map_err(|error| DiscoveryError::Service(error.to_string()))?;
        Ok(Self { daemon, receiver })
    }

    pub fn cameras() -> Result<Self, DiscoveryError> {
        Self::new(CAMERA_SERVICE)
    }

    pub fn hubs() -> Result<Self, DiscoveryError> {
        Self::new(HUB_SERVICE)
    }

    pub fn recv_next(
        &self,
        timeout: Duration,
    ) -> Result<Option<DiscoveredService>, DiscoveryError> {
        let deadline = Instant::now() + timeout;
        loop {
            let remaining = deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                return Ok(None);
            }
            match self.receiver.recv_timeout(remaining) {
                Ok(ServiceEvent::ServiceResolved(info)) => {
                    return Ok(Some(DiscoveredService {
                        full_name: info.get_fullname().to_string(),
                        host: resolved_host(&info),
                        port: info.get_port(),
                        txt: properties_to_map(&info),
                    }));
                }
                Ok(_) => continue,
                Err(RecvTimeoutError::Timeout) => return Ok(None),
                Err(RecvTimeoutError::Disconnected) => {
                    return Err(DiscoveryError::Daemon("browse channel closed".to_string()));
                }
            }
        }
    }
}

impl Drop for Browser {
    fn drop(&mut self) {
        let _ = self.daemon.shutdown();
    }
}

fn resolved_host(info: &ServiceInfo) -> String {
    info.get_addresses()
        .iter()
        .find(|address| !address.is_loopback())
        .or_else(|| info.get_addresses().iter().next())
        .map(ToString::to_string)
        .unwrap_or_else(|| info.get_hostname().to_string())
}

fn properties_to_map(info: &ServiceInfo) -> HashMap<String, String> {
    info.get_properties()
        .iter()
        .map(|property| {
            (
                property.key().to_string(),
                property
                    .val()
                    .map(|value| String::from_utf8_lossy(value).into_owned())
                    .unwrap_or_default(),
            )
        })
        .collect()
}

fn local_ipv4() -> Result<Ipv4Addr, DiscoveryError> {
    let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).map_err(DiscoveryError::Io)?;
    socket
        .connect((IpAddr::V4(Ipv4Addr::new(8, 8, 8, 8)), 80))
        .map_err(DiscoveryError::Io)?;
    match socket.local_addr().map_err(DiscoveryError::Io)?.ip() {
        IpAddr::V4(ip) if !ip.is_unspecified() && !ip.is_loopback() => Ok(ip),
        _ => Err(DiscoveryError::NoNetworkInterface),
    }
}
