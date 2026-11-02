use zynko_discovery::{DeviceIdentity, HubAnnouncement, HubTxt};
use zynko_proto::PROTOCOL_VERSION;

/// The protocol version this hub build speaks, shown in the UI so an
/// incompatible camera can name the mismatch and required action.
#[flutter_rust_bridge::frb(sync)]
pub fn hub_protocol_version() -> u16 {
    PROTOCOL_VERSION
}

/// The device identity (id + display name) the hub advertises over mDNS.
#[derive(Debug, Clone)]
pub struct HubIdentity {
    pub id: String,
    pub name: String,
}

impl HubIdentity {
    fn announcement(&self) -> HubAnnouncement {
        HubAnnouncement {
            identity: DeviceIdentity {
                id: self.id.clone(),
                name: self.name.clone(),
            },
        }
    }
}

/// Render the hub's mDNS TXT announcement (id, name, proto) for diagnostics.
#[flutter_rust_bridge::frb(sync)]
pub fn hub_txt(id: String, name: String) -> Vec<(String, String)> {
    HubIdentity { id, name }.announcement().to_txt()
}

/// Parse a hub TXT announcement back into identity + protocol version.
#[flutter_rust_bridge::frb(sync)]
pub fn parse_hub_txt(properties: Vec<(String, String)>) -> Result<(String, String, u16), String> {
    let map: std::collections::HashMap<String, String> = properties.into_iter().collect();
    let txt = HubTxt::from_properties(&map).map_err(|error| error.to_string())?;
    Ok((txt.id, txt.name, txt.proto))
}
