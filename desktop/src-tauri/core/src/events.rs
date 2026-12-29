//! The engine's event protocol, as described in docs/ARCHITECTURE.md.

use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::BTreeMap;

const MARKER: &str = "@@WINDEV_";

/// Where an item lives. An older engine does not say, and then it is Windows.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Side {
    #[default]
    Windows,
    Wsl,
}

/// The same item can be on both sides, so `id` and `side` together identify it.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ItemRef {
    pub id: String,
    pub component: String,
    #[serde(default)]
    pub side: Side,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Summary {
    pub exit_code: i32,
    pub reboot_required: bool,
    pub counts: BTreeMap<String, u32>,
    pub report_path: Option<String>,
    pub log_path: Option<String>,
    pub backup_dir: Option<String>,
}

/// What the UI receives, in order. Everything about a run is derived from these.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
pub enum RunEvent {
    Started {
        mode: String,
        dry_run: bool,
        started_at: i64,
    },
    Plan {
        components: Vec<String>,
        items: Vec<ItemRef>,
        mode: String,
        dry_run: bool,
    },
    StepStart {
        id: String,
        name: String,
        index: u32,
        total: u32,
    },
    StepDone {
        id: String,
        status: String,
        message: Option<String>,
    },
    ItemStart {
        id: String,
        component: String,
        side: Side,
    },
    ItemDone {
        id: String,
        component: String,
        side: Side,
        status: String,
        message: Option<String>,
    },
    Prompt {
        prompt_id: String,
        prompt: String,
        default_yes: bool,
    },
    PromptAnswered {
        prompt_id: String,
        accepted: bool,
    },
    Summary(Summary),
    Log {
        level: Level,
        text: String,
    },
    Finished {
        exit_code: Option<i32>,
        cancelled: bool,
        duration_ms: u64,
    },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Level {
    Info,
    Success,
    Warn,
    Error,
    Dryrun,
    Plain,
}

pub fn log(text: String) -> RunEvent {
    let trimmed = text.trim_start();
    let level = [
        ("[ERROR]", Level::Error),
        ("[WARN]", Level::Warn),
        ("[OK]", Level::Success),
        ("[DRY-RUN]", Level::Dryrun),
        ("[INFO]", Level::Info),
    ]
    .into_iter()
    .find(|(prefix, _)| trimmed.starts_with(prefix))
    .map_or(Level::Plain, |(_, level)| level);
    RunEvent::Log { level, text }
}

/// Reads one stdout line. A marker line that cannot be understood is shown as log text rather than lost.
pub fn parse_line(line: String) -> RunEvent {
    match line
        .strip_prefix(MARKER)
        .and_then(|rest| rest.split_once("@@"))
    {
        Some((kind, json)) => match parse_event(kind, json) {
            Some(event) => event,
            None => RunEvent::Log {
                level: Level::Warn,
                text: line,
            },
        },
        None => log(line),
    }
}

fn parse_event(kind: &str, json: &str) -> Option<RunEvent> {
    let v: Value = serde_json::from_str(json).ok()?;
    let text = |key: &str| v[key].as_str().map(str::to_string);
    let number = |key: &str| {
        v[key]
            .as_u64()
            .and_then(|n| u32::try_from(n).ok())
            .unwrap_or(0)
    };
    let flag = |key: &str| v[key].as_bool().unwrap_or(false);
    let side = || match v["side"].as_str() {
        Some("wsl") => Side::Wsl,
        _ => Side::Windows,
    };
    let message = || text("message").filter(|m| !m.is_empty());

    Some(match kind {
        "PLAN" => RunEvent::Plan {
            components: serde_json::from_value(v["components"].clone()).ok()?,
            items: serde_json::from_value(v["items"].clone()).ok()?,
            mode: text("mode").unwrap_or_default(),
            dry_run: flag("dryRun"),
        },
        "STEP_START" => {
            let id = text("id")?;
            RunEvent::StepStart {
                name: text("name").unwrap_or_else(|| id.clone()),
                id,
                index: number("index"),
                total: number("total"),
            }
        }
        "STEP_DONE" => RunEvent::StepDone {
            id: text("id")?,
            status: text("status")?,
            message: message(),
        },
        "ITEM_START" => RunEvent::ItemStart {
            id: text("id")?,
            component: text("component").unwrap_or_default(),
            side: side(),
        },
        "ITEM_DONE" => RunEvent::ItemDone {
            id: text("id")?,
            component: text("component").unwrap_or_default(),
            side: side(),
            status: text("status")?,
            message: message(),
        },
        "PROMPT" => RunEvent::Prompt {
            prompt_id: match &v["promptId"] {
                Value::String(s) if is_prompt_id(s) => s.clone(),
                Value::Number(n) => n.to_string(),
                _ => return None,
            },
            prompt: text("prompt")?,
            default_yes: flag("defaultYes"),
        },
        "SUMMARY" => RunEvent::Summary(serde_json::from_value(v).ok()?),
        _ => return None,
    })
}

fn is_prompt_id(id: &str) -> bool {
    !id.is_empty() && !id.contains(char::is_whitespace)
}

/// The line that answers a prompt.
pub fn prompt_reply(prompt_id: &str, accepted: bool) -> String {
    format!("{prompt_id} {}\n", if accepted { 'y' } else { 'n' })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(line: &str) -> RunEvent {
        parse_line(line.to_string())
    }

    #[test]
    fn parses_every_event() {
        assert_eq!(
            parse(
                r#"@@WINDEV_PLAN@@{"components":["windows"],"items":[{"id":"git","component":"windows"}],"mode":"install","dryRun":true}"#
            ),
            RunEvent::Plan {
                components: vec!["windows".into()],
                items: vec![ItemRef {
                    id: "git".into(),
                    component: "windows".into(),
                    side: Side::Windows
                }],
                mode: "install".into(),
                dry_run: true
            }
        );
        assert_eq!(
            parse(r#"@@WINDEV_STEP_START@@{"id":"windows","name":"Windows","index":1,"total":3}"#),
            RunEvent::StepStart {
                id: "windows".into(),
                name: "Windows".into(),
                index: 1,
                total: 3
            }
        );
        assert_eq!(
            parse(r#"@@WINDEV_STEP_DONE@@{"id":"windows","status":"failed","message":"boom"}"#),
            RunEvent::StepDone {
                id: "windows".into(),
                status: "failed".into(),
                message: Some("boom".into())
            }
        );
        assert_eq!(
            parse(r#"@@WINDEV_ITEM_START@@{"id":"git","component":"windows"}"#),
            RunEvent::ItemStart {
                id: "git".into(),
                component: "windows".into(),
                side: Side::Windows
            }
        );
        assert_eq!(
            parse(
                r#"@@WINDEV_ITEM_DONE@@{"id":"git","component":"windows","side":"wsl","status":"installed","message":null}"#
            ),
            RunEvent::ItemDone {
                id: "git".into(),
                component: "windows".into(),
                side: Side::Wsl,
                status: "installed".into(),
                message: None
            }
        );
        assert_eq!(
            parse(r#"@@WINDEV_PROMPT@@{"promptId":"p1","prompt":"Go on?","defaultYes":true}"#),
            RunEvent::Prompt {
                prompt_id: "p1".into(),
                prompt: "Go on?".into(),
                default_yes: true
            }
        );
        let summary = parse(
            r#"@@WINDEV_SUMMARY@@{"exitCode":3010,"rebootRequired":true,"counts":{"installed":2},"reportPath":"C:\\r.json","logPath":null,"backupDir":null}"#,
        );
        assert!(
            matches!(summary, RunEvent::Summary(s) if s.exit_code == 3010
            && s.reboot_required
            && s.counts["installed"] == 2
            && s.report_path.as_deref() == Some("C:\\r.json"))
        );
    }

    #[test]
    fn shows_what_it_cannot_parse() {
        for line in [
            "@@WINDEV_PLAN@@{broken",
            "@@WINDEV_FUTURE@@{}",
            r#"@@WINDEV_PROMPT@@{"promptId":"a b","prompt":"x"}"#,
        ] {
            assert_eq!(
                parse(line),
                RunEvent::Log {
                    level: Level::Warn,
                    text: line.into()
                }
            );
        }
        assert_eq!(
            parse("say @@WINDEV_PLAN@@{}"),
            RunEvent::Log {
                level: Level::Plain,
                text: "say @@WINDEV_PLAN@@{}".into()
            }
        );
    }

    #[test]
    fn classifies_log_lines() {
        for (line, level) in [
            ("[OK]      Installed Zed", Level::Success),
            ("[INFO]    Checking", Level::Info),
            ("  [WARN]  Restart", Level::Warn),
            ("[ERROR]   Failed", Level::Error),
            ("[DRY-RUN] Would create", Level::Dryrun),
            ("Plain", Level::Plain),
        ] {
            assert_eq!(
                parse(line),
                RunEvent::Log {
                    level,
                    text: line.into()
                }
            );
        }
    }

    #[test]
    fn replies_name_the_prompt() {
        assert_eq!(prompt_reply("p7", true), "p7 y\n");
        assert_eq!(prompt_reply("p7", false), "p7 n\n");
    }

    #[test]
    fn tells_the_two_sides_apart() {
        let plan = parse(
            r#"@@WINDEV_PLAN@@{"components":["windows","linux"],"items":[{"id":"git","component":"windows","side":"windows"},{"id":"git","component":"windows","side":"wsl"}],"mode":"install","dryRun":false}"#,
        );
        assert!(matches!(&plan, RunEvent::Plan { items, .. }
            if items[0].side == Side::Windows && items[1].side == Side::Wsl));
        assert_eq!(
            serde_json::to_value(&plan).unwrap()["items"][1]["side"],
            "wsl"
        );
    }

    #[test]
    fn events_serialise_for_the_ui() {
        let json = serde_json::to_value(RunEvent::Prompt {
            prompt_id: "p".into(),
            prompt: "q".into(),
            default_yes: false,
        })
        .unwrap();
        assert_eq!(
            json,
            serde_json::json!({"type":"prompt","promptId":"p","prompt":"q","defaultYes":false})
        );
        let json = serde_json::to_value(RunEvent::Summary(Summary::default())).unwrap();
        assert_eq!(json["type"], "summary");
        assert_eq!(json["rebootRequired"], false);
    }
}
