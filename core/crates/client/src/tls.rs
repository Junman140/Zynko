use std::sync::Arc;

use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{CertificateError, DigitallySignedStruct, Error as TlsError_, SignatureScheme};
use sha2::{Digest, Sha256};
use zynko_pairing::{PinnedIdentity, fingerprint};

use crate::error::ClientError;

#[derive(Debug)]
pub struct FingerprintVerifier {
    expected_fingerprint: String,
    algorithms: rustls::crypto::CryptoProvider,
}

impl FingerprintVerifier {
    pub fn new(expected_fingerprint: impl Into<String>) -> Self {
        Self {
            expected_fingerprint: expected_fingerprint.into().to_lowercase(),
            algorithms: rustls::crypto::ring::default_provider(),
        }
    }
}

impl ServerCertVerifier for FingerprintVerifier {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp_response: &[u8],
        _now: UnixTime,
    ) -> Result<ServerCertVerified, TlsError_> {
        let actual = fingerprint(end_entity.as_ref());
        if actual == self.expected_fingerprint {
            Ok(ServerCertVerified::assertion())
        } else {
            Err(TlsError_::InvalidCertificate(CertificateError::Other(
                rustls::OtherError(Arc::new(MismatchedFingerprint)),
            )))
        }
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, TlsError_> {
        rustls::crypto::verify_tls12_signature(
            message,
            cert,
            dss,
            &self.algorithms.signature_verification_algorithms,
        )
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, TlsError_> {
        rustls::crypto::verify_tls13_signature(
            message,
            cert,
            dss,
            &self.algorithms.signature_verification_algorithms,
        )
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.algorithms
            .signature_verification_algorithms
            .supported_schemes()
    }
}

#[derive(Debug)]
struct MismatchedFingerprint;

impl std::fmt::Display for MismatchedFingerprint {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str("server certificate fingerprint does not match the pinned identity")
    }
}

impl std::error::Error for MismatchedFingerprint {}

pub fn pinned_client_config(
    pinned: &PinnedIdentity,
) -> Result<Arc<rustls::ClientConfig>, ClientError> {
    let verifier = Arc::new(FingerprintVerifier::new(pinned.fingerprint()));
    let config = rustls::ClientConfig::builder_with_provider(Arc::new(
        rustls::crypto::ring::default_provider(),
    ))
    .with_protocol_versions(rustls::DEFAULT_VERSIONS)
    .map_err(|error| ClientError::Tls(error.to_string()))?
    .dangerous()
    .with_custom_certificate_verifier(verifier)
    .with_no_client_auth();
    Ok(Arc::new(config))
}

pub fn sha256_hex(data: &[u8]) -> String {
    Sha256::digest(data)
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}
