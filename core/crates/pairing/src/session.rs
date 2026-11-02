use std::time::{Duration, Instant};

use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{ChaCha20Poly1305, Key, Nonce};
use hkdf::Hkdf;
use hmac::{Hmac, Mac};
use rand::RngCore;
use sha2::{Digest, Sha256};
use spake2::{Ed25519Group, Identity, Password, Spake2};
use zeroize::Zeroizing;

use crate::lock::PairingLock;
use crate::messages::{
    PairingConfirm, PairingFinish, PairingHello, PairingSecrets, PairingShare, PairingWelcome,
};
use crate::pin::Pin;

const KDF_INFO: &[u8] = b"zynko-pairing-v1";
const CONFIRM_HUB: &[u8] = b"zynko-pairing-confirm-hub";
const CONFIRM_CAMERA: &[u8] = b"zynko-pairing-confirm-camera";

#[derive(Debug, PartialEq, Eq)]
pub enum PairingError {
    Locked { retry_after: Duration },
    Protocol(&'static str),
    WrongConfirm,
    Crypto(String),
}

impl std::fmt::Display for PairingError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Locked { retry_after } => {
                write!(formatter, "pairing locked, retry in {retry_after:?}")
            }
            Self::Protocol(message) => write!(formatter, "pairing protocol error: {message}"),
            Self::WrongConfirm => write!(formatter, "confirmation mismatch (wrong PIN)"),
            Self::Crypto(message) => write!(formatter, "pairing crypto error: {message}"),
        }
    }
}

impl std::error::Error for PairingError {}

struct DerivedKeys {
    confirm: Zeroizing<[u8; 32]>,
    encrypt: Zeroizing<[u8; 32]>,
}

fn derive_keys(spake_secret: &[u8], transcript: &[u8]) -> Result<DerivedKeys, PairingError> {
    let hkdf = Hkdf::<Sha256>::new(Some(transcript), spake_secret);
    let mut okm = Zeroizing::new([0u8; 64]);
    hkdf.expand(KDF_INFO, okm.as_mut())
        .map_err(|error| PairingError::Crypto(error.to_string()))?;
    let mut confirm = Zeroizing::new([0u8; 32]);
    let mut encrypt = Zeroizing::new([0u8; 32]);
    confirm.copy_from_slice(&okm[..32]);
    encrypt.copy_from_slice(&okm[32..]);
    Ok(DerivedKeys { confirm, encrypt })
}

fn transcript_hash(
    hub_id: &str,
    camera_id: &str,
    camera_share: &[u8],
    hub_share: &[u8],
) -> Vec<u8> {
    let mut hasher = Sha256::new();
    for part in [
        hub_id.as_bytes(),
        camera_id.as_bytes(),
        camera_share,
        hub_share,
    ] {
        hasher.update((part.len() as u64).to_le_bytes());
        hasher.update(part);
    }
    hasher.finalize().to_vec()
}

fn confirm_mac(key: &[u8], label: &[u8], transcript: &[u8]) -> Vec<u8> {
    let mut mac = <Hmac<Sha256> as Mac>::new_from_slice(key).expect("HMAC accepts any key length");
    mac.update(label);
    mac.update(transcript);
    mac.finalize().into_bytes().to_vec()
}

fn confirm_mac_verify(key: &[u8], label: &[u8], transcript: &[u8], mac_bytes: &[u8]) -> bool {
    let mut mac = <Hmac<Sha256> as Mac>::new_from_slice(key).expect("HMAC accepts any key length");
    mac.update(label);
    mac.update(transcript);
    mac.verify_slice(mac_bytes).is_ok()
}

fn encrypt(
    encrypt_key: &[u8],
    plaintext: &[u8],
    aad: &[u8],
) -> Result<PairingFinish, PairingError> {
    let cipher = ChaCha20Poly1305::new(Key::from_slice(encrypt_key));
    let mut nonce_bytes = [0u8; 12];
    rand::rngs::OsRng.fill_bytes(&mut nonce_bytes);
    let ciphertext = cipher
        .encrypt(
            Nonce::from_slice(&nonce_bytes),
            Payload {
                msg: plaintext,
                aad,
            },
        )
        .map_err(|_| PairingError::Crypto("encryption failed".to_string()))?;
    Ok(PairingFinish {
        nonce: nonce_bytes.to_vec(),
        ciphertext,
    })
}

fn decrypt(
    encrypt_key: &[u8],
    finish: &PairingFinish,
    aad: &[u8],
) -> Result<Zeroizing<Vec<u8>>, PairingError> {
    if finish.nonce.len() != 12 {
        return Err(PairingError::Crypto("invalid nonce length".to_string()));
    }
    let cipher = ChaCha20Poly1305::new(Key::from_slice(encrypt_key));
    let plaintext = cipher
        .decrypt(
            Nonce::from_slice(&finish.nonce),
            Payload {
                msg: &finish.ciphertext,
                aad,
            },
        )
        .map_err(|_| PairingError::Crypto("decryption failed".to_string()))?;
    Ok(Zeroizing::new(plaintext))
}

pub struct CameraPairing {
    pin: Pin,
    camera_id: String,
    lock: PairingLock,
    stage: CameraStage,
}

enum CameraStage {
    Idle,
    AwaitingShare {
        spake: Spake2<Ed25519Group>,
        hub_id: String,
        camera_share: Vec<u8>,
    },
    AwaitingConfirm {
        keys: DerivedKeys,
        transcript: Vec<u8>,
    },
    Done,
}

impl CameraPairing {
    pub fn new(pin: Pin, camera_id: impl Into<String>) -> Self {
        Self::with_lock(pin, camera_id, PairingLock::default())
    }

    /// Create a session sharing the camera's persistent failed-attempt lock.
    pub fn with_lock(pin: Pin, camera_id: impl Into<String>, lock: PairingLock) -> Self {
        Self {
            pin,
            camera_id: camera_id.into(),
            lock,
            stage: CameraStage::Idle,
        }
    }

    pub fn lock(&self) -> &PairingLock {
        &self.lock
    }

    pub fn on_hello(
        &mut self,
        hello: PairingHello,
        now: Instant,
    ) -> Result<PairingWelcome, PairingError> {
        if !matches!(self.stage, CameraStage::Idle) {
            return Err(PairingError::Protocol("pairing session already started"));
        }
        self.lock
            .check(now)
            .map_err(|retry_after| PairingError::Locked { retry_after })?;
        let (spake, camera_share) = Spake2::<Ed25519Group>::start_b(
            &Password::new(self.pin.as_str()),
            &Identity::new(hello.hub_id.as_bytes()),
            &Identity::new(self.camera_id.as_bytes()),
        );
        let welcome = PairingWelcome {
            camera_id: self.camera_id.clone(),
            share: camera_share.clone(),
        };
        self.stage = CameraStage::AwaitingShare {
            spake,
            hub_id: hello.hub_id,
            camera_share,
        };
        Ok(welcome)
    }

    pub fn on_share(&mut self, share: PairingShare) -> Result<(), PairingError> {
        let CameraStage::AwaitingShare {
            spake,
            hub_id,
            camera_share,
        } = std::mem::replace(&mut self.stage, CameraStage::Idle)
        else {
            return Err(PairingError::Protocol("share before hello"));
        };
        let secret = spake
            .finish(&share.share)
            .map_err(|error| PairingError::Crypto(error.to_string()))?;
        let secret = Zeroizing::new(secret);
        let transcript = transcript_hash(&hub_id, &self.camera_id, &camera_share, &share.share);
        let keys = derive_keys(&secret, &transcript)?;
        self.stage = CameraStage::AwaitingConfirm { keys, transcript };
        Ok(())
    }

    pub fn on_confirm(
        &mut self,
        hub_confirm: &PairingConfirm,
        secrets: &PairingSecrets,
        now: Instant,
    ) -> Result<(PairingConfirm, PairingFinish), PairingError> {
        let CameraStage::AwaitingConfirm { keys, transcript } =
            std::mem::replace(&mut self.stage, CameraStage::Idle)
        else {
            return Err(PairingError::Protocol("confirm before share"));
        };
        if !confirm_mac_verify(
            &keys.confirm[..],
            CONFIRM_HUB,
            &transcript,
            &hub_confirm.confirm,
        ) {
            self.lock.record_failure(now);
            return Err(PairingError::WrongConfirm);
        }
        self.lock.record_success();
        let camera_confirm = confirm_mac(&keys.confirm[..], CONFIRM_CAMERA, &transcript);
        let plaintext =
            serde_json::to_vec(secrets).map_err(|error| PairingError::Crypto(error.to_string()))?;
        let finish = encrypt(&keys.encrypt[..], &plaintext, &transcript)?;
        self.stage = CameraStage::Done;
        Ok((
            PairingConfirm {
                confirm: camera_confirm,
            },
            finish,
        ))
    }
}

pub struct HubPairing {
    hub_id: String,
    stage: HubStage,
}

enum HubStage {
    AwaitingWelcome,
    AwaitingConfirm {
        keys: DerivedKeys,
        transcript: Vec<u8>,
        camera_id: String,
    },
    Done,
}

impl HubPairing {
    pub fn new(hub_id: impl Into<String>) -> (Self, PairingHello) {
        let hub_id = hub_id.into();
        let hello = PairingHello {
            hub_id: hub_id.clone(),
        };
        (
            Self {
                hub_id,
                stage: HubStage::AwaitingWelcome,
            },
            hello,
        )
    }

    pub fn paired_camera_id(&self) -> Option<&str> {
        match &self.stage {
            HubStage::AwaitingConfirm { camera_id, .. } => Some(camera_id),
            HubStage::AwaitingWelcome | HubStage::Done => None,
        }
    }

    pub fn on_welcome(
        &mut self,
        welcome: PairingWelcome,
        pin: &Pin,
    ) -> Result<(PairingShare, PairingConfirm), PairingError> {
        let HubStage::AwaitingWelcome = self.stage else {
            return Err(PairingError::Protocol("welcome already received"));
        };
        let (spake, hub_share) = Spake2::<Ed25519Group>::start_a(
            &Password::new(pin.as_str()),
            &Identity::new(self.hub_id.as_bytes()),
            &Identity::new(welcome.camera_id.as_bytes()),
        );
        let secret = spake
            .finish(&welcome.share)
            .map_err(|error| PairingError::Crypto(error.to_string()))?;
        let secret = Zeroizing::new(secret);
        let transcript =
            transcript_hash(&self.hub_id, &welcome.camera_id, &welcome.share, &hub_share);
        let keys = derive_keys(&secret, &transcript)?;
        let hub_confirm = PairingConfirm {
            confirm: confirm_mac(&keys.confirm[..], CONFIRM_HUB, &transcript),
        };
        self.stage = HubStage::AwaitingConfirm {
            keys,
            transcript,
            camera_id: welcome.camera_id,
        };
        Ok((PairingShare { share: hub_share }, hub_confirm))
    }

    pub fn on_confirm_and_finish(
        &mut self,
        camera_confirm: &PairingConfirm,
        finish: &PairingFinish,
    ) -> Result<PairingSecrets, PairingError> {
        let HubStage::AwaitingConfirm {
            keys,
            transcript,
            camera_id: _,
        } = std::mem::replace(&mut self.stage, HubStage::Done)
        else {
            return Err(PairingError::Protocol("confirm before welcome"));
        };
        if !confirm_mac_verify(
            &keys.confirm[..],
            CONFIRM_CAMERA,
            &transcript,
            &camera_confirm.confirm,
        ) {
            return Err(PairingError::WrongConfirm);
        }
        let plaintext = decrypt(&keys.encrypt[..], finish, &transcript)?;
        let secrets: PairingSecrets = serde_json::from_slice(&plaintext)
            .map_err(|error| PairingError::Crypto(error.to_string()))?;
        Ok(secrets)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_pin() -> Pin {
        Pin::parse("004213").unwrap()
    }

    fn sample_secrets() -> PairingSecrets {
        PairingSecrets {
            token: "token-abc".to_string(),
            fingerprint: "f".repeat(64),
        }
    }

    #[test]
    fn correct_pin_pairing_delivers_token_and_fingerprint() {
        let pin = test_pin();
        let mut camera = CameraPairing::new(pin.clone(), "camera-1");
        let (mut hub, hello) = HubPairing::new("hub-1");
        let now = Instant::now();

        let welcome = camera.on_hello(hello, now).unwrap();
        assert_eq!(welcome.camera_id, "camera-1");

        let (share, hub_confirm) = hub.on_welcome(welcome, &pin).unwrap();
        assert_eq!(hub.paired_camera_id(), Some("camera-1"));
        camera.on_share(share).unwrap();

        let secrets = sample_secrets();
        let (camera_confirm, finish) = camera.on_confirm(&hub_confirm, &secrets, now).unwrap();
        assert_eq!(camera_confirm.confirm.len(), 32);
        assert!(hub.paired_camera_id().is_some());

        let received = hub.on_confirm_and_finish(&camera_confirm, &finish).unwrap();
        assert_eq!(received, secrets);
        assert_eq!(camera.lock().remaining_failures(), 5);
    }

    #[test]
    fn wrong_pin_fails_confirmation_without_leaking_pin() {
        let camera_pin = test_pin();
        let hub_pin = Pin::parse("999999").unwrap();
        let mut camera = CameraPairing::new(camera_pin.clone(), "camera-1");
        let (mut hub, hello) = HubPairing::new("hub-1");
        let now = Instant::now();

        let welcome = camera.on_hello(hello, now).unwrap();
        let (share, hub_confirm) = hub.on_welcome(welcome, &hub_pin).unwrap();
        camera.on_share(share).unwrap();

        let secrets = sample_secrets();
        let error = camera.on_confirm(&hub_confirm, &secrets, now).unwrap_err();
        assert_eq!(error, PairingError::WrongConfirm);
        assert_eq!(camera.lock().remaining_failures(), 4);

        let serialized = serde_json::to_string(&hub_confirm).unwrap();
        assert!(!serialized.contains(camera_pin.as_str()));
        assert!(!serialized.contains(hub_pin.as_str()));
    }

    #[test]
    fn out_of_order_messages_are_protocol_errors() {
        let mut camera = CameraPairing::new(test_pin(), "camera-1");
        assert_eq!(
            camera.on_share(PairingShare { share: vec![1] }),
            Err(PairingError::Protocol("share before hello"))
        );

        let (mut hub, _hello) = HubPairing::new("hub-1");
        assert_eq!(
            hub.on_confirm_and_finish(
                &PairingConfirm {
                    confirm: vec![0u8; 32]
                },
                &PairingFinish {
                    nonce: vec![0u8; 12],
                    ciphertext: vec![0],
                }
            ),
            Err(PairingError::Protocol("confirm before welcome"))
        );
    }

    #[test]
    fn lockout_after_five_wrong_confirms_blocks_new_hellos() {
        let mut camera = CameraPairing::new(test_pin(), "camera-1");
        let now = Instant::now();

        let wrong_pin = Pin::parse("111111").unwrap();
        for _ in 0..5 {
            let (mut hub, hello) = HubPairing::new("hub-1");
            let welcome = camera.on_hello(hello, now).unwrap();
            let (share, hub_confirm) = hub.on_welcome(welcome, &wrong_pin).unwrap();
            camera.on_share(share).unwrap();
            let error = camera
                .on_confirm(&hub_confirm, &sample_secrets(), now)
                .unwrap_err();
            assert_eq!(error, PairingError::WrongConfirm);
        }

        let error = camera
            .on_hello(
                PairingHello {
                    hub_id: "hub-1".to_string(),
                },
                now,
            )
            .unwrap_err();
        match error {
            PairingError::Locked { retry_after } => {
                assert!(retry_after > Duration::from_secs(50));
                assert!(retry_after <= Duration::from_secs(60));
            }
            other => panic!("expected locked, got {other:?}"),
        }

        let later = now + Duration::from_secs(61);
        let welcome = camera
            .on_hello(
                PairingHello {
                    hub_id: "hub-1".to_string(),
                },
                later,
            )
            .unwrap();
        assert_eq!(welcome.camera_id, "camera-1");
    }

    #[test]
    fn ciphertext_never_contains_token_or_fingerprint_plaintext() {
        let pin = test_pin();
        let mut camera = CameraPairing::new(pin.clone(), "camera-1");
        let (mut hub, hello) = HubPairing::new("hub-1");
        let now = Instant::now();

        let welcome = camera.on_hello(hello, now).unwrap();
        let (share, hub_confirm) = hub.on_welcome(welcome, &pin).unwrap();
        camera.on_share(share).unwrap();
        let secrets = sample_secrets();
        let (camera_confirm, finish) = camera.on_confirm(&hub_confirm, &secrets, now).unwrap();

        assert!(!finish.ciphertext.windows(9).any(|w| w == b"token-abc"));
        assert!(!finish.ciphertext.windows(64).any(|w| {
            let expected = secrets.fingerprint.as_bytes();
            w == expected
        }));
        let wire = serde_json::to_vec(&finish).unwrap();
        assert!(!wire.windows(9).any(|w| w == b"token-abc"));

        let received = hub.on_confirm_and_finish(&camera_confirm, &finish).unwrap();
        assert_eq!(received.token, secrets.token);
    }
}
