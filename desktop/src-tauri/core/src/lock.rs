//! A lock that every copy of this app on the PC sees, whoever runs it. Windows frees it if the app dies.

/// Held until dropped. Only its existence counts, so it may be dropped on any thread.
pub struct MachineLock(#[allow(dead_code)] imp::Handle);

impl MachineLock {
    /// `Ok(None)` when another holder exists.
    pub fn take(name: &str) -> std::io::Result<Option<MachineLock>> {
        Ok(imp::take(name)?.map(MachineLock))
    }
}

#[cfg(windows)]
mod imp {
    use std::io::Error;
    use std::os::windows::io::{FromRawHandle, OwnedHandle};
    use windows_sys::Win32::Foundation::{ERROR_ACCESS_DENIED, ERROR_ALREADY_EXISTS};
    use windows_sys::Win32::System::Threading::CreateMutexW;

    pub type Handle = OwnedHandle;

    pub fn take(name: &str) -> std::io::Result<Option<Handle>> {
        let name: Vec<u16> = format!(r"Global\{name}")
            .encode_utf16()
            .chain([0])
            .collect();
        // SAFETY: the name is NUL-terminated and outlives the call; the handle is checked and then owned.
        let (handle, error) = unsafe {
            let handle = CreateMutexW(std::ptr::null(), 0, name.as_ptr());
            let error = Error::last_os_error();
            if handle.is_null() {
                (None, error)
            } else {
                (Some(OwnedHandle::from_raw_handle(handle)), error)
            }
        };
        match (handle, error.raw_os_error().map(|code| code as u32)) {
            (Some(_), Some(ERROR_ALREADY_EXISTS)) => Ok(None),
            (Some(handle), _) => Ok(Some(handle)),
            // It exists, and belongs to an elevated copy or another user.
            (None, Some(ERROR_ACCESS_DENIED)) => Ok(None),
            (None, _) => Err(error),
        }
    }
}

/// A locked file, so that development and tests elsewhere behave the same way.
#[cfg(not(windows))]
mod imp {
    use std::fs::{File, TryLockError};

    pub type Handle = File;

    pub fn take(name: &str) -> std::io::Result<Option<Handle>> {
        let file = File::create(std::env::temp_dir().join(format!("{name}.lock")))?;
        match file.try_lock() {
            Ok(()) => Ok(Some(file)),
            Err(TryLockError::WouldBlock) => Ok(None),
            Err(TryLockError::Error(e)) => Err(e),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::MachineLock;

    #[test]
    fn only_one_holder_at_a_time() {
        let name = format!("windev-test-{}", std::process::id());
        let take = || MachineLock::take(&name).unwrap();
        let first = take().expect("free");
        assert!(take().is_none());
        // Runs start on one thread and end on another.
        std::thread::spawn(move || drop(first)).join().unwrap();
        // On Linux a program that another test is starting can hold a copy of the file for a moment.
        let end = std::time::Instant::now() + std::time::Duration::from_secs(2);
        while take().is_none() {
            assert!(std::time::Instant::now() < end, "free afterwards");
            std::thread::sleep(std::time::Duration::from_millis(5));
        }
        #[cfg(not(windows))]
        let _ = std::fs::remove_file(std::env::temp_dir().join(format!("{name}.lock")));
    }
}
