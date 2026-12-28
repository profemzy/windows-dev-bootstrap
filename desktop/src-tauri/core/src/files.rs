//! Editing files the user owns: never overwrite what could not be read, always back up first.

use serde::Serialize;
use std::fs;
use std::path::{Path, PathBuf};

use crate::text::decode_utf8;

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct UserFile {
    pub path: String,
    pub exists: bool,
    /// Text with `\n` line ends. Empty when the file is missing or unreadable.
    pub content: String,
    /// Why the file could not be read. It must not be saved over.
    pub error: Option<String>,
}

pub fn home() -> crate::Result<PathBuf> {
    dirs::home_dir().ok_or_else(|| "Your user folder could not be found.".to_string())
}

/// The folder the engine also uses for its runs and backups.
pub fn data_dir() -> crate::Result<PathBuf> {
    dirs::data_local_dir()
        .map(|d| d.join("WinDevBootstrap"))
        .ok_or_else(|| "Your local app data folder could not be found.".to_string())
}

fn read_text(path: &Path) -> crate::Result<Option<String>> {
    match fs::read(path) {
        Ok(bytes) => decode_utf8(&bytes).map(Some),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e.to_string()),
    }
}

fn unix_lines(text: &str) -> String {
    text.replace("\r\n", "\n")
}

pub fn read_user_file(path: &Path) -> UserFile {
    let (exists, content, error) = match read_text(path) {
        Ok(Some(text)) => (true, unix_lines(&text), None),
        Ok(None) => (false, String::new(), None),
        Err(e) => (true, String::new(), Some(e)),
    };
    UserFile {
        path: path.display().to_string(),
        exists,
        content,
        error,
    }
}

/// Saves `content` if the file still holds `expected`, the text the user started from.
/// The previous version goes to a new folder under `backup_root`.
pub fn save_user_file(
    path: &Path,
    content: &str,
    expected: &str,
    backup_root: &Path,
) -> crate::Result<UserFile> {
    let name = path.file_name().unwrap_or_default().to_string_lossy();
    let current = read_text(path).map_err(|e| {
        format!("{name} was not saved because the existing file cannot be read. {e}")
    })?;
    if unix_lines(current.as_deref().unwrap_or("")) != unix_lines(expected) {
        return Err(format!(
            "{name} was changed by another program. Reload it and make your changes again."
        ));
    }

    let mut content = unix_lines(content);
    if let Some(current) = &current {
        if unix_lines(current) == content {
            return Ok(read_user_file(path));
        }
        if current.contains("\r\n") {
            content = content.replace('\n', "\r\n");
        }
        back_up(path, backup_root)
            .map_err(|e| format!("{name} was not saved because it could not be backed up. {e}"))?;
    }
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("{name} could not be saved. {e}"))?;
    }
    fs::write(path, content).map_err(|e| format!("{name} could not be saved. {e}"))?;
    Ok(read_user_file(path))
}

/// Same layout as the engine: `<root>/<yyyyMMdd-HHmmss>/` with the file and a `manifest.json`.
fn back_up(path: &Path, backup_root: &Path) -> std::io::Result<()> {
    fs::create_dir_all(backup_root)?;
    let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S").to_string();
    let mut dir = backup_root.join(&stamp);
    let mut n = 1;
    while let Err(e) = fs::create_dir(&dir) {
        if e.kind() != std::io::ErrorKind::AlreadyExists || n > 999 {
            return Err(e);
        }
        n += 1;
        dir = backup_root.join(format!("{stamp}-{n}"));
    }
    let backup = dir.join(path.file_name().unwrap_or_default());
    fs::copy(path, &backup)?;
    let manifest = serde_json::json!([{ "original": path, "backup": backup }]);
    fs::write(dir.join("manifest.json"), format!("{manifest:#}"))
}

#[cfg(test)]
pub(crate) fn temp_dir(name: &str) -> PathBuf {
    use std::sync::atomic::{AtomicU32, Ordering};
    static NEXT: AtomicU32 = AtomicU32::new(0);
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    let dir = std::env::temp_dir().join(format!("windev-{name}-{}-{id}", std::process::id()));
    fs::create_dir_all(&dir).unwrap();
    dir
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn refuses_to_save_over_text_it_cannot_read() {
        let dir = temp_dir("latin1");
        let file = dir.join("AGENTS.md");
        fs::write(&file, b"caf\xe9").unwrap();
        let loaded = read_user_file(&file);
        assert!(loaded.exists && loaded.error.is_some());
        assert!(save_user_file(&file, "new", "", &dir.join("b")).is_err());
        assert_eq!(fs::read(&file).unwrap(), b"caf\xe9");
    }

    #[test]
    fn backs_up_every_save() {
        let dir = temp_dir("backup");
        let (file, backups) = (dir.join(".wslconfig"), dir.join("b"));
        save_user_file(&file, "one", "", &backups).unwrap();
        assert!(!backups.exists(), "nothing to back up yet");
        save_user_file(&file, "two", "one", &backups).unwrap();
        save_user_file(&file, "three", "two", &backups).unwrap();
        save_user_file(&file, "three", "three", &backups).unwrap();
        let mut saved: Vec<_> = fs::read_dir(&backups)
            .unwrap()
            .map(|d| fs::read_to_string(d.unwrap().path().join(".wslconfig")).unwrap())
            .collect();
        saved.sort();
        assert_eq!(saved, ["one", "two"]);
    }

    #[test]
    fn keeps_windows_line_ends_and_detects_outside_changes() {
        let dir = temp_dir("crlf");
        let file = dir.join("f");
        fs::write(&file, "a\r\nb\r\n").unwrap();
        assert_eq!(read_user_file(&file).content, "a\nb\n");
        save_user_file(&file, "a\nc\n", "a\nb\n", &dir.join("b")).unwrap();
        assert_eq!(fs::read_to_string(&file).unwrap(), "a\r\nc\r\n");
        assert!(save_user_file(&file, "x", "a\nb\n", &dir.join("b"))
            .unwrap_err()
            .contains("another program"));
    }
}
