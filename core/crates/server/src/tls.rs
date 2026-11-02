use std::sync::{Arc, OnceLock};

use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use zynko_pairing::CameraIdentity;

#[derive(Debug, PartialEq, Eq)]
pub enum TlsConfigError {
    Key(String),
}

impl std::fmt::Display for TlsConfigError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Key(message) => write!(formatter, "TLS config error: {message}"),
        }
    }
}

impl std::error::Error for TlsConfigError {}

pub fn crypto_provider() -> &'static Arc<rustls::crypto::CryptoProvider> {
    static PROVIDER: OnceLock<Arc<rustls::crypto::CryptoProvider>> = OnceLock::new();
    PROVIDER.get_or_init(|| Arc::new(rustls::crypto::ring::default_provider()))
}

pub fn server_config(
    identity: &CameraIdentity,
) -> Result<Arc<rustls::ServerConfig>, TlsConfigError> {
    let cert = CertificateDer::from(identity.cert_der().to_vec());
    let key = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(identity.key_der().to_vec()));
    let config = rustls::ServerConfig::builder_with_provider(crypto_provider().clone())
        .with_protocol_versions(rustls::DEFAULT_VERSIONS)
        .map_err(|error| TlsConfigError::Key(error.to_string()))?
        .with_no_client_auth()
        .with_single_cert(vec![cert], key)
        .map_err(|error| TlsConfigError::Key(error.to_string()))?;
    Ok(Arc::new(config))
}
