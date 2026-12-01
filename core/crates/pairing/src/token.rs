use std::collections::HashSet;
use std::fmt;

use rand::RngCore;
use sha2::{Digest, Sha256};

#[derive(Clone, Debug, Default)]
pub struct TokenLedger {
    accepted_digests: HashSet<[u8; 32]>,
}

impl TokenLedger {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn issue(&mut self) -> String {
        let mut bytes = [0u8; 32];
        rand::rngs::OsRng.fill_bytes(&mut bytes);
        let token: String = bytes.iter().map(|byte| format!("{byte:02x}")).collect();
        self.accepted_digests.insert(token_digest(&token));
        token
    }

    /// Insert a known token (e.g. a pre-shared pairing token) without generating
    /// new randomness. Used by the fake camera to start with a fixed token.
    pub fn seed(&mut self, token: &str) {
        self.accepted_digests.insert(token_digest(token));
    }

    pub fn revoke(&mut self, token: &str) -> bool {
        self.accepted_digests.remove(&token_digest(token))
    }

    pub fn is_valid(&self, token: &str) -> bool {
        self.accepted_digests.contains(&token_digest(token))
    }

    pub fn issued_count(&self) -> usize {
        self.accepted_digests.len()
    }

    /// Return the allow-list in a non-replayable form suitable for persistence.
    pub fn digest_snapshot(&self) -> Vec<String> {
        let mut digests = self
            .accepted_digests
            .iter()
            .map(|digest| digest.iter().map(|byte| format!("{byte:02x}")).collect())
            .collect::<Vec<String>>();
        digests.sort();
        digests
    }

    /// Restore an allow-list snapshot. Each entry must be a 32-byte SHA-256 digest in hex.
    pub fn from_digest_snapshot(digests: &[String]) -> Result<Self, String> {
        let mut accepted_digests = HashSet::with_capacity(digests.len());
        for digest in digests {
            if digest.len() != 64 || !digest.bytes().all(|byte| byte.is_ascii_hexdigit()) {
                return Err("token digest snapshot contains an invalid digest".to_string());
            }
            let mut decoded = [0u8; 32];
            for (index, byte) in decoded.iter_mut().enumerate() {
                let offset = index * 2;
                *byte = u8::from_str_radix(&digest[offset..offset + 2], 16)
                    .map_err(|_| "token digest snapshot contains an invalid digest".to_string())?;
            }
            accepted_digests.insert(decoded);
        }
        Ok(Self { accepted_digests })
    }

    /// Revoke every token, including tokens restored from a previous process.
    pub fn clear(&mut self) -> bool {
        let had_tokens = !self.accepted_digests.is_empty();
        self.accepted_digests.clear();
        had_tokens
    }
}

fn token_digest(token: &str) -> [u8; 32] {
    Sha256::digest(token.as_bytes()).into()
}

#[derive(Debug, PartialEq, Eq)]
pub struct TokenError;

impl fmt::Display for TokenError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str("token was not issued by this camera")
    }
}

impl std::error::Error for TokenError {}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tokens_are_long_random_and_revocable() {
        let mut ledger = TokenLedger::new();
        let token = ledger.issue();

        assert_eq!(token.len(), 64);
        assert!(token.bytes().all(|byte| byte.is_ascii_hexdigit()));
        assert!(ledger.is_valid(&token));
        assert_eq!(ledger.issued_count(), 1);

        let other = ledger.issue();
        assert_ne!(token, other);
        assert_eq!(ledger.issued_count(), 2);

        assert!(ledger.revoke(&token));
        assert!(!ledger.is_valid(&token));
        assert!(!ledger.revoke(&token));
        assert!(ledger.is_valid(&other));
    }

    #[test]
    fn digest_snapshot_restores_validation_without_storing_reusable_tokens() {
        let mut ledger = TokenLedger::new();
        let token = ledger.issue();
        let snapshot = ledger.digest_snapshot();

        assert_eq!(snapshot.len(), 1);
        assert!(!snapshot[0].contains(&token));

        let mut restored = TokenLedger::from_digest_snapshot(&snapshot).unwrap();
        assert!(restored.is_valid(&token));
        assert!(restored.revoke(&token));
        assert!(!restored.is_valid(&token));
    }

    #[test]
    fn digest_snapshot_rejects_malformed_values_and_clear_revokes_restored_tokens() {
        assert!(TokenLedger::from_digest_snapshot(&["not-a-digest".to_string()]).is_err());

        let mut ledger = TokenLedger::new();
        let token = ledger.issue();
        let mut restored = TokenLedger::from_digest_snapshot(&ledger.digest_snapshot()).unwrap();
        assert!(restored.clear());
        assert!(!restored.is_valid(&token));
        assert!(!restored.clear());
    }
}
