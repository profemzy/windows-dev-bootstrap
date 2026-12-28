//! Restarting as administrator without losing the user's choices.

use std::path::PathBuf;

/// What a normal instance hands to the elevated one.
#[derive(Debug, Default, PartialEq)]
pub struct Resume {
    pub draft: Option<PathBuf>,
    pub wait_for: Option<u32>,
    /// Who was signed in before. An administrator may have entered other credentials.
    pub user: Option<String>,
}

impl Resume {
    pub fn from_args(args: impl IntoIterator<Item = String>) -> Resume {
        let mut resume = Resume::default();
        let mut args = args.into_iter();
        while let Some(arg) = args.next() {
            match arg.as_str() {
                "--resume" => resume.draft = args.next().map(PathBuf::from),
                "--wait-for" => resume.wait_for = args.next().and_then(|v| v.parse().ok()),
                "--user" => resume.user = args.next(),
                _ => {}
            }
        }
        resume
    }

    /// As one command line, the way Windows wants it.
    #[cfg_attr(not(windows), allow(dead_code))]
    fn to_command_line(&self) -> String {
        let mut line = String::new();
        if let Some(draft) = &self.draft {
            line += &format!("--resume \"{}\" ", draft.display());
        }
        if let Some(pid) = self.wait_for {
            line += &format!("--wait-for {pid} ");
        }
        if let Some(user) = &self.user {
            line += &format!("--user \"{}\"", user.replace('"', ""));
        }
        line.trim_end().to_string()
    }
}

pub fn current_user() -> String {
    std::env::var(if cfg!(windows) { "USERNAME" } else { "USER" }).unwrap_or_default()
}

#[cfg(windows)]
mod imp {
    use super::Resume;
    use std::mem::{size_of, zeroed};
    use std::os::windows::ffi::OsStrExt;
    use std::ptr::null_mut;
    use windows_sys::Win32::Foundation::{
        CloseHandle, GetLastError, ERROR_CANCELLED, WAIT_OBJECT_0,
    };
    use windows_sys::Win32::System::Threading::{
        OpenProcess, WaitForSingleObject, PROCESS_SYNCHRONIZE,
    };
    use windows_sys::Win32::UI::Shell::{
        IsUserAnAdmin, ShellExecuteExW, SEE_MASK_NOASYNC, SHELLEXECUTEINFOW,
    };
    use windows_sys::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;

    fn wide(text: &std::ffi::OsStr) -> Vec<u16> {
        text.encode_wide().chain([0]).collect()
    }

    pub fn is_admin() -> bool {
        // SAFETY: no arguments, no side effects.
        unsafe { IsUserAnAdmin() != 0 }
    }

    pub fn uptime_ms() -> u64 {
        // SAFETY: no arguments, no side effects.
        unsafe { windows_sys::Win32::System::SystemInformation::GetTickCount64() }
    }

    pub fn restart(resume: &Resume) -> crate::Result<bool> {
        let exe = std::env::current_exe()
            .map_err(|e| format!("This app could not find its own file. {e}"))?;
        let (verb, exe, args) = (
            wide("runas".as_ref()),
            wide(exe.as_os_str()),
            wide(resume.to_command_line().as_ref()),
        );
        // SAFETY: the struct is plain data and the strings outlive the call, which waits for the answer.
        unsafe {
            let mut info: SHELLEXECUTEINFOW = zeroed();
            info.cbSize = size_of::<SHELLEXECUTEINFOW>() as u32;
            info.fMask = SEE_MASK_NOASYNC;
            info.lpVerb = verb.as_ptr();
            info.lpFile = exe.as_ptr();
            info.lpParameters = args.as_ptr();
            info.nShow = SW_SHOWNORMAL;
            info.hwnd = null_mut();
            if ShellExecuteExW(&mut info) != 0 {
                return Ok(true);
            }
            match GetLastError() {
                ERROR_CANCELLED => Ok(false),
                code => Err(format!(
                    "Windows could not restart the app as administrator (error {code})."
                )),
            }
        }
    }

    pub fn wait_for(pid: u32) -> bool {
        // SAFETY: the handle is checked and closed.
        unsafe {
            let process = OpenProcess(PROCESS_SYNCHRONIZE, 0, pid);
            if process.is_null() {
                return true;
            }
            let result = WaitForSingleObject(process, 15_000);
            CloseHandle(process);
            result == WAIT_OBJECT_0
        }
    }
}

#[cfg(not(windows))]
mod imp {
    pub fn is_admin() -> bool {
        false
    }
    pub fn restart(_: &super::Resume) -> crate::Result<bool> {
        Err("Restarting as administrator is only possible on Windows.".into())
    }
    pub fn wait_for(_: u32) -> bool {
        true
    }
    pub fn uptime_ms() -> u64 {
        let text = std::fs::read_to_string("/proc/uptime").unwrap_or_default();
        let seconds: f64 = text
            .split(' ')
            .next()
            .and_then(|s| s.parse().ok())
            .unwrap_or(0.0);
        (seconds * 1000.0) as u64
    }
}

pub fn is_admin() -> bool {
    imp::is_admin()
}

/// Asks Windows to start this app as administrator. `Ok(false)` means the user said no.
pub fn restart(resume: &Resume) -> crate::Result<bool> {
    imp::restart(resume)
}

/// How long Windows has been running since its last restart.
pub fn uptime_ms() -> u64 {
    imp::uptime_ms()
}

/// Waits until the previous instance has gone, because both use the same webview data. False if it stayed.
pub fn wait_for(pid: u32) -> bool {
    imp::wait_for(pid)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hands_over_what_it_was_given() {
        let resume = Resume {
            draft: Some(r"C:\Users\A B\draft.json".into()),
            wait_for: Some(42),
            user: Some("A B".into()),
        };
        assert_eq!(
            resume.to_command_line(),
            r#"--resume "C:\Users\A B\draft.json" --wait-for 42 --user "A B""#
        );
        let args = [
            "app.exe",
            "--resume",
            r"C:\Users\A B\draft.json",
            "--wait-for",
            "42",
            "--user",
            "A B",
        ];
        assert_eq!(Resume::from_args(args.map(String::from)), resume);
        assert_eq!(
            Resume::from_args(["app.exe".to_string()]),
            Resume::default()
        );
    }
}
