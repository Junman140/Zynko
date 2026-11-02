use std::collections::BTreeMap;
use std::fmt;

#[derive(Debug, PartialEq, Eq)]
pub enum StorageError {
    NotFound(String),
    Backend(String),
}

impl fmt::Display for StorageError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NotFound(key) => write!(formatter, "no stored secret for {key}"),
            Self::Backend(message) => write!(formatter, "secure storage backend error: {message}"),
        }
    }
}

impl std::error::Error for StorageError {}

pub trait SecureStore {
    fn store(&mut self, key: &str, value: &[u8]) -> Result<(), StorageError>;
    fn load(&mut self, key: &str) -> Result<Option<Vec<u8>>, StorageError>;
    fn delete(&mut self, key: &str) -> Result<bool, StorageError>;
}

#[derive(Clone, Debug, Default)]
pub struct MemorySecureStore {
    entries: BTreeMap<String, Vec<u8>>,
}

impl MemorySecureStore {
    pub fn new() -> Self {
        Self::default()
    }
}

impl SecureStore for MemorySecureStore {
    fn store(&mut self, key: &str, value: &[u8]) -> Result<(), StorageError> {
        self.entries.insert(key.to_string(), value.to_vec());
        Ok(())
    }

    fn load(&mut self, key: &str) -> Result<Option<Vec<u8>>, StorageError> {
        Ok(self.entries.get(key).cloned())
    }

    fn delete(&mut self, key: &str) -> Result<bool, StorageError> {
        Ok(self.entries.remove(key).is_some())
    }
}

#[cfg(feature = "desktop-store")]
pub mod desktop {
    use super::*;

    pub struct KeyringStore {
        service: String,
    }

    impl KeyringStore {
        pub fn new(service: impl Into<String>) -> Self {
            Self {
                service: service.into(),
            }
        }

        fn entry(&self, key: &str) -> Result<keyring::Entry, StorageError> {
            keyring::Entry::new(&self.service, key)
                .map_err(|error| StorageError::Backend(error.to_string()))
        }
    }

    impl SecureStore for KeyringStore {
        fn store(&mut self, key: &str, value: &[u8]) -> Result<(), StorageError> {
            let password = String::from_utf8_lossy(value).into_owned();
            self.entry(key)?
                .set_password(&password)
                .map_err(|error| StorageError::Backend(error.to_string()))
        }

        fn load(&mut self, key: &str) -> Result<Option<Vec<u8>>, StorageError> {
            match self.entry(key)?.get_password() {
                Ok(password) => Ok(Some(password.into_bytes())),
                Err(keyring::Error::NoEntry) => Ok(None),
                Err(error) => Err(StorageError::Backend(error.to_string())),
            }
        }

        fn delete(&mut self, key: &str) -> Result<bool, StorageError> {
            match self.entry(key)?.delete_credential() {
                Ok(()) => Ok(true),
                Err(keyring::Error::NoEntry) => Ok(false),
                Err(error) => Err(StorageError::Backend(error.to_string())),
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn memory_store_round_trips_and_deletes() {
        let mut store = MemorySecureStore::new();
        assert_eq!(store.load("camera:1").unwrap(), None);

        store.store("camera:1", b"token-abc").unwrap();
        assert_eq!(store.load("camera:1").unwrap(), Some(b"token-abc".to_vec()));

        assert!(store.delete("camera:1").unwrap());
        assert!(!store.delete("camera:1").unwrap());
        assert_eq!(store.load("camera:1").unwrap(), None);
    }

    #[cfg(feature = "desktop-store")]
    #[test]
    fn keyring_store_round_trips_and_deletes() {
        use desktop::KeyringStore;

        let mut store = KeyringStore::new("zynko-test-suite");
        let key = format!("camera-roundtrip-{}", std::process::id());
        let _ = store.delete(&key);
        assert_eq!(store.load(&key).unwrap(), None);

        store.store(&key, b"token-xyz").unwrap();
        assert_eq!(store.load(&key).unwrap(), Some(b"token-xyz".to_vec()));

        assert!(store.delete(&key).unwrap());
        assert!(!store.delete(&key).unwrap());
        assert_eq!(store.load(&key).unwrap(), None);
    }
}
