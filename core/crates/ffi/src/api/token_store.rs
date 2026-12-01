use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

use zynko_pairing::{TokenLedger, fingerprint};

const TOKEN_STORE_MAGIC: &[u8] = b"ZYNKO-TOKEN-DIGESTS-1\n";
const MAX_TOKEN_STORE_BYTES: u64 = 1024 * 1024;
static STORAGE_ROOT: OnceLock<PathBuf> = OnceLock::new();

pub(crate) fn configure_storage_root(path: String) -> Result<(), String> {
    let root = PathBuf::from(path);
    if !root.is_absolute() {
        return Err("Storage root must be an absolute path".to_string());
    }
    fs::create_dir_all(&root).map_err(|error| format!("Storage root creation failed: {error}"))?;
    let configured = STORAGE_ROOT.get_or_init(|| root.clone());
    if configured != &root {
        return Err("Storage root is already configured".to_string());
    }
    Ok(())
}

pub(crate) fn token_ledger_path(owner_kind: &str, owner_id: &str) -> Result<PathBuf, String> {
    let root = if let Some(path) = STORAGE_ROOT.get() {
        path.join("zynko")
    } else if let Some(value) = std::env::var_os("LOCALAPPDATA") {
        PathBuf::from(value).join("Zynko")
    } else if cfg!(any(target_os = "macos", target_os = "ios")) {
        PathBuf::from(std::env::var_os("HOME").ok_or("HOME is unavailable for the token store")?)
            .join("Library")
            .join("Application Support")
            .join("Zynko")
    } else if let Some(value) = std::env::var_os("XDG_DATA_HOME") {
        PathBuf::from(value).join("zynko")
    } else {
        PathBuf::from(std::env::var_os("HOME").ok_or("HOME is unavailable for the token store")?)
            .join(".local")
            .join("share")
            .join("zynko")
    };
    Ok(root
        .join("token-ledgers")
        .join(owner_kind)
        .join(format!("{}.json", fingerprint(owner_id.as_bytes()))))
}

pub(crate) fn owner_file_path(
    owner_kind: &str,
    owner_id: &str,
    extension: &str,
) -> Result<PathBuf, String> {
    let mut path = token_ledger_path(owner_kind, owner_id)?;
    path.set_extension(extension);
    Ok(path)
}

pub(crate) fn load_token_ledger(path: &Path) -> Result<TokenLedger, String> {
    let metadata = match fs::metadata(path) {
        Ok(metadata) => metadata,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            return Ok(TokenLedger::new());
        }
        Err(error) => return Err(format!("Token ledger metadata read failed: {error}")),
    };
    if metadata.len() > MAX_TOKEN_STORE_BYTES {
        return Err("Token ledger snapshot exceeds the size limit".to_string());
    }
    let bytes = fs::read(path).map_err(|error| format!("Token ledger read failed: {error}"))?;
    let json = bytes
        .strip_prefix(TOKEN_STORE_MAGIC)
        .ok_or_else(|| "Token ledger snapshot has an unsupported format".to_string())?;
    let digests: Vec<String> = serde_json::from_slice(json)
        .map_err(|error| format!("Token ledger snapshot is malformed: {error}"))?;
    TokenLedger::from_digest_snapshot(&digests)
}

pub(crate) fn persist_token_ledger(path: &Path, ledger: &TokenLedger) -> Result<(), String> {
    let parent = path
        .parent()
        .ok_or_else(|| "Token ledger path has no parent directory".to_string())?;
    fs::create_dir_all(parent).map_err(|error| format!("Token ledger directory: {error}"))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(parent, fs::Permissions::from_mode(0o700))
            .map_err(|error| format!("Token ledger directory permissions: {error}"))?;
    }

    let mut bytes = TOKEN_STORE_MAGIC.to_vec();
    bytes.extend_from_slice(
        &serde_json::to_vec(&ledger.digest_snapshot())
            .map_err(|error| format!("Token ledger serialization failed: {error}"))?,
    );
    if bytes.len() as u64 > MAX_TOKEN_STORE_BYTES {
        return Err("Token ledger snapshot exceeds the size limit".to_string());
    }

    let temporary = path.with_extension(format!("{}.tmp", std::process::id()));
    let mut file = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .open(&temporary)
        .map_err(|error| format!("Token ledger temporary file create failed: {error}"))?;
    file.write_all(&bytes)
        .map_err(|error| format!("Token ledger write failed: {error}"))?;
    file.sync_all()
        .map_err(|error| format!("Token ledger flush failed: {error}"))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&temporary, fs::Permissions::from_mode(0o600))
            .map_err(|error| format!("Token ledger file permissions: {error}"))?;
    }
    #[cfg(windows)]
    if path.exists() {
        fs::remove_file(path)
            .map_err(|error| format!("Token ledger replacement preparation failed: {error}"))?;
    }
    fs::rename(&temporary, path)
        .map_err(|error| format!("Token ledger snapshot replace failed: {error}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ledger_file_restores_tokens_and_persists_revocation_without_token_text() {
        let directory = std::env::temp_dir().join(format!(
            "zynko-token-store-test-{}-{}",
            std::process::id(),
            fingerprint(format!("{:?}", std::thread::current().id()).as_bytes())
        ));
        let path = directory.join("ledger.json");
        let _ = fs::remove_dir_all(&directory);

        let mut ledger = TokenLedger::new();
        let token = ledger.issue();
        persist_token_ledger(&path, &ledger).unwrap();

        let bytes = fs::read(&path).unwrap();
        assert!(!String::from_utf8_lossy(&bytes).contains(&token));
        let mut restored = load_token_ledger(&path).unwrap();
        assert!(restored.is_valid(&token));
        restored.revoke(&token);
        persist_token_ledger(&path, &restored).unwrap();
        assert!(!load_token_ledger(&path).unwrap().is_valid(&token));

        fs::remove_dir_all(directory).unwrap();
    }
}
