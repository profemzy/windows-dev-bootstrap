//! Child processes get the environment as it is now, not as it was when this app started.
//! Otherwise a tool installed a minute ago would look missing.

use std::ffi::{OsStr, OsString};
use std::path::PathBuf;
use std::process::Command;

pub type Vars = Vec<(OsString, OsString)>;

pub fn refresh(cmd: &mut Command) {
    if let Some(vars) = current() {
        cmd.env_clear().envs(vars);
    }
}

/// The environment a newly signed-in program would get, plus what only this process has.
/// `None` where there is nothing to refresh from.
fn current() -> Option<Vars> {
    #[cfg(windows)]
    {
        Some(merge(
            windows::user_environment()?,
            std::env::vars_os().collect(),
        ))
    }
    #[cfg(not(windows))]
    {
        None
    }
}

/// Finds a program on the current PATH. `None` means it is not installed.
pub fn find_program(name: &str) -> Option<PathBuf> {
    let path = current()
        .and_then(|vars| get(&vars, "PATH").map(OsStr::to_os_string))
        .or_else(|| std::env::var_os("PATH"))?;
    let file = if cfg!(windows) {
        format!("{name}.exe")
    } else {
        name.to_string()
    };
    std::env::split_paths(&path)
        .filter(|dir| dir.is_absolute())
        .map(|dir| dir.join(&file))
        // Store aliases such as wt.exe exist but cannot be opened, so do not follow them.
        .find(|p| p.symlink_metadata().is_ok_and(|m| !m.is_dir()))
}

fn same(a: &OsStr, b: &str) -> bool {
    a.to_string_lossy().eq_ignore_ascii_case(b)
}

fn get<'a>(vars: &'a Vars, name: &str) -> Option<&'a OsStr> {
    vars.iter()
        .find(|(k, _)| same(k, name))
        .map(|(_, v)| v.as_os_str())
}

#[cfg_attr(not(any(windows, test)), allow(dead_code))]
fn merge(mut fresh: Vars, inherited: Vars) -> Vars {
    for (name, value) in inherited {
        let text = name.to_string_lossy();
        // A PowerShell 7 module path would break Windows PowerShell, which works out its own.
        if text.is_empty() || text.starts_with('=') || same(&name, "PSModulePath") {
            continue;
        }
        match fresh.iter_mut().find(|(k, _)| same(k, &text)) {
            None => fresh.push((name, value)),
            Some((_, current)) if same(&name, "PATH") => *current = merge_paths(current, &value),
            Some(_) => {}
        }
    }
    fresh
}

/// Current entries first, then any that only this process has.
fn merge_paths(fresh: &OsStr, inherited: &OsStr) -> OsString {
    let key = |entry: &str| entry.trim_end_matches('\\').to_lowercase();
    let mut out = fresh.to_string_lossy().trim_end_matches(';').to_string();
    let mut seen: Vec<String> = out.split(';').map(key).collect();
    for entry in inherited
        .to_string_lossy()
        .split(';')
        .filter(|e| !e.is_empty())
    {
        if !seen.contains(&key(entry)) {
            seen.push(key(entry));
            out.push(';');
            out.push_str(entry);
        }
    }
    out.into()
}

#[cfg(windows)]
mod windows {
    use super::Vars;
    use std::ffi::OsString;
    use std::os::windows::ffi::OsStringExt;
    use std::ptr::null_mut;
    use windows_sys::Win32::Foundation::CloseHandle;
    use windows_sys::Win32::Security::{TOKEN_DUPLICATE, TOKEN_QUERY};
    use windows_sys::Win32::System::Environment::{
        CreateEnvironmentBlock, DestroyEnvironmentBlock,
    };
    use windows_sys::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};

    /// Builds the user's environment from the registry, as Explorer does at sign-in.
    pub fn user_environment() -> Option<Vars> {
        // SAFETY: handles and the block are checked and freed. The block is a list of
        // NUL-terminated UTF-16 strings that ends with an empty one.
        unsafe {
            let mut token = null_mut();
            if OpenProcessToken(
                GetCurrentProcess(),
                TOKEN_QUERY | TOKEN_DUPLICATE,
                &mut token,
            ) == 0
            {
                return None;
            }
            let mut block = null_mut();
            let ok = CreateEnvironmentBlock(&mut block, token, 0);
            CloseHandle(token);
            if ok == 0 {
                return None;
            }
            let mut vars = Vars::new();
            let mut at = block as *const u16;
            while *at != 0 {
                let len = (0..).take_while(|i| *at.add(*i) != 0).count();
                let entry = std::slice::from_raw_parts(at, len);
                // Names may start with '=', as in "=C:=C:\dir".
                if let Some(eq) = entry.iter().skip(1).position(|c| *c == u16::from(b'=')) {
                    vars.push((
                        OsString::from_wide(&entry[..eq + 1]),
                        OsString::from_wide(&entry[eq + 2..]),
                    ));
                }
                at = at.add(len + 1);
            }
            DestroyEnvironmentBlock(block);
            Some(vars)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn vars(pairs: &[(&str, &str)]) -> Vars {
        pairs.iter().map(|(k, v)| (k.into(), v.into())).collect()
    }

    #[test]
    fn fresh_values_win_and_paths_are_joined() {
        let merged = merge(
            vars(&[("Path", r"C:\Windows;C:\New\bin;"), ("GOPATH", "new")]),
            vars(&[
                ("PATH", r"c:\windows\;D:\session"),
                ("GOPATH", "old"),
                ("ONLY_HERE", "1"),
                ("PSModulePath", "x"),
                ("=C:", "y"),
            ]),
        );
        assert_eq!(
            merged,
            vars(&[
                ("Path", r"C:\Windows;C:\New\bin;D:\session"),
                ("GOPATH", "new"),
                ("ONLY_HERE", "1")
            ])
        );
    }

    #[cfg(unix)]
    #[test]
    fn finds_programs() {
        assert!(find_program("sh").is_some());
        assert!(find_program("no-such-program-here").is_none());
    }
}
