use std::fmt;

use crate::mdns::DiscoveredService;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EndpointSource {
    Mdns,
    Manual,
    Qr,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeviceEndpoint {
    pub host: String,
    pub port: u16,
    pub source: EndpointSource,
    pub secure: bool,
    pub fingerprint: Option<String>,
}

impl DeviceEndpoint {
    pub fn from_mdns(service: &DiscoveredService) -> Self {
        Self {
            host: service.host.clone(),
            port: service.port,
            source: EndpointSource::Mdns,
            secure: service.txt.get("secure").is_some_and(|value| value == "1"),
            fingerprint: service
                .txt
                .get("fp")
                .filter(|value| !value.is_empty())
                .cloned(),
        }
    }

    pub fn manual(host: impl Into<String>, port: u16) -> Self {
        Self {
            host: host.into(),
            port,
            source: EndpointSource::Manual,
            secure: false,
            fingerprint: None,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct QrPayload {
    pub host: String,
    pub port: u16,
    pub fingerprint: Option<String>,
}

impl QrPayload {
    pub fn new(host: impl Into<String>, port: u16) -> Self {
        Self {
            host: host.into(),
            port,
            fingerprint: None,
        }
    }

    pub fn with_fingerprint(mut self, fingerprint: impl Into<String>) -> Self {
        self.fingerprint = Some(fingerprint.into());
        self
    }

    pub fn to_uri(&self) -> String {
        match &self.fingerprint {
            Some(fingerprint) => {
                format!("zynko:cam?h={}&p={}&fp={fingerprint}", self.host, self.port)
            }
            None => format!("zynko:cam?h={}&p={}", self.host, self.port),
        }
    }

    pub fn parse(uri: &str) -> Result<Self, QrError> {
        let (scheme_and_path, query) = uri.split_once('?').ok_or(QrError::MissingQuery)?;
        if scheme_and_path != "zynko:cam" {
            return Err(QrError::WrongScheme);
        }
        let mut host = None;
        let mut port = None;
        let mut fingerprint = None;
        for pair in query.split('&') {
            match pair.split_once('=') {
                Some(("h", value)) => {
                    if !value.is_empty() {
                        host = Some(value.to_string());
                    }
                }
                Some(("p", value)) => {
                    port = Some(
                        value
                            .parse::<u16>()
                            .map_err(|_| QrError::BadPort(value.to_string()))?,
                    );
                }
                Some(("fp", value)) => {
                    if !value.is_empty() {
                        fingerprint = Some(value.to_string());
                    }
                }
                Some((key, _)) if key != "h" && key != "p" && key != "fp" => {}
                _ => return Err(QrError::MalformedPair(pair.to_string())),
            }
        }
        Ok(Self {
            host: host.ok_or(QrError::MissingParam("h"))?,
            port: port.ok_or(QrError::MissingParam("p"))?,
            fingerprint,
        })
    }

    pub fn to_endpoint(&self) -> DeviceEndpoint {
        DeviceEndpoint {
            host: self.host.clone(),
            port: self.port,
            source: EndpointSource::Qr,
            secure: self.fingerprint.is_some(),
            fingerprint: self.fingerprint.clone(),
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum QrError {
    MissingQuery,
    WrongScheme,
    MissingParam(&'static str),
    BadPort(String),
    MalformedPair(String),
}

impl fmt::Display for QrError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::MissingQuery => write!(formatter, "QR payload has no parameters"),
            Self::WrongScheme => write!(formatter, "QR payload is not a Zynko camera address"),
            Self::MissingParam(param) => write!(formatter, "QR payload is missing {param}"),
            Self::BadPort(value) => write!(formatter, "QR payload port is not a number: {value}"),
            Self::MalformedPair(pair) => write!(formatter, "QR payload is malformed: {pair}"),
        }
    }
}

impl std::error::Error for QrError {}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn qr_payload_round_trips() {
        let payload = QrPayload::new("192.168.1.24", 47382);
        let uri = payload.to_uri();
        assert_eq!(uri, "zynko:cam?h=192.168.1.24&p=47382");

        let parsed = QrPayload::parse(&uri).unwrap();
        assert_eq!(parsed, payload);
        assert_eq!(
            parsed.to_endpoint(),
            DeviceEndpoint {
                host: "192.168.1.24".to_string(),
                port: 47382,
                source: EndpointSource::Qr,
                secure: false,
                fingerprint: None,
            }
        );
    }

    #[test]
    fn secure_qr_includes_certificate_fingerprint_but_never_a_pairing_pin() {
        let fingerprint = "ab".repeat(32);
        let payload = QrPayload::new("192.168.1.24", 9471).with_fingerprint(fingerprint.clone());
        let uri = payload.to_uri();
        assert!(uri.contains(&fingerprint));
        assert!(!uri.contains("123456"));

        let parsed = QrPayload::parse(&uri).unwrap();
        assert_eq!(parsed, payload);
        let endpoint = parsed.to_endpoint();
        assert!(endpoint.secure);
        assert_eq!(endpoint.fingerprint.as_deref(), Some(fingerprint.as_str()));
    }

    #[test]
    fn invalid_qr_payloads_are_rejected() {
        assert_eq!(
            QrPayload::parse("192.168.1.24:47382"),
            Err(QrError::MissingQuery)
        );
        assert_eq!(
            QrPayload::parse("other:cam?h=a&p=1"),
            Err(QrError::WrongScheme)
        );
        assert_eq!(
            QrPayload::parse("zynko:cam?p=1"),
            Err(QrError::MissingParam("h"))
        );
        assert_eq!(
            QrPayload::parse("zynko:cam?h=a"),
            Err(QrError::MissingParam("p"))
        );
        assert_eq!(
            QrPayload::parse("zynko:cam?h=a&p=notaport"),
            Err(QrError::BadPort("notaport".to_string()))
        );
        assert_eq!(
            QrPayload::parse("zynko:cam?h=&p=1"),
            Err(QrError::MissingParam("h"))
        );
    }

    #[test]
    fn manual_endpoints_record_their_source() {
        let endpoint = DeviceEndpoint::manual("10.0.0.5", 8080);
        assert_eq!(endpoint.source, EndpointSource::Manual);
        assert_eq!(endpoint.host, "10.0.0.5");
        assert_eq!(endpoint.port, 8080);
    }
}
