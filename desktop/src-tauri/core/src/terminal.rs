//! Opening a terminal for steps that need the user, such as signing in.
//!
//! The UI names an action. The command itself comes from the catalog or from this file.

use base64::Engine;
use serde::Deserialize;
use serde_json::Value;
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::process::Command;

use crate::config::{validate_linux_user, validate_name};
use crate::env::find_program;

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(
    tag = "kind",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
pub enum Action {
    /// An item's `auth` command. `values` fill placeholders such as `<server>`.
    SignIn {
        item_id: String,
        #[serde(default)]
        values: BTreeMap<String, String>,
        /// The distribution that has the tool. Without one, it is on Windows.
        #[serde(default)]
        distro: Option<String>,
    },
    CreateSshKey {
        comment: String,
    },
    OpenDistro {
        name: String,
    },
    /// `passwd` asks for the password itself, so this app never sees it.
    SetLinuxPassword {
        distro: String,
        user: String,
    },
}

/// The command an action stands for.
pub fn resolve(action: &Action, catalog: &Value) -> crate::Result<String> {
    match action {
        Action::SignIn {
            item_id,
            values,
            distro,
        } => {
            let command = catalog["items"]
                .as_array()
                .and_then(|items| items.iter().find(|i| i["id"] == item_id.as_str()))
                .and_then(|item| item["auth"]["command"].as_str())
                .ok_or("This tool has no sign-in step.")?;
            let command = fill(command, values)?;
            match distro {
                Some(distro) => in_linux(distro, &command),
                None => Ok(command),
            }
        }
        Action::CreateSshKey { comment } => {
            let ok = !comment.is_empty()
                && comment.len() <= 254
                && comment.starts_with(|c: char| c.is_ascii_alphanumeric())
                && comment
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"@._+-".contains(&b));
            if !ok {
                return Err("Enter an email address or a short name without spaces.".into());
            }
            Ok(format!("ssh-keygen -t ed25519 -C {comment}"))
        }
        Action::OpenDistro { name } => {
            validate_name("Linux distribution", name)?;
            // Quoted, because PowerShell 7.6 and later turn a bare ~ into the Windows user folder.
            Ok(format!("wsl.exe --distribution {name} --cd '~'"))
        }
        Action::SetLinuxPassword { distro, user } => {
            validate_name("Linux distribution", distro)?;
            validate_linux_user(user)?;
            Ok(format!(
                "wsl.exe --distribution {distro} --user root --exec passwd {user}"
            ))
        }
    }
}

/// Through a login shell that reads `.bashrc`, because tools in Linux are put on the PATH there.
fn in_linux(distro: &str, command: &str) -> crate::Result<String> {
    validate_name("Linux distribution", distro)?;
    // The command is one argument that passes through two shells, so it must not end its own quotes.
    if command.contains(['\'', '"', '\\', '$', '`']) {
        return Err("This sign-in step is not set up correctly.".into());
    }
    Ok(format!(
        "wsl.exe --distribution {distro} --cd '~' --exec bash -lic '{command}'"
    ))
}

fn fill(command: &str, values: &BTreeMap<String, String>) -> crate::Result<String> {
    let mut out = String::new();
    let mut rest = command;
    while let Some((before, after)) = rest.split_once('<') {
        let (name, tail) = after
            .split_once('>')
            .ok_or("This sign-in step is not set up correctly.")?;
        let value = values.get(name).map(|v| v.trim()).unwrap_or_default();
        let ok = value.starts_with(|c: char| c.is_ascii_alphanumeric())
            && value
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"._:/-".contains(&b));
        if !ok {
            return Err(format!("Enter a valid {name}."));
        }
        out.push_str(before);
        out.push_str(value);
        rest = tail;
    }
    out.push_str(rest);
    Ok(out)
}

/// Shows the command, then runs it with the current PATH: an open Windows Terminal keeps its old one.
fn script(command: &str) -> String {
    format!(
        "$env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')\n\
         Write-Host '> {}' -ForegroundColor Cyan\n{command}",
        command.replace('\'', "''")
    )
}

/// Encoded, because Windows Terminal would treat a `;` as the start of another tab.
fn encode(script: &str) -> String {
    let bytes: Vec<u8> = script.encode_utf16().flat_map(u16::to_le_bytes).collect();
    base64::engine::general_purpose::STANDARD.encode(bytes)
}

fn shell_args(command: &str) -> [String; 6] {
    [
        "-NoLogo".into(),
        "-NoExit".into(),
        // For this window only. Windows PowerShell blocks every script by default, and tools from npm start with one.
        "-ExecutionPolicy".into(),
        "RemoteSigned".into(),
        "-EncodedCommand".into(),
        encode(&script(command)),
    ]
}

pub fn open(command: &str) -> crate::Result<()> {
    if cfg!(not(windows)) {
        return Err(format!("Run this in a terminal: {command}"));
    }
    // Inherited from whatever started the app, and wrong for a new window: "dumb" turns colours and prompts off.
    let prepare = |cmd: &mut Command| {
        crate::env::refresh(cmd);
        cmd.env_remove("TERM");
    };
    let shell: PathBuf = find_program("pwsh").unwrap_or_else(crate::root::powershell);
    let args = shell_args(command);

    if let Some(terminal) = find_program("wt") {
        let mut cmd = Command::new(terminal);
        prepare(&mut cmd);
        if cmd.arg("new-tab").arg(&shell).args(&args).spawn().is_ok() {
            return Ok(());
        }
    }
    let mut cmd = Command::new(&shell);
    prepare(&mut cmd);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(windows_sys::Win32::System::Threading::CREATE_NEW_CONSOLE);
    }
    cmd.args(&args)
        .spawn()
        .map(drop)
        .map_err(|e| format!("A terminal could not be opened. {e}"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn sign_in(id: &str, values: &[(&str, &str)]) -> crate::Result<String> {
        let catalog = json!({"items":[
            {"id":"gh","auth":{"command":"gh auth login"}},
            {"id":"argocd","auth":{"command":"argocd login <server>"}},
            {"id":"git","auth":null}
        ]});
        let values = values
            .iter()
            .map(|(k, v)| (k.to_string(), v.to_string()))
            .collect();
        resolve(
            &Action::SignIn {
                item_id: id.into(),
                values,
                distro: None,
            },
            &catalog,
        )
    }

    #[test]
    fn sign_in_commands_come_from_the_catalog() {
        assert_eq!(sign_in("gh", &[]).unwrap(), "gh auth login");
        assert_eq!(
            sign_in("argocd", &[("server", "cd.example.com:443")]).unwrap(),
            "argocd login cd.example.com:443"
        );
        for (id, value) in [
            ("git", ""),
            ("calc.exe", ""),
            ("argocd", ""),
            ("argocd", "x; calc"),
            ("argocd", "--insecure"),
            ("argocd", "$(x)"),
        ] {
            assert!(sign_in(id, &[("server", value)]).is_err(), "{id} {value}");
        }
    }

    #[test]
    fn signs_in_where_the_tool_is() {
        let run = |distro: &str, command: &str| {
            resolve(
                &Action::SignIn {
                    item_id: "x".into(),
                    values: BTreeMap::from([("server".into(), "cd.example.com".into())]),
                    distro: Some(distro.into()),
                },
                &json!({"items":[{"id":"x","auth":{"command":command}}]}),
            )
        };
        assert_eq!(
            run("work", "argocd login <server>").unwrap(),
            "wsl.exe --distribution work --cd '~' --exec bash -lic 'argocd login cd.example.com'"
        );
        assert!(run("work --user root", "gh auth login").is_err());
        assert!(run("work", "gh 'x'").is_err());
    }

    #[test]
    fn sets_a_password_only_for_a_normal_user() {
        let run = |distro: &str, user: &str| {
            resolve(
                &Action::SetLinuxPassword {
                    distro: distro.into(),
                    user: user.into(),
                },
                &json!({}),
            )
        };
        assert_eq!(
            run("work", "sam").unwrap(),
            "wsl.exe --distribution work --user root --exec passwd sam"
        );
        for (distro, user) in [("work", "root"), ("work", "--delete"), ("a b", "sam")] {
            assert!(run(distro, user).is_err(), "{distro} {user}");
        }
    }

    #[test]
    fn other_actions_check_their_values() {
        let run = |action| resolve(&action, &json!({}));
        assert_eq!(
            run(Action::CreateSshKey {
                comment: "me@x.com".into()
            })
            .unwrap(),
            "ssh-keygen -t ed25519 -C me@x.com"
        );
        assert_eq!(
            run(Action::OpenDistro {
                name: "Ubuntu-24.04".into()
            })
            .unwrap(),
            "wsl.exe --distribution Ubuntu-24.04 --cd '~'"
        );
        assert!(run(Action::CreateSshKey {
            comment: "a; b".into()
        })
        .is_err());
        assert!(run(Action::CreateSshKey {
            comment: "-f".into()
        })
        .is_err());
        assert!(run(Action::OpenDistro {
            name: "x --exec calc".into()
        })
        .is_err());
    }

    #[test]
    fn free_text_is_not_an_action() {
        assert!(serde_json::from_value::<Action>(json!({"kind":"run","command":"calc"})).is_err());
        assert!(serde_json::from_value::<Action>(json!({"kind":"signIn","itemId":"gh"})).is_ok());
    }

    #[test]
    fn encoded_commands_hide_separators() {
        let encoded = encode(&script("gh auth login"));
        assert!(!encoded.contains(';'));
        assert_eq!(encode("a"), "YQA=");
        let args = shell_args("gh auth login").join(" ");
        assert!(
            args.contains("-ExecutionPolicy RemoteSigned -EncodedCommand") && !args.contains(';')
        );
    }
}
