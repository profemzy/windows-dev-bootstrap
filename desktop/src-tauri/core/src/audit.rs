//! What is on this PC, as reported by the engine.

use serde_json::Value;
use std::path::Path;
use std::time::Duration;

use crate::process::run;
use crate::root::engine;
use crate::text::{decode_line, decode_utf8};

const TIMEOUT: Duration = Duration::from_secs(180);

pub fn audit(root: &Path) -> crate::Result<Value> {
    if cfg!(not(windows)) {
        return Err("This PC can only be checked on Windows.".into());
    }
    let output = run(
        engine(root, ["-Mode", "audit", "-Json", "-NonInteractive"]),
        TIMEOUT,
    )?;
    parse(&output.stdout).map_err(|problem| {
        let stderr: Vec<String> = output
            .stderr
            .split(|b| *b == b'\n')
            .map(decode_line)
            .filter(|l| !l.trim().is_empty())
            .collect();
        let details = stderr
            .iter()
            .take(5)
            .cloned()
            .collect::<Vec<_>>()
            .join("\n");
        if details.is_empty() {
            problem
        } else {
            format!("{problem}\n{details}")
        }
    })
}

/// Accepts exactly one JSON document of the agreed shape.
fn parse(stdout: &[u8]) -> crate::Result<Value> {
    let text = decode_utf8(stdout)?;
    if text.trim().is_empty() {
        return Err("The check of this PC returned nothing.".into());
    }
    let audit: Value = serde_json::from_str(text.trim())
        .map_err(|_| "The check of this PC returned something unexpected.".to_string())?;
    if audit["schemaVersion"] == 1 && audit["system"].is_object() && audit["items"].is_array() {
        Ok(audit)
    } else {
        Err("The check of this PC returned something unexpected.".into())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn accepts_only_an_audit() {
        assert!(parse(b"\xef\xbb\xbf{\"schemaVersion\":1,\"system\":{},\"items\":[]}\r\n").is_ok());
        for bad in [
            &b""[..],
            b"  \n",
            b"[INFO] hi\n{}",
            b"{}",
            b"{\"schemaVersion\":2,\"system\":{},\"items\":[]}",
            b"\xe9",
        ] {
            assert!(parse(bad).is_err());
        }
    }
}
