//! `~/AGENTS.md`, one set of instructions shared by every AI coding agent.

use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};

use crate::env::find_program;
use crate::files::{read_user_file, UserFile};
use crate::text::decode_utf8;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Agents {
    pub file: UserFile,
    pub agents: Vec<Agent>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Agent {
    pub name: String,
    /// The file through which the agent reads the shared instructions.
    pub path: String,
    /// The agent is installed, or has a settings folder on this PC.
    pub found: bool,
    pub linked: bool,
}

/// An entry of `config/agents/agents.json`, which the setup scripts use too.
#[derive(Debug, Deserialize)]
struct Known {
    name: String,
    commands: Vec<String>,
    folders: Vec<String>,
    file: String,
}

#[derive(Deserialize)]
struct List {
    agents: Vec<Known>,
}

pub fn path(home: &Path) -> PathBuf {
    home.join("AGENTS.md")
}

pub fn overview(home: &Path, root: &Path) -> crate::Result<Agents> {
    let list = root.join("config").join("agents").join("agents.json");
    let bytes =
        fs::read(&list).map_err(|e| format!("{} could not be read. {e}", list.display()))?;
    let known: List = serde_json::from_str(&decode_utf8(&bytes)?)
        .map_err(|e| format!("{} is not valid. {e}", list.display()))?;
    let agents = known
        .agents
        .into_iter()
        .map(|agent| {
            let file = under(home, &agent.file);
            Agent {
                found: agent.folders.iter().any(|f| under(home, f).is_dir())
                    || agent.commands.iter().any(|c| find_program(c).is_some()),
                linked: is_linked(&file, home),
                path: file.display().to_string(),
                name: agent.name,
            }
        })
        .collect();
    Ok(Agents {
        file: read_user_file(&path(home)),
        agents,
    })
}

fn under(home: &Path, path: &str) -> PathBuf {
    path.split('/')
        .fold(home.to_path_buf(), |path, part| path.join(part))
}

/// The file points to the shared one: it names it, links to it, or is a copy of it.
fn is_linked(file: &Path, home: &Path) -> bool {
    let Ok(text) = fs::read_to_string(file) else {
        return false;
    };
    let shared = path(home);
    text.contains("AGENTS.md")
        || fs::canonicalize(file)
            .ok()
            .is_some_and(|f| fs::canonicalize(&shared).ok() == Some(f))
        || (!text.trim().is_empty() && fs::read_to_string(shared).is_ok_and(|s| s == text))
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
        fs::create_dir_all(home.join(".copilot")).unwrap();
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../..");
        let agents = overview(&home, &root).unwrap().agents;
        let linked = |name: &str| {
            let agent = agents.iter().find(|a| a.name == name).unwrap();
            assert!(agent.found, "{name}");
            agent.linked
        };
        assert!(linked("Claude Code"));
        assert!(linked("Codex CLI"));
        assert!(!linked("Gemini CLI"));
        assert!(!linked("GitHub Copilot CLI"));
        assert!(!agents.iter().find(|a| a.name == "Crush").unwrap().linked);
        assert!(overview(&home, &home).is_err());
    }
}
