//! Phones the hub has paired, kept in a small JSON file so they reconnect
//! without pairing again. Only a hash of each phone's token is stored.

use std::collections::BTreeMap;
use std::path::PathBuf;

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PairedPhone {
    pub name: String,
    pub model: String,
    pub camera: u32,
    pub token_sha256: String,
    pub srt_passphrase: String,
}

#[derive(Default, Serialize, Deserialize)]
struct File {
    phones: BTreeMap<String, PairedPhone>,
}

pub struct PhoneStore {
    path: Option<PathBuf>,
    file: File,
}

pub fn hash_token(token: &str) -> String {
    Sha256::digest(token.as_bytes())
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}

impl PhoneStore {
    pub fn open(path: Option<PathBuf>) -> Self {
        let file = path
            .as_ref()
            .and_then(|p| std::fs::read(p).ok())
            .and_then(|b| serde_json::from_slice(&b).ok())
            .unwrap_or_default();
        Self { path, file }
    }

    pub fn get(&self, device_id: &str) -> Option<&PairedPhone> {
        self.file.phones.get(device_id)
    }

    /// The phone's entry, if `token` is the one it was given.
    pub fn check(&self, device_id: &str, token: &str) -> Option<&PairedPhone> {
        self.get(device_id)
            .filter(|p| p.token_sha256 == hash_token(token))
    }

    /// The lowest camera number not in use.
    pub fn next_camera(&self) -> u32 {
        (1..)
            .find(|n| !self.file.phones.values().any(|p| p.camera == *n))
            .unwrap_or(1)
    }

    pub fn insert(&mut self, device_id: &str, phone: PairedPhone) {
        self.file.phones.insert(device_id.to_string(), phone);
        self.save();
    }

    pub fn remove(&mut self, device_id: &str) {
        self.file.phones.remove(device_id);
        self.save();
    }

    pub fn all(&self) -> impl Iterator<Item = (&String, &PairedPhone)> {
        self.file.phones.iter()
    }

    fn save(&self) {
        let Some(path) = &self.path else { return };
        if let Ok(json) = serde_json::to_vec_pretty(&self.file) {
            let tmp = path.with_extension("tmp");
            if std::fs::write(&tmp, json).is_ok() {
                let _ = std::fs::rename(&tmp, path);
            }
        }
    }
}
