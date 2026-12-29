//! Runs the real Install-All.ps1 as the app does, but only as a dry run.
//! On Windows this uses Windows PowerShell. Elsewhere it needs `pwsh` and is skipped without it.

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use wackops_core::config::SetupConfig;
use wackops_core::events::RunEvent;
use wackops_core::root;
use wackops_core::runner::{Mode, RunOptions, Runner};

fn repository() -> Option<PathBuf> {
    let available = cfg!(windows) || wackops_core::env::find_program("pwsh").is_some();
    available.then(|| {
        Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../..")
            .canonicalize()
            .unwrap()
    })
}

fn dry_run(root: &Path, config: &SetupConfig) -> Vec<RunEvent> {
    let runner = Runner::default();
    let events = Arc::new(Mutex::new(Vec::new()));
    let sink = events.clone();
    runner.listen(Box::new(move |batch| {
        sink.lock().unwrap().extend_from_slice(batch)
    }));
    let options = RunOptions {
        mode: Mode::Install,
        dry_run: true,
        unattended: false,
    };
    runner.start_engine(root, config, options).unwrap();
    assert!(runner.reserve().is_err(), "the run holds the slot");
    assert!(
        runner.wait_idle(Duration::from_secs(240)),
        "the run did not end"
    );
    let events = events.lock().unwrap().clone();
    events
}

fn exit_codes(events: &[RunEvent]) -> (Option<i32>, Option<i32>) {
    let summary = events.iter().find_map(|e| {
        if let RunEvent::Summary(s) = e {
            Some(s.exit_code)
        } else {
            None
        }
    });
    let process = events.iter().find_map(|e| {
        if let RunEvent::Finished { exit_code, .. } = e {
            *exit_code
        } else {
            None
        }
    });
    (summary, process)
}

#[test]
fn a_dry_run_reports_every_planned_item() {
    let Some(root) = repository() else { return };
    let config = SetupConfig {
        components: vec!["shelltools".into(), "git-clis".into()],
        git_user_name: "Zo\u{eb}".into(),
        dev_drive: "none".into(),
        ..Default::default()
    };
    let events = dry_run(&root, &config);
    let planned: Vec<_> = events
        .iter()
        .find_map(|e| {
            if let RunEvent::Plan {
                items,
                dry_run: true,
                ..
            } = e
            {
                Some(items.iter().map(|i| i.id.clone()).collect())
            } else {
                None
            }
        })
        .unwrap_or_else(|| panic!("no plan in {events:#?}"));
    let done: Vec<_> = events
        .iter()
        .filter_map(|e| {
            if let RunEvent::ItemDone { id, .. } = e {
                Some(id.clone())
            } else {
                None
            }
        })
        .collect();
    assert!(planned.contains(&"ripgrep".to_string()) && planned.contains(&"gh".to_string()));
    assert_eq!(planned, done);
    let not_understood: Vec<_> = events
        .iter()
        .filter(|e| matches!(e, RunEvent::Log { text, .. } if text.contains("@@WINDEV_")))
        .collect();
    assert!(not_understood.is_empty(), "{not_understood:#?}");
    assert_eq!(exit_codes(&events), (Some(0), Some(0)));
}

#[test]
fn bad_input_ends_with_a_summary_and_no_plan() {
    let Some(root) = repository() else { return };
    let events = dry_run(
        &root,
        &SetupConfig {
            include_items: vec!["no-such-item".into()],
            ..Default::default()
        },
    );
    assert!(
        !events.iter().any(|e| matches!(e, RunEvent::Plan { .. })),
        "{events:#?}"
    );
    assert_eq!(exit_codes(&events), (Some(1), Some(1)));
}

#[test]
fn the_catalog_loads() {
    let Some(root) = repository() else { return };
    assert!(root::is_root(&root));
    assert!(root::read_catalog(&root).unwrap()["items"]
        .as_array()
        .is_some_and(|items| !items.is_empty()));
}
