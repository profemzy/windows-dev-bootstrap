//! What is on this PC, as reported by the engine.

use serde::Deserialize;
use serde_json::Value;
use std::path::Path;
use std::time::Duration;

use crate::config::{validate_name, validate_place};
use crate::process::run;
use crate::root::engine;
use crate::text::{decode_line, decode_utf8};

/// Looking into Linux can mean starting it first, and one check there may be slow.
const TIMEOUT: Duration = Duration::from_secs(300);

/// What the check depends on. Without `toolsIn: "wsl"` the engine never starts Linux for it.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Target {
    pub tools_in: String,
    pub distro_name: String,
}

impl Target {
    fn args(&self) -> crate::Result<Vec<&str>> {
        validate_place(&self.tools_in)?;
        validate_name("Linux distribution", &self.distro_name)?;
        let mut args = vec!["-Mode", "audit", "-Json", "-NonInteractive"];
        // Scripts of an older version, which the user may have chosen, do not know -ToolsIn.
        if self.tools_in == "wsl" {
            args.extend(["-ToolsIn", "wsl", "-DistroName", &self.distro_name]);
        }
        Ok(args)
    }
}

pub fn audit(root: &Path, target: &Target) -> crate::Result<Value> {
    let args = target.args()?;
    if cfg!(not(windows)) {
        return Err("This PC can only be checked on Windows.".into());
    }
    let output = run(engine(root, args), TIMEOUT)?;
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
    fn only_looks_into_linux_when_asked() {
        let target = |tools_in: &str, distro_name: &str| Target {
            tools_in: tools_in.into(),
            distro_name: distro_name.into(),
        };
        let args = |t: Target| t.args().map(|a| a.join(" "));
        assert_eq!(
            args(target("windows", "auto")).unwrap(),
            "-Mode audit -Json -NonInteractive"
        );
        assert!(args(target("wsl", "work"))
            .unwrap()
            .ends_with("-ToolsIn wsl -DistroName work"));
        assert!(args(target("both", "auto")).is_err());
        assert!(args(target("wsl", "-Mode")).is_err());
    }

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
