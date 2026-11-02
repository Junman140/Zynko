use zynko_pairing::TokenLedger;

/// Validates the pairing token presented by a hub or controller on connect.
pub trait TokenValidator: Send + Sync + 'static {
    fn validate(&self, token: &str) -> bool;
}

impl TokenValidator for TokenLedger {
    fn validate(&self, token: &str) -> bool {
        self.is_valid(token)
    }
}

impl<F> TokenValidator for F
where
    F: Fn(&str) -> bool + Send + Sync + 'static,
{
    fn validate(&self, token: &str) -> bool {
        self(token)
    }
}
