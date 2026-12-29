//! The optional connection to a model that the user brings. "Describe your work" in docs/ARCHITECTURE.md has the rules.
//!
//! The page supplies text, never a destination: it can only use an address that the user agreed to in a native
//! dialog. The key does not go back to the page.

mod address;
mod client;
mod key;

use std::collections::HashSet;
use std::path::Path;
use std::sync::Mutex;

use serde::{Deserialize, Serialize};
use tokio::sync::watch;
use url::Url;

pub use address::{Checked, Place};
pub use client::{Format, Question, Reply};

use crate::Result;

/// What is saved in `assistant.json`. Never the key.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Connection {
    pub address: String,
    pub model: String,
    #[serde(default)]
    pub format: Format,
    #[serde(default)]
    pub size: Size,
}

/// How much of the tool list goes into a request. Local models often read too little for all of it.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Size {
    #[default]
    Full,
    Short,
}

/// What the page may know about the connection.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Status {
    pub address: String,
    pub host: String,
    pub model: String,
    pub size: Size,
    pub has_key: bool,
}

const CANCELLED: &str = "Cancelled.";

/// Servers that people run on their own PC, at their usual addresses.
const LOCAL: [(&str, &str); 2] = [
    ("Ollama", "http://localhost:11434/v1"),
    ("LM Studio", "http://localhost:1234/v1"),
];

#[derive(Debug, Serialize)]
pub struct LocalServer {
    pub name: &'static str,
    pub address: &'static str,
    pub models: Vec<String>,
}

#[derive(Clone)]
struct Candidate {
    connection: Connection,
    key: Option<String>,
    /// The service gave an answer, so there is something to save.
    answered: bool,
}

/// Every request of the page has a number, and later ones have higher numbers.
#[derive(Default)]
pub struct Assistant {
    /// Being tested. It is saved only when the test passes, and dropped when the test fails or is cancelled.
    candidate: Mutex<Option<Candidate>>,
    /// Origins that the user agreed to since the app started.
    agreed: Mutex<HashSet<String>>,
    /// Requests up to this number are cancelled, also those that have not started yet.
    cancelled: watch::Sender<u64>,
}

fn lock<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|e| e.into_inner())
}

fn origin(url: &Url) -> String {
    url.origin().ascii_serialization()
}

fn read(file: &Path) -> Option<(Connection, Url)> {
    let connection: Connection = serde_json::from_slice(&std::fs::read(file).ok()?).ok()?;
    let url = address::parse(&connection.address).ok()?;
    Some((connection, url))
}

pub fn status(file: &Path) -> Option<Status> {
    let (connection, url) = read(file)?;
    Some(Status {
        host: host(&url),
        address: connection.address,
        model: connection.model,
        size: connection.size,
        // A key that is gone is normal, for example after elevating with another account.
        has_key: key::load(&origin(&url)).ok().flatten().is_some(),
    })
}

/// The host as people know it, with the port if it is not the usual one.
pub fn host(url: &Url) -> String {
    let name = url.host_str().unwrap_or_default();
    url.port()
        .map_or(name.to_string(), |port| format!("{name}:{port}"))
}

impl Assistant {
    /// Checks what was typed. The second value says whether the user has to agree to the address first.
    ///
    /// The key is part of this, so that nobody is asked to agree to something that is refused afterwards.
    pub async fn check(&self, file: &Path, typed: &str, key: &str) -> Result<(Checked, bool)> {
        let checked = address::check(address::parse(typed)?).await?;
        Self::key_for(file, &checked, key)?;
        let origin = origin(&checked.url);
        let known = lock(&self.agreed).contains(&origin)
            || read(file).is_some_and(|(_, url)| self::origin(&url) == origin);
        let new = !known && checked.place != Place::ThisPc;
        Ok((checked, new))
    }

    pub fn agree(&self, checked: &Checked) {
        lock(&self.agreed).insert(origin(&checked.url));
    }

    /// The typed key, or the saved one if it belongs to this very address.
    fn key_for(file: &Path, checked: &Checked, typed: &str) -> Result<Option<String>> {
        let typed = typed.trim();
        let key = if !typed.is_empty() {
            Some(key::check(typed)?)
        } else if read(file).is_some_and(|(_, url)| origin(&url) == origin(&checked.url)) {
            key::load(&origin(&checked.url))?
        } else {
            None
        };
        if key.is_some() && checked.place == Place::Network {
            return Err("A key is not sent over http, because others on the network could read it. Use an https address, or leave the key empty.".into());
        }
        Ok(key)
    }

    /// The names that the service offers. Call it only for an address the user agreed to.
    pub async fn models(
        &self,
        request: u64,
        file: &Path,
        checked: &Checked,
        typed: &str,
    ) -> Result<Vec<String>> {
        let key = Self::key_for(file, checked, typed)?;
        self.or_cancelled(request, client::models(checked, key.as_deref()))
            .await
    }

    /// Looks for servers on this PC. Nothing leaves it.
    pub async fn find_local(&self, request: u64) -> Result<Vec<LocalServer>> {
        let look = |(name, address): (&'static str, &'static str)| async move {
            let checked = address::check(address::parse(address).ok()?).await.ok()?;
            let models = client::models(&checked, None).await.ok()?;
            Some(LocalServer {
                name,
                address,
                models,
            })
        };
        self.or_cancelled(request, async {
            let (first, second) = tokio::join!(look(LOCAL[0]), look(LOCAL[1]));
            Ok([first, second].into_iter().flatten().collect())
        })
        .await
    }

    pub fn check_model(model: &str) -> Result<&str> {
        let model = model.trim();
        if model.is_empty() || model.len() > 200 || model.chars().any(char::is_control) {
            return Err("Enter the name of a model.".into());
        }
        Ok(model)
    }

    /// Holds a connection for the test. Call it only for an address the user agreed to.
    pub fn prepare(
        &self,
        request: u64,
        file: &Path,
        checked: &Checked,
        typed: &str,
        model: &str,
    ) -> Result<()> {
        let model = Self::check_model(model)?;
        let key = Self::key_for(file, checked, typed)?;
        let mut candidate = lock(&self.candidate);
        // With the lock held: `cancel` drops the candidate after it has set the number.
        if *self.cancelled.borrow() >= request {
            return Err(CANCELLED.into());
        }
        *candidate = Some(Candidate {
            key,
            answered: false,
            connection: Connection {
                address: checked.url.to_string(),
                model: model.into(),
                format: Format::default(),
                size: Size::default(),
            },
        });
        Ok(())
    }

    /// Asks the saved connection, or the one that is being tested.
    pub async fn ask(
        &self,
        request: u64,
        file: &Path,
        question: &Question,
        testing: bool,
    ) -> Result<Reply> {
        let gone = "There is no connection to a model. Add one in Settings.";
        let Candidate {
            connection, key, ..
        } = if testing {
            lock(&self.candidate).clone().ok_or(gone)?
        } else {
            let (connection, url) = read(file).ok_or(gone)?;
            Candidate {
                key: key::load(&origin(&url))?,
                connection,
                answered: true,
            }
        };
        let work = async {
            // Again each time: a name can point to another place than last time.
            let checked = address::check(address::parse(&connection.address)?).await?;
            if key.is_some() && checked.place == Place::Network {
                return Err(
                    "A key is not sent over http. Connect the model again in Settings.".into(),
                );
            }
            client::ask(&checked, &connection, key.as_deref(), question).await
        };
        let (reply, format) = self.or_cancelled(request, work).await?;
        if testing {
            if let Some(candidate) = lock(&self.candidate).as_mut() {
                candidate.connection.format = format;
                candidate.answered = true;
            }
        }
        Ok(reply)
    }

    /// Saves the connection that was tested.
    pub fn save(&self, file: &Path, size: Size) -> Result<Status> {
        let Candidate {
            mut connection,
            key,
            ..
        } = lock(&self.candidate)
            .take()
            .filter(|c| c.answered)
            .ok_or("Test the connection first.")?;
        connection.size = size;
        let new = origin(&address::parse(&connection.address)?);
        let old = read(file).map(|(_, url)| origin(&url));
        match &key {
            Some(key) => key::save(&new, key)?,
            None => key::delete(&new)?,
        }
        let json = serde_json::to_string_pretty(&connection).map_err(|e| e.to_string())?;
        std::fs::write(file, json)
            .map_err(|e| format!("The connection could not be saved. {e}"))?;
        if let Some(old) = old.filter(|old| *old != new) {
            key::delete(&old)?;
        }
        status(file).ok_or_else(|| "The connection could not be saved.".into())
    }

    /// Removes the connection and its key.
    pub fn forget(&self, file: &Path) -> Result<()> {
        *lock(&self.candidate) = None;
        lock(&self.agreed).clear();
        if let Some((_, url)) = read(file) {
            key::delete(&origin(&url))?;
        }
        match std::fs::remove_file(file) {
            Err(e) if e.kind() != std::io::ErrorKind::NotFound => {
                Err(format!("{} could not be deleted. {e}", file.display()))
            }
            _ => Ok(()),
        }
    }

    /// Stops this request and those before it, and forgets the connection that was being tested.
    pub fn cancel(&self, request: u64) {
        self.cancelled
            .send_modify(|last| *last = request.max(*last));
        *lock(&self.candidate) = None;
    }

    async fn or_cancelled<T>(
        &self,
        request: u64,
        work: impl std::future::Future<Output = Result<T>>,
    ) -> Result<T> {
        let mut cancelled = self.cancelled.subscribe();
        tokio::select! {
            biased;
            _ = cancelled.wait_for(|last| *last >= request) => Err(CANCELLED.into()),
            result = work => result,
        }
    }
}
