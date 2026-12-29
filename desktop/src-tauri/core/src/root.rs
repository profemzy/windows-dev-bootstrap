//! Where the engine's files are, and how to start it.

use std::ffi::OsString;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use crate::process::command;
use crate::text::decode_utf8;

pub fn is_root(path: &Path) -> bool {
    ["Install-All.ps1", "lib/Common.ps1", "config/catalog.json"]
        .iter()
        .all(|f| path.join(f).is_file())
}

/// A chosen folder is used or reported as broken, never silently replaced by the bundled files.
pub fn resolve(chosen: Option<&Path>, candidates: &[PathBuf]) -> crate::Result<PathBuf> {
    if let Some(path) = chosen {
        return if is_root(path) {
            Ok(path.to_path_buf())
        } else {
            Err(format!("{} does not contain the setup scripts. Choose another folder in Settings, or go back to the built-in scripts.", path.display()))
        };
    }
    candidates
        .iter()
        .find(|p| is_root(p))
        .cloned()
        .ok_or_else(|| {
            "The setup scripts are missing from this installation. Reinstall WinDev Bootstrap."
                .to_string()
        })
}

pub fn read_catalog(root: &Path) -> crate::Result<serde_json::Value> {
    let path = root.join("config").join("catalog.json");
    let bytes =
        fs::read(&path).map_err(|e| format!("{} could not be read. {e}", path.display()))?;
    let catalog: serde_json::Value = serde_json::from_str(&decode_utf8(&bytes)?)
        .map_err(|e| format!("{} is not valid. {e}", path.display()))?;
    match catalog["schemaVersion"].as_u64() {
        Some(1) => Ok(catalog),
        _ => Err("The setup scripts are from a version this app does not support.".into()),
    }
}

/// Windows PowerShell is on every PC and cannot be updated away by the run it is hosting.
pub fn powershell() -> PathBuf {
    if cfg!(windows) {
        let system = std::env::var_os("SystemRoot").unwrap_or_else(|| r"C:\Windows".into());
        PathBuf::from(system).join(r"System32\WindowsPowerShell\v1.0\powershell.exe")
    } else {
        "pwsh".into()
    }
}

/// `Install-All.ps1` with the given arguments.
pub fn engine(root: &Path, args: impl IntoIterator<Item = impl Into<OsString>>) -> Command {
    let root = plain_path(root);
    let mut cmd = command(powershell());
    cmd.args([
        "-NoLogo",
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
    ])
    .arg(root.join("Install-All.ps1"))
    .args(args.into_iter().map(Into::into))
    .current_dir(&root)
    .env("NO_COLOR", "1")
    .env("WSL_UTF8", "1");
    cmd
}

/// Tauri returns `\\?\C:\...` paths, which Windows PowerShell does not accept and nobody wants to read.
pub fn plain_path(path: &Path) -> PathBuf {
    match path.to_str().and_then(|p| p.strip_prefix(r"\\?\")) {
        Some(rest) => match rest.strip_prefix(r"UNC\") {
            Some(share) => format!(r"\\{share}").into(),
            None => rest.into(),
        },
        None => path.into(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::files::temp_dir;

    #[test]
    fn a_broken_choice_is_an_error() {
        let good = temp_dir("root");
        for file in ["Install-All.ps1", "lib/Common.ps1", "config/catalog.json"] {
            fs::create_dir_all(good.join(file).parent().unwrap()).unwrap();
            fs::write(good.join(file), r#"{"schemaVersion":1}"#).unwrap();
        }
        let empty = temp_dir("empty");
        let candidates = [empty.clone(), good.clone()];
        assert_eq!(resolve(None, &candidates).unwrap(), good);
        assert_eq!(resolve(Some(&good), &[]).unwrap(), good);
        assert!(resolve(Some(&empty), &candidates).is_err());
        assert!(resolve(None, &[]).is_err());
        assert!(read_catalog(&good).is_ok());
        fs::write(good.join("config/catalog.json"), r#"{"schemaVersion":9}"#).unwrap();
        assert!(read_catalog(&good).is_err());
    }

    #[test]
    fn removes_the_verbatim_prefix() {
        assert_eq!(
            plain_path(Path::new(r"\\?\C:\Program Files\x")),
            Path::new(r"C:\Program Files\x")
        );
        assert_eq!(
            plain_path(Path::new(r"\\?\UNC\server\x")),
            Path::new(r"\\server\x")
        );
        assert_eq!(plain_path(Path::new(r"D:\plain")), Path::new(r"D:\plain"));
    }
}
