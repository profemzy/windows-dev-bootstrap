//! The key, in Windows Credential Manager. Each belongs to one origin: scheme, host and port.

use crate::Result;

/// Windows stores up to 2,560 bytes.
const MAX: usize = 2560;

pub fn check(key: &str) -> Result<String> {
    if key.len() > MAX {
        return Err("This key is too long for Windows Credential Manager.".into());
    }
    if !key.chars().all(|c| c.is_ascii_graphic()) {
        return Err("This is not a key: it has spaces or special characters.".into());
    }
    Ok(key.into())
}

fn name(origin: &str) -> String {
    format!("WackOps model key: {origin}")
}

#[cfg(windows)]
mod imp {
    use std::ptr::null_mut;

    use windows_sys::Win32::Foundation::{GetLastError, ERROR_NOT_FOUND};
    use windows_sys::Win32::Security::Credentials::{
        CredDeleteW, CredFree, CredReadW, CredWriteW, CREDENTIALW, CRED_PERSIST_LOCAL_MACHINE,
        CRED_TYPE_GENERIC,
    };

    use crate::Result;

    fn wide(text: &str) -> Vec<u16> {
        text.encode_utf16().chain([0]).collect()
    }

    fn failed(what: &str) -> String {
        // SAFETY: no arguments.
        let code = unsafe { GetLastError() };
        format!("The key could not be {what} Windows Credential Manager (error {code}).")
    }

    pub fn save(name: &str, key: &str) -> Result<()> {
        let mut target = wide(name);
        let mut user = wide("WackOps");
        let mut blob = key.as_bytes().to_vec();
        // SAFETY: the struct is plain data, and what it points to outlives the call.
        unsafe {
            let mut credential: CREDENTIALW = std::mem::zeroed();
            credential.Type = CRED_TYPE_GENERIC;
            credential.TargetName = target.as_mut_ptr();
            credential.UserName = user.as_mut_ptr();
            credential.CredentialBlob = blob.as_mut_ptr();
            credential.CredentialBlobSize = blob.len() as u32;
            // For this user on this PC. It does not roam.
            credential.Persist = CRED_PERSIST_LOCAL_MACHINE;
            if CredWriteW(&credential, 0) == 0 {
                return Err(failed("saved in"));
            }
        }
        Ok(())
    }

    pub fn load(name: &str) -> Result<Option<String>> {
        let target = wide(name);
        let mut found: *mut CREDENTIALW = null_mut();
        // SAFETY: on success Windows returns one valid struct, which is copied from and then freed.
        unsafe {
            if CredReadW(target.as_ptr(), CRED_TYPE_GENERIC, 0, &mut found) == 0 {
                return match GetLastError() {
                    ERROR_NOT_FOUND => Ok(None),
                    _ => Err(failed("read from")),
                };
            }
            let (blob, size) = (
                (*found).CredentialBlob,
                (*found).CredentialBlobSize as usize,
            );
            let bytes = if blob.is_null() {
                Vec::new()
            } else {
                std::slice::from_raw_parts(blob, size).to_vec()
            };
            CredFree(found.cast_const().cast());
            // Someone may have edited it there.
            Ok(String::from_utf8(bytes)
                .ok()
                .and_then(|key| super::check(&key).ok())
                .filter(|key| !key.is_empty()))
        }
    }

    pub fn delete(name: &str) -> Result<()> {
        let target = wide(name);
        // SAFETY: the name outlives the call.
        unsafe {
            if CredDeleteW(target.as_ptr(), CRED_TYPE_GENERIC, 0) == 0
                && GetLastError() != ERROR_NOT_FOUND
            {
                return Err(failed("deleted from"));
            }
        }
        Ok(())
    }
}

/// The app runs only on Windows. Elsewhere the tests use memory.
#[cfg(not(windows))]
mod imp {
    use std::collections::HashMap;
    use std::sync::Mutex;

    use crate::Result;

    static KEYS: Mutex<Option<HashMap<String, String>>> = Mutex::new(None);

    pub fn save(name: &str, key: &str) -> Result<()> {
        let mut keys = KEYS.lock().unwrap();
        keys.get_or_insert_default().insert(name.into(), key.into());
        Ok(())
    }
    pub fn load(name: &str) -> Result<Option<String>> {
        Ok(KEYS
            .lock()
            .unwrap()
            .as_ref()
            .and_then(|k| k.get(name).cloned()))
    }
    pub fn delete(name: &str) -> Result<()> {
        KEYS.lock().unwrap().get_or_insert_default().remove(name);
        Ok(())
    }
}

pub fn save(origin: &str, key: &str) -> Result<()> {
    imp::save(&name(origin), key)
}
pub fn load(origin: &str) -> Result<Option<String>> {
    imp::load(&name(origin))
}
pub fn delete(origin: &str) -> Result<()> {
    imp::delete(&name(origin))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// On Windows this uses the real Credential Manager.
    #[test]
    fn saves_replaces_and_deletes_a_key() {
        let origin = format!("https://test-{}.invalid", std::process::id());
        assert_eq!(load(&origin).unwrap(), None);
        save(&origin, "first").unwrap();
        save(&origin, "second").unwrap();
        assert_eq!(load(&origin).unwrap().as_deref(), Some("second"));
        assert_eq!(load("https://other.invalid").unwrap(), None);
        delete(&origin).unwrap();
        delete(&origin).unwrap();
        assert_eq!(load(&origin).unwrap(), None);
    }

    #[test]
    fn refuses_what_cannot_be_a_key() {
        assert!(check("sk-abc_123.DEF").is_ok());
        for key in ["two words", "line\nbreak", "caf\u{e9}"] {
            assert!(check(key).is_err());
        }
        assert!(check(&"a".repeat(2561)).is_err());
    }
}
