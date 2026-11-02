use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct PairingHello {
    pub hub_id: String,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct PairingWelcome {
    pub camera_id: String,
    pub share: Vec<u8>,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct PairingShare {
    pub share: Vec<u8>,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct PairingConfirm {
    pub confirm: Vec<u8>,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct PairingFinish {
    pub nonce: Vec<u8>,
    pub ciphertext: Vec<u8>,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct PairingSecrets {
    pub token: String,
    pub fingerprint: String,
}
