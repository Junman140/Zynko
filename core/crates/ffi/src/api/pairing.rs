use zynko_pairing::{HubPairing, PairingError, Pin};

pub use zynko_pairing::PairingHello;

/// The hub side of the six-digit-PIN PAKE pairing exchange.
///
/// The UI drives this state machine: create one, send `hello`, feed it the
/// camera's welcome, then feed the camera's confirm+finish. It holds no I/O;
/// the caller moves the serialized messages over the WebSocket.
#[flutter_rust_bridge::frb(opaque)]
pub struct HubPairingSession {
    inner: Option<HubPairing>,
}

#[derive(Debug)]
pub enum PairingStepError {
    Locked { retry_after_s: u64 },
    Protocol(String),
    WrongConfirm,
    Crypto(String),
    NotStarted,
}

impl PairingStepError {
    fn from(error: PairingError) -> Self {
        match error {
            PairingError::Locked { retry_after } => Self::Locked {
                retry_after_s: retry_after.as_secs(),
            },
            PairingError::Protocol(detail) => Self::Protocol(detail.to_string()),
            PairingError::WrongConfirm => Self::WrongConfirm,
            PairingError::Crypto(detail) => Self::Crypto(detail),
        }
    }

    pub fn code(&self) -> &'static str {
        match self {
            Self::Locked { .. } => "locked",
            Self::Protocol(_) => "protocol",
            Self::WrongConfirm => "wrong_confirm",
            Self::Crypto(_) => "crypto",
            Self::NotStarted => "not_started",
        }
    }

    pub fn retry_after_seconds(&self) -> Option<u64> {
        match self {
            Self::Locked { retry_after_s } => Some(*retry_after_s),
            _ => None,
        }
    }
}

impl std::fmt::Display for PairingStepError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Locked { retry_after_s } => {
                write!(f, "pairing locked, retry after {retry_after_s}s")
            }
            Self::Protocol(detail) => write!(f, "pairing protocol error: {detail}"),
            Self::WrongConfirm => write!(f, "wrong PIN (confirm mismatch)"),
            Self::Crypto(detail) => write!(f, "pairing crypto error: {detail}"),
            Self::NotStarted => write!(f, "pairing not started"),
        }
    }
}

/// The confirm MAC the hub produces to send to the camera.
#[derive(Debug, Clone)]
pub struct ConfirmMessage {
    pub confirm: Vec<u8>,
}

/// The finish message (encrypted token + fingerprint) the hub produces.
#[derive(Debug, Clone)]
pub struct FinishMessage {
    pub nonce: Vec<u8>,
    pub ciphertext: Vec<u8>,
}

/// The token + pinned-TLS fingerprint that result from a successful pairing.
#[derive(Debug, Clone)]
pub struct PairingResult {
    pub token: String,
    pub fingerprint: String,
}

impl HubPairingSession {
    /// Start a session and get the initial `PairingHello` to send to the camera.
    pub fn start(hub_id: String) -> (Self, PairingHello) {
        let (inner, hello) = HubPairing::new(hub_id);
        (Self { inner: Some(inner) }, hello)
    }

    /// Feed the camera's welcome plus the user's six-digit PIN; returns the
    /// share + confirm to send back. A wrong PIN surfaces as `WrongConfirm`.
    pub fn on_welcome(
        &mut self,
        camera_id: String,
        camera_share: Vec<u8>,
        pin: String,
    ) -> Result<(Vec<u8>, ConfirmMessage), PairingStepError> {
        let inner = self.inner.as_mut().ok_or(PairingStepError::NotStarted)?;
        let pin =
            Pin::parse(&pin).map_err(|error| PairingStepError::Protocol(error.to_string()))?;
        let welcome = zynko_pairing::PairingWelcome {
            camera_id,
            share: camera_share,
        };
        let (share, confirm) = inner
            .on_welcome(welcome, &pin)
            .map_err(PairingStepError::from)?;
        Ok((
            share.share,
            ConfirmMessage {
                confirm: confirm.confirm,
            },
        ))
    }

    /// Feed the camera's confirm + finish; returns the token and fingerprint.
    pub fn on_confirm_and_finish(
        &mut self,
        camera_confirm: Vec<u8>,
        nonce: Vec<u8>,
        ciphertext: Vec<u8>,
    ) -> Result<PairingResult, PairingStepError> {
        let inner = self.inner.as_mut().ok_or(PairingStepError::NotStarted)?;
        let confirm = zynko_pairing::PairingConfirm {
            confirm: camera_confirm,
        };
        let finish = zynko_pairing::PairingFinish { nonce, ciphertext };
        let secrets = inner
            .on_confirm_and_finish(&confirm, &finish)
            .map_err(PairingStepError::from)?;
        Ok(PairingResult {
            token: secrets.token,
            fingerprint: secrets.fingerprint,
        })
    }

    /// The camera id the hub learned from the welcome, if any.
    pub fn paired_camera_id(&self) -> Option<String> {
        self.inner
            .as_ref()
            .and_then(|inner| inner.paired_camera_id())
            .map(str::to_string)
    }
}

/// Run the complete PAKE exchange against a camera's `/v1/pair` endpoint.
/// `pinned_fingerprint` is optional for local `ws://` connections and required
/// by the client for `wss://` connections.
pub async fn pair_camera(
    url: String,
    hub_id: String,
    pin: String,
    pinned_fingerprint: Option<String>,
) -> Result<PairingResult, String> {
    let pin = Pin::parse(&pin).map_err(|error| error.to_string())?;
    let pinned = pinned_fingerprint.map(zynko_pairing::PinnedIdentity::from_fingerprint);
    let secrets = zynko_client::pair_camera(
        &url,
        &hub_id,
        &pin,
        pinned.as_ref(),
        &zynko_proto::LinkConfig::default(),
    )
    .await
    .map_err(|error| error.to_string())?;
    Ok(PairingResult {
        token: secrets.token,
        fingerprint: secrets.fingerprint,
    })
}
