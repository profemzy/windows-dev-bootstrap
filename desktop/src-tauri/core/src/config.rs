//! The setup file: the same shape for the CLI, for sharing, and for every run this app starts.

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct SetupConfig {
    pub schema_version: u32,
    pub profile: String,
    pub components: Vec<String>,
    pub skip: Vec<String>,
    pub include_items: Vec<String>,
    pub exclude_items: Vec<String>,
    pub dev_drive: String,
    pub projects_dir: String,
    /// `windows` or `wsl`: where command-line tools go.
    pub tools_in: String,
    pub linux_user: String,
    pub wsl_version: u8,
    pub distro_name: String,
    pub node_version: String,
    pub python_version: String,
    pub git_user_name: String,
    pub git_user_email: String,
    pub bundle_path: String,
}

impl Default for SetupConfig {
    fn default() -> Self {
        Self {
            schema_version: 1,
            profile: "dev".into(),
            components: vec![],
            skip: vec![],
            include_items: vec![],
            exclude_items: vec![],
            dev_drive: "auto".into(),
            projects_dir: String::new(),
            tools_in: "windows".into(),
            linux_user: String::new(),
            wsl_version: 2,
            distro_name: "auto".into(),
            node_version: "lts".into(),
            python_version: "3.13".into(),
            git_user_name: String::new(),
            git_user_email: String::new(),
            bundle_path: String::new(),
        }
    }
}

impl SetupConfig {
    /// JSON with everything outside ASCII escaped, so Windows PowerShell reads it right in any code page.
    pub fn to_ascii_json(&self) -> String {
        let json = serde_json::to_string_pretty(self).expect("plain data always serialises");
        let mut out = String::with_capacity(json.len());
        for c in json.chars() {
            if c.is_ascii() {
                out.push(c);
            } else {
                for unit in c.encode_utf16(&mut [0; 2]) {
                    out.push_str(&format!("\\u{unit:04x}"));
                }
            }
        }
        out
    }

    /// The last check before values reach PowerShell, WSL and other tools' command lines.
    pub fn validate(&self) -> crate::Result<()> {
        if self.schema_version != 1 {
            return Err(format!(
                "Setup files of version {} are not supported.",
                self.schema_version
            ));
        }
        let ids = [
            &self.components,
            &self.skip,
            &self.include_items,
            &self.exclude_items,
        ];
        if let Some(bad) = ids
            .into_iter()
            .flatten()
            .chain([&self.profile])
            .find(|id| !is_id(id))
        {
            return Err(format!("'{bad}' is not a valid id."));
        }
        let drive = self.dev_drive.as_bytes();
        if !matches!(self.dev_drive.as_str(), "auto" | "none")
            && !(drive.len() == 1 && drive[0].is_ascii_alphabetic())
        {
            return Err("The workspace drive must be auto, none or one letter.".into());
        }
        if !matches!(self.wsl_version, 1 | 2) {
            return Err("The WSL version must be 1 or 2.".into());
        }
        validate_place(&self.tools_in)?;
        if self.tools_in == "wsl" && self.wsl_version == 1 {
            return Err("Tools in Linux need WSL 2.".into());
        }
        if !self.linux_user.is_empty() {
            validate_linux_user(&self.linux_user)?;
        }
        validate_name("Linux distribution", &self.distro_name)?;
        validate_name("Node.js version", &self.node_version)?;
        validate_name("Python version", &self.python_version)?;
        for (label, value) in [
            ("Git name", &self.git_user_name),
            ("Git email", &self.git_user_email),
            ("projects folder", &self.projects_dir),
            ("bundle path", &self.bundle_path),
        ] {
            if value.starts_with('-') || value.contains(|c: char| c.is_control() || c == '"') {
                return Err(format!(
                    "The {label} contains characters that are not allowed."
                ));
            }
        }
        Ok(())
    }
}

/// Where tools go, as the engine's `-ToolsIn` takes it.
pub fn validate_place(value: &str) -> crate::Result<()> {
    if matches!(value, "windows" | "wsl") {
        Ok(())
    } else {
        Err("Tools can go into windows or wsl.".into())
    }
}

/// The same rule as Test-LinuxUserName in lib/Linux.ps1. It ends up as a program argument.
pub fn validate_linux_user(name: &str) -> crate::Result<()> {
    let ok = name != "root"
        && name.len() <= 32
        && name.starts_with(|c: char| c.is_ascii_lowercase() || c == '_')
        && name
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b"_-".contains(&b));
    if ok {
        Ok(())
    } else {
        Err("The Linux user name may only contain lowercase letters, digits, '-' and '_'. It cannot be root.".into())
    }
}

fn is_id(id: &str) -> bool {
    !id.is_empty()
        && !id.starts_with('-')
        && id
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
}

/// A distribution or version name, as the engine accepts it. It ends up as a program argument.
pub fn validate_name(label: &str, value: &str) -> crate::Result<()> {
    let ok = value.len() <= 64
        && value.starts_with(|c: char| c.is_ascii_alphanumeric())
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"._+-".contains(&b));
    if ok {
        Ok(())
    } else {
        Err(format!(
            "The {label} may only contain letters, digits, '.', '_', '+' and '-'."
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn missing_fields_take_defaults() {
        let config: SetupConfig = serde_json::from_str(r#"{"profile":"sre","unknown":1}"#).unwrap();
        assert_eq!(
            config,
            SetupConfig {
                profile: "sre".into(),
                ..Default::default()
            }
        );
        assert!(config.validate().is_ok());
    }

    #[test]
    fn writes_names_from_any_language_as_ascii() {
        let config = SetupConfig {
            git_user_name: "Zo\u{eb} \u{1f600}".into(),
            ..Default::default()
        };
        let json = config.to_ascii_json();
        assert!(json.is_ascii());
        assert_eq!(serde_json::from_str::<SetupConfig>(&json).unwrap(), config);
    }

    #[test]
    fn rejects_values_that_could_become_options_or_commands() {
        type Edit = fn(&mut SetupConfig);
        let bad: [Edit; 18] = [
            |c| c.schema_version = 2,
            |c| c.profile = "Dev; rm".into(),
            |c| c.include_items = vec!["--x".into()],
            |c| c.dev_drive = "DD".into(),
            |c| c.dev_drive = "".into(),
            |c| c.wsl_version = 3,
            |c| c.distro_name = "Ubuntu; calc".into(),
            |c| c.distro_name = "--unregister".into(),
            |c| c.node_version = "$(x)".into(),
            |c| c.python_version = "".into(),
            |c| c.git_user_name = "-x".into(),
            |c| c.git_user_email = "a\nb".into(),
            |c| c.projects_dir = "C:\\a\"b".into(),
            |c| c.tools_in = "WSL; calc".into(),
            |c| c.linux_user = "root".into(),
            |c| c.linux_user = "--stdin".into(),
            |c| c.linux_user = "Sam".into(),
            |c| {
                c.tools_in = "wsl".into();
                c.wsl_version = 1;
            },
        ];
        for (i, edit) in bad.iter().enumerate() {
            let mut config = SetupConfig::default();
            edit(&mut config);
            assert!(config.validate().is_err(), "case {i}");
        }
        for drive in ["auto", "none", "D", "e"] {
            assert!(SetupConfig {
                dev_drive: drive.into(),
                ..Default::default()
            }
            .validate()
            .is_ok());
        }
    }
}
