//! Everything in WackOps that does not need a window.
//!
//! Kept apart from the Tauri crate so it builds and tests on any OS without system webview libraries.

pub mod agents;
pub mod assistant;
pub mod audit;
pub mod config;
pub mod docker;
pub mod elevate;
pub mod env;
pub mod events;
pub mod files;
pub mod lock;
pub mod process;
pub mod root;
pub mod runner;
pub mod ssh;
pub mod terminal;
pub mod text;

/// Errors cross to the UI as sentences, so they are plain strings.
pub type Result<T> = std::result::Result<T, String>;
