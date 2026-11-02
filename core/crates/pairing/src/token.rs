use std::collections::HashSet;
use std::fmt;

use rand::RngCore;

#[derive(Clone, Debug, Default)]
pub struct TokenLedger {
    issued: HashSet<String>,
}

impl TokenLedger {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn issue(&mut self) -> String {
        let mut bytes = [0u8; 32];
        rand::rngs::OsRng.fill_bytes(&mut bytes);
        let token: String = bytes.iter().map(|byte| format!("{byte:02x}")).collect();
        self.issued.insert(token.clone());
        token
    }

    /// Insert a known token (e.g. a pre-shared pairing token) without generating
    /// new randomness. Used by the fake camera to start with a fixed token.
    pub fn seed(&mut self, token: &str) {
        self.issued.insert(token.to_string());
    }

    pub fn revoke(&mut self, token: &str) -> bool {
        self.issued.remove(token)
    }

    pub fn is_valid(&self, token: &str) -> bool {
        self.issued.contains(token)
    }

    pub fn issued_count(&self) -> usize {
        self.issued.len()
    }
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
}
