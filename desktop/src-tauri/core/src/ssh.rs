//! The user's SSH public keys. Private keys are never read.

use serde::Serialize;
use std::fs;
use std::path::Path;

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SshKey {
    pub file: String,
    pub kind: String,
    pub comment: String,
    pub public_key: String,
}

pub fn list(home: &Path) -> Vec<SshKey> {
    let mut keys: Vec<SshKey> = fs::read_dir(home.join(".ssh"))
        .into_iter()
        .flatten()
        .flatten()
        .filter(|entry| entry.path().extension().is_some_and(|e| e == "pub"))
        .filter_map(|entry| {
            parse(
                &entry.file_name().to_string_lossy(),
                &fs::read_to_string(entry.path()).ok()?,
            )
        })
        .collect();
    keys.sort_by(|a, b| a.file.cmp(&b.file));
    keys
}

fn parse(file: &str, text: &str) -> Option<SshKey> {
    let line = text.trim();
    let mut parts = line.splitn(3, ' ');
    let (kind, _key) = (parts.next()?, parts.next()?);
    if !(kind.starts_with("ssh-") || kind.starts_with("ecdsa-") || kind.starts_with("sk-"))
        || line.contains('\n')
    {
        return None;
    }
    Some(SshKey {
        file: file.to_string(),
        kind: kind.to_string(),
        comment: parts.next().unwrap_or_default().to_string(),
        public_key: line.to_string(),
    })
}

/// The default key name must be free, so that nothing can be overwritten.
pub fn can_create(home: &Path) -> crate::Result<()> {
    let key = home.join(".ssh").join("id_ed25519");
    if key.exists() || key.with_extension("pub").exists() {
        return Err("You already have an id_ed25519 key.".into());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lists_public_keys_only() {
        let home = crate::files::temp_dir("ssh");
        assert!(list(&home).is_empty() && can_create(&home).is_ok());
        let ssh = home.join(".ssh");
        fs::create_dir_all(&ssh).unwrap();
        fs::write(ssh.join("id_ed25519"), "PRIVATE").unwrap();
        fs::write(ssh.join("id_ed25519.pub"), "ssh-ed25519 AAAA me@pc work\n").unwrap();
        fs::write(ssh.join("notes.pub"), "hello").unwrap();
        let keys = list(&home);
        assert_eq!(keys.len(), 1);
        assert_eq!(
            (keys[0].kind.as_str(), keys[0].comment.as_str()),
            ("ssh-ed25519", "me@pc work")
        );
        assert!(can_create(&home).is_err());
    }
}
