use std::fmt;

use rand::Rng;
use rand::distributions::Uniform;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Pin(String);

impl Pin {
    pub fn generate() -> Self {
        let mut rng = rand::rngs::OsRng;
        let value = rng.sample(Uniform::from(0..1_000_000));
        Self(format!("{value:06}"))
    }

    pub fn parse(text: &str) -> Result<Self, PinError> {
        if text.len() == 6 && text.bytes().all(|byte| byte.is_ascii_digit()) {
            Ok(Self(text.to_string()))
        } else {
            Err(PinError(text.to_string()))
        }
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl fmt::Display for Pin {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(&self.0)
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct PinError(pub String);

impl fmt::Display for PinError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "PIN must be six digits, got {:?}", self.0)
    }
}

impl std::error::Error for PinError {}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn generated_pins_are_six_digits_including_leading_zeroes() {
        for _ in 0..50 {
            let pin = Pin::generate();
            assert_eq!(pin.as_str().len(), 6);
            assert!(pin.as_str().bytes().all(|byte| byte.is_ascii_digit()));
        }
    }

    #[test]
    fn parsed_pins_keep_leading_zeroes() {
        let pin = Pin::parse("004213").unwrap();
        assert_eq!(pin.as_str(), "004213");

        assert!(Pin::parse("4213").is_err());
        assert!(Pin::parse("00421a").is_err());
        assert!(Pin::parse("0042130").is_err());
        assert!(Pin::parse("").is_err());
    }
}
