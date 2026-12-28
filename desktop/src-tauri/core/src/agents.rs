//! `~/AGENTS.md`, one set of instructions shared by every AI coding agent.

use serde::Serialize;
use std::fs;
use std::path::{Path, PathBuf};

use crate::files::{read_user_file, UserFile};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Agents {
    pub file: UserFile,
    pub agents: Vec<Agent>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Agent {
    pub name: &'static str,
    /// The file through which the agent reads the shared instructions.
    pub path: String,
    /// The agent has a settings folder on this PC.
    pub found: bool,
    pub linked: bool,
}

pub fn path(home: &Path) -> PathBuf {
    home.join("AGENTS.md")
}

pub fn overview(home: &Path) -> Agents {
    let known = [
        ("Claude Code", ".claude", &["CLAUDE.md"][..]),
        ("Codex", ".codex", &["AGENTS.md"]),
        ("Gemini CLI", ".gemini", &["GEMINI.md", "settings.json"]),
        (
            "OpenCode",
            ".config/opencode",
            &["AGENTS.md", "opencode.json"],
        ),
        (
            "GitHub Copilot CLI",
            ".copilot",
            &["copilot-instructions.md"],
        ),
    ];
    let agents = known
        .into_iter()
        .map(|(name, dir, files)| {
            let dir = dir
                .split('/')
                .fold(home.to_path_buf(), |path, part| path.join(part));
            let linked = files
                .iter()
                .map(|f| dir.join(f))
                .find(|f| is_linked(f, home));
            Agent {
                name,
                found: dir.is_dir(),
                linked: linked.is_some(),
                path: linked
                    .unwrap_or_else(|| dir.join(files[0]))
                    .display()
                    .to_string(),
            }
        })
        .collect();
    Agents {
        file: read_user_file(&path(home)),
        agents,
    }
}

/// The file points to the shared one: it names it, links to it, or is a copy of it.
fn is_linked(file: &Path, home: &Path) -> bool {
    let Ok(text) = fs::read_to_string(file) else {
        return false;
    };
    if file.file_name().is_some_and(|n| n == "AGENTS.md") {
        let shared = path(home);
        return text.contains("AGENTS.md")
            || fs::canonicalize(file)
                .ok()
                .is_some_and(|f| fs::canonicalize(&shared).ok() == Some(f))
            || (!text.trim().is_empty() && fs::read_to_string(shared).is_ok_and(|s| s == text));
    }
    text.contains("AGENTS.md")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reports_links_and_missing_agents() {
        let home = crate::files::temp_dir("agents");
        fs::write(path(&home), "shared\n").unwrap();
        for dir in [".claude", ".codex", ".gemini"] {
            fs::create_dir_all(home.join(dir)).unwrap();
        }
        fs::write(home.join(".claude/CLAUDE.md"), "@~/AGENTS.md\n").unwrap();
        fs::write(home.join(".codex/AGENTS.md"), "shared\n").unwrap();
        fs::write(home.join(".gemini/GEMINI.md"), "own rules\n").unwrap();
        let found: Vec<_> = overview(&home)
            .agents
            .iter()
            .map(|a| (a.name, a.found, a.linked))
            .collect();
        assert_eq!(
            found[..3],
            [
                ("Claude Code", true, true),
                ("Codex", true, true),
                ("Gemini CLI", true, false)
            ]
        );
        assert_eq!(found[3], ("OpenCode", false, false));
    }
}
