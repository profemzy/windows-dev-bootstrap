use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DriveInfo {
    pub letter: String,
    pub label: String,
    pub file_system: String,
    pub size_gb: f64,
    pub free_gb: f64,
    pub is_refs: bool,
    pub is_dev_drive: bool,
    pub is_trusted: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WslDistroInfo {
    pub name: String,
    pub state: String,
    pub version: u8,
    pub is_default: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ToolStatus {
    pub id: String,
    pub command: String,
    pub component_id: String,
    pub installed: bool,
    pub path: Option<String>,
    pub version: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SkillInfo {
    pub name: String,
    pub path: String,
    pub has_skill_md: bool,
    pub linked_in_claude: bool,
    pub claude_link_valid: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AgentsOverview {
    pub agents_md_path: String,
    pub agents_md_exists: bool,
    pub agents_md_content: String,
    pub claude_wrapper_ok: bool,
    pub gemini_wrapper_ok: bool,
    pub opencode_wrapper_ok: bool,
    pub claude_settings_exists: bool,
    pub claude_example_exists: bool,
    pub skills_dir: String,
    pub skills: Vec<SkillInfo>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SystemAudit {
    pub is_windows: bool,
    pub os_name: String,
    pub os_version: String,
    pub hostname: String,
    pub username: String,
    pub is_admin: bool,
    pub powershell_path: Option<String>,
    pub powershell_version: Option<String>,
    pub winget_available: bool,
    pub winget_version: Option<String>,
    pub developer_mode: bool,
    pub long_paths_enabled: bool,
    pub ssh_agent_running: bool,
    pub dev_drive_root_env: Option<String>,
    pub drives: Vec<DriveInfo>,
    pub wsl_available: bool,
    pub wsl_distros: Vec<WslDistroInfo>,
    pub tools: Vec<ToolStatus>,
    pub agents_md_exists: bool,
    pub skills_count: usize,
    pub bootstrap_root: Option<String>,
    pub audited_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BootstrapRunConfig {
    pub profile: String,
    pub components: Vec<String>,
    pub skip: Vec<String>,
    pub dev_drive: String,
    pub bundle_path: String,
    pub wsl_version: u8,
    pub distro_name: String,
    pub node_version: String,
    pub python_version: String,
    pub skip_vc_build_tools: bool,
    pub dry_run: bool,
    pub non_interactive: bool,
    pub script_root_override: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LogEvent {
    pub timestamp: String,
    pub level: String,
    pub line: String,
    pub step_id: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StepEvent {
    pub step_id: String,
    pub name: String,
    pub status: String,
    pub message: Option<String>,
    pub dry_run: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PromptEvent {
    pub prompt: String,
    pub default_yes: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RunFinishedEvent {
    pub success: bool,
    pub exit_code: i32,
    pub cancelled: bool,
    pub dry_run: bool,
    pub duration_ms: u128,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WslConfigPayload {
    pub path: String,
    pub exists: bool,
    pub content: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DockerContextInfo {
    pub name: String,
    pub description: String,
    pub endpoint: String,
    pub current: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CommandResult {
    pub ok: bool,
    pub stdout: String,
    pub stderr: String,
    pub exit_code: i32,
}
