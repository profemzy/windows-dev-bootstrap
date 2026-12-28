//! Docker contexts: which engine the `docker` command talks to.

use serde::Serialize;
use serde_json::Value;
use std::time::Duration;

use crate::config::validate_name;
use crate::env::find_program;
use crate::process::{command, run};

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DockerContext {
    pub name: String,
    pub description: String,
    pub endpoint: String,
    pub current: bool,
}

/// `None` when the Docker command is not installed.
pub fn list() -> crate::Result<Option<Vec<DockerContext>>> {
    if find_program("docker").is_none() {
        return Ok(None);
    }
    docker(&["context", "ls", "--format", "{{json .}}"]).map(|out| Some(parse(&out)))
}

pub fn create(name: &str, host: &str, description: &str, activate: bool) -> crate::Result<()> {
    validate_name("context name", name)?;
    let endpoint = format!("host={}", ssh_endpoint(host)?);
    let description = description.trim();
    let mut args = vec!["context", "create", name, "--docker", &endpoint];
    if !description.is_empty() {
        args.extend(["--description", description]);
    }
    docker(&args)?;
    if activate {
        docker(&["context", "use", name])
            .map_err(|e| format!("The context was created but is not in use. {e}"))?;
    }
    Ok(())
}

pub fn activate(name: &str) -> crate::Result<()> {
    validate_name("context name", name)?;
    docker(&["context", "use", name]).map(drop)
}

pub fn remove(name: &str) -> crate::Result<()> {
    validate_name("context name", name)?;
    docker(&["context", "rm", name]).map(drop)
}

fn docker(args: &[&str]) -> crate::Result<String> {
    let program = find_program("docker").ok_or("The Docker command is not installed.")?;
    let mut cmd = command(program);
    cmd.args(args);
    let out = run(cmd, Duration::from_secs(20))?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).into_owned())
    } else {
        let error = String::from_utf8_lossy(&out.stderr).trim().to_string();
        Err(if error.is_empty() {
            "Docker reported an error without details.".into()
        } else {
            error
        })
    }
}

/// Docker prints one JSON object per line, or a single array in newer versions.
fn parse(text: &str) -> Vec<DockerContext> {
    let values = serde_json::from_str::<Vec<Value>>(text).unwrap_or_else(|_| {
        text.lines()
            .filter_map(|line| serde_json::from_str(line).ok())
            .collect()
    });
    let text = |v: &Value, key: &str| v[key].as_str().unwrap_or_default().to_string();
    values
        .iter()
        .map(|v| DockerContext {
            name: text(v, "Name"),
            description: text(v, "Description"),
            endpoint: text(v, "DockerEndpoint"),
            current: v["Current"].as_bool().unwrap_or(false),
        })
        .collect()
}

/// `user@host`, `host:port` or the same with `ssh://`.
fn ssh_endpoint(raw: &str) -> crate::Result<String> {
    let target = raw.trim();
    let target = target.strip_prefix("ssh://").unwrap_or(target);
    let ok = target.starts_with(|c: char| c.is_ascii_alphanumeric() || c == '[' || c == '_')
        && target
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"._-@:[]".contains(&b))
        && target.matches('@').count() <= 1
        && !target.ends_with('@')
        && !target.contains("@-");
    if ok {
        Ok(format!("ssh://{target}"))
    } else {
        Err("Enter the server as user@host or user@host:port.".into())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn checks_ssh_targets() {
        for (raw, endpoint) in [
            ("ops@build.example.com", "ssh://ops@build.example.com"),
            (" ssh://ops@10.0.0.5:2222 ", "ssh://ops@10.0.0.5:2222"),
            ("host", "ssh://host"),
        ] {
            assert_eq!(ssh_endpoint(raw).unwrap(), endpoint);
        }
        for bad in [
            "",
            "ops@",
            "ops@-oProxyCommand=x",
            "-oProxyCommand=x",
            "a b",
            "a;b",
            "a@b@c",
            "tcp://h",
            "h/path",
        ] {
            assert!(ssh_endpoint(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn reads_both_list_formats() {
        let one = r#"{"Name":"default","Description":"","DockerEndpoint":"npipe:////./pipe/docker_engine","Current":true}"#;
        assert_eq!(parse(&format!("{one}\n{one}\n")).len(), 2);
        let list = parse(&format!("[{one}]"));
        assert!(list.len() == 1 && list[0].current);
        assert!(parse("").is_empty());
    }
}
