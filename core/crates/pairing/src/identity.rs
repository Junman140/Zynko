use std::fmt;

use rcgen::{CertificateParams, KeyPair};
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;

pub struct CameraIdentity {
    cert_der: Vec<u8>,
    key_der: Vec<u8>,
    key_pem: String,
    fingerprint_sha256: String,
}

impl CameraIdentity {
    pub fn generate(common_name: &str) -> Result<Self, IdentityError> {
        let params = CertificateParams::new(vec![common_name.to_string()])
            .map_err(|error| IdentityError(error.to_string()))?;
        let key_pair = KeyPair::generate().map_err(|error| IdentityError(error.to_string()))?;
        let cert = params
            .self_signed(&key_pair)
            .map_err(|error| IdentityError(error.to_string()))?;
        let cert_der = cert.der().to_vec();
        let fingerprint_sha256 = fingerprint(&cert_der);
        Ok(Self {
            cert_der,
            key_der: key_pair.serialize_der(),
            key_pem: key_pair.serialize_pem(),
            fingerprint_sha256,
        })
    }

    pub fn from_certificate_and_key_pem(
        cert_der: Vec<u8>,
        key_pem: String,
    ) -> Result<Self, IdentityError> {
        let key_pair =
            KeyPair::from_pem(&key_pem).map_err(|error| IdentityError(error.to_string()))?;
        let fingerprint_sha256 = fingerprint(&cert_der);
        Ok(Self {
            cert_der,
            key_der: key_pair.serialize_der(),
            key_pem,
            fingerprint_sha256,
        })
    }

    pub fn cert_der(&self) -> &[u8] {
        &self.cert_der
    }

    pub fn key_der(&self) -> &[u8] {
        &self.key_der
    }

    pub fn key_pem(&self) -> &str {
        &self.key_pem
    }

    pub fn fingerprint(&self) -> &str {
        &self.fingerprint_sha256
    }

    pub fn pinned(&self) -> PinnedIdentity {
        PinnedIdentity {
            fingerprint_sha256: self.fingerprint_sha256.clone(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PinnedIdentity {
    fingerprint_sha256: String,
}

impl PinnedIdentity {
    pub fn from_fingerprint(fingerprint: impl Into<String>) -> Self {
        Self {
            fingerprint_sha256: fingerprint.into(),
        }
    }

    pub fn fingerprint(&self) -> &str {
        &self.fingerprint_sha256
    }

    pub fn matches_certificate_der(&self, cert_der: &[u8]) -> bool {
        let actual = fingerprint(cert_der);
        let expected = self.fingerprint_sha256.as_bytes();
        let actual = actual.as_bytes();
        expected.len() == actual.len() && bool::from(expected.ct_eq(actual))
    }
}

pub fn fingerprint(cert_der: &[u8]) -> String {
    let digest = Sha256::digest(cert_der);
    digest.iter().map(|byte| format!("{byte:02x}")).collect()
}

#[derive(Debug, PartialEq, Eq)]
pub struct IdentityError(pub String);

impl fmt::Display for IdentityError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "identity generation failed: {}", self.0)
    }
}

impl std::error::Error for IdentityError {}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fingerprints_pin_the_generated_certificate() {
        let identity = CameraIdentity::generate("zynko-camera").unwrap();

        assert_eq!(identity.fingerprint().len(), 64);
        assert!(
            identity
                .fingerprint()
                .bytes()
                .all(|byte| byte.is_ascii_hexdigit())
        );
        assert_eq!(identity.fingerprint(), &fingerprint(identity.cert_der()));

        let pinned = identity.pinned();
        assert!(pinned.matches_certificate_der(identity.cert_der()));

        let other = CameraIdentity::generate("zynko-other").unwrap();
        assert!(!pinned.matches_certificate_der(other.cert_der()));
        assert!(!pinned.matches_certificate_der(b"not a certificate"));
    }
}
