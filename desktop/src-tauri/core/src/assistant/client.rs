//! One request to an OpenAI-compatible service: Chat Completions, without streaming or tools.

use std::error::Error;
use std::time::Duration;

use reqwest::header::{HeaderValue, AUTHORIZATION, CONTENT_TYPE, RETRY_AFTER};
use reqwest::{Client, RequestBuilder, Response, StatusCode};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use super::address::{Checked, Place};
use super::Connection;
use crate::Result;

/// A local model may have to be loaded first, and small ones are slow. The user can cancel.
const TIME_LIMIT: Duration = Duration::from_secs(300);
const LIST_TIME_LIMIT: Duration = Duration::from_secs(15);
const MAX_RESPONSE: usize = 1024 * 1024;
const MAX_QUESTION: usize = 512 * 1024;
/// Longer waits are for the user to decide on.
const MAX_RETRY_WAIT: u64 = 10;

/// How the service is asked for JSON, from strict to not at all.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Format {
    #[default]
    JsonSchema,
    JsonObject,
    Text,
}

impl Format {
    fn next(self) -> Option<Format> {
        match self {
            Format::JsonSchema => Some(Format::JsonObject),
            Format::JsonObject => Some(Format::Text),
            Format::Text => None,
        }
    }
}

#[derive(Debug, Deserialize)]
pub struct Question {
    pub system: String,
    pub user: String,
    pub schema: Value,
}

#[derive(Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Reply {
    pub text: String,
    /// What the service says it read. Far too few mean that it cut the request.
    pub prompt_tokens: Option<u64>,
}

/// Why a request failed, and whether another format may help.
struct Failure {
    message: String,
    format: bool,
}

impl From<String> for Failure {
    fn from(message: String) -> Self {
        Failure {
            message,
            format: false,
        }
    }
}

fn client(checked: &Checked) -> Result<Client> {
    let builder = Client::builder()
        .user_agent("WackOps")
        // A redirect could send the text and the key to another host.
        .redirect(reqwest::redirect::Policy::none())
        .connect_timeout(Duration::from_secs(10));
    let builder = if checked.place == Place::Secure {
        builder.https_only(true)
    } else {
        // Straight to the addresses that were checked. A proxy would look the name up again.
        builder
            .no_proxy()
            .resolve_to_addrs(checked.url.host_str().unwrap_or_default(), &checked.pinned)
    };
    builder
        .build()
        .map_err(|e| format!("The connection could not be prepared. {}", e.without_url()))
}

fn endpoint(checked: &Checked, path: &str) -> String {
    format!("{}/{path}", checked.url.as_str().trim_end_matches('/'))
}

fn with_key(request: RequestBuilder, key: Option<&str>) -> Result<RequestBuilder> {
    let Some(key) = key else { return Ok(request) };
    let mut value = HeaderValue::from_str(&format!("Bearer {key}"))
        .map_err(|_| "The key has characters that cannot be sent.")?;
    value.set_sensitive(true);
    Ok(request.header(AUTHORIZATION, value))
}

pub async fn models(checked: &Checked, key: Option<&str>) -> Result<Vec<String>> {
    let request = client(checked)?
        .get(endpoint(checked, "models"))
        .timeout(LIST_TIME_LIMIT);
    let response = with_key(request, key)?
        .send()
        .await
        .map_err(|e| unreachable(checked, &e))?;
    let status = response.status();
    let body = read(checked, response).await?;
    if !status.is_success() {
        return Err(refused(status, &body, key));
    }
    let answer: Value = serde_json::from_slice(&body)
        .map_err(|_| "This address does not answer like an OpenAI-compatible service.")?;
    let mut names: Vec<String> = answer["data"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|m| m["id"].as_str())
        .filter(|id| !id.is_empty() && id.len() <= 200 && !id.chars().any(char::is_control))
        .map(String::from)
        .take(1000)
        .collect();
    names.sort();
    names.dedup();
    Ok(names)
}

/// The answer, and the format that worked.
pub async fn ask(
    checked: &Checked,
    connection: &Connection,
    key: Option<&str>,
    question: &Question,
) -> Result<(Reply, Format)> {
    if question.system.len() + question.user.len() + question.schema.to_string().len()
        > MAX_QUESTION
    {
        return Err("The request is too large.".into());
    }
    let client = client(checked)?;
    let mut format = connection.format;
    loop {
        match send(&client, checked, connection, key, question, format).await {
            Ok(reply) => return Ok((reply, format)),
            Err(failure) => match format.next() {
                Some(next) if failure.format => format = next,
                _ => return Err(failure.message),
            },
        }
    }
}

async fn send(
    client: &Client,
    checked: &Checked,
    connection: &Connection,
    key: Option<&str>,
    question: &Question,
    format: Format,
) -> std::result::Result<Reply, Failure> {
    // Only fields that every service knows. Limits and temperature are handled differently between them.
    let mut body = json!({
        "model": connection.model,
        "messages": [
            { "role": "system", "content": question.system },
            { "role": "user", "content": question.user },
        ],
        "stream": false,
    });
    match format {
        Format::JsonSchema => {
            body["response_format"] = json!({
                "type": "json_schema",
                "json_schema": { "name": "setup", "strict": true, "schema": question.schema },
            })
        }
        Format::JsonObject => body["response_format"] = json!({ "type": "json_object" }),
        Format::Text => {}
    }
    let body = body.to_string();
    let mut waited = false;
    loop {
        let request = client
            .post(endpoint(checked, "chat/completions"))
            .timeout(TIME_LIMIT)
            .header(CONTENT_TYPE, "application/json")
            .body(body.clone());
        let response = with_key(request, key)?
            .send()
            .await
            .map_err(|e| unreachable(checked, &e))?;
        let status = response.status();
        let wait = response
            .headers()
            .get(RETRY_AFTER)
            .and_then(|v| v.to_str().ok()?.trim().parse::<u64>().ok())
            .filter(|seconds| *seconds <= MAX_RETRY_WAIT);
        let body = read(checked, response).await?;
        if status.is_success() {
            return Ok(answer(&body)?);
        }
        if let (StatusCode::TOO_MANY_REQUESTS, Some(seconds), false) = (status, wait, waited) {
            waited = true;
            tokio::time::sleep(Duration::from_secs(seconds)).await;
            continue;
        }
        return Err(Failure {
            message: refused(status, &body, key),
            format: matches!(status.as_u16(), 400 | 422) && !is_about_something_else(&body),
        });
    }
}

/// Services report an unknown response_format in many ways, so any 400 may be about it, except for the two errors
/// that are common and clear.
fn is_about_something_else(body: &[u8]) -> bool {
    let text = String::from_utf8_lossy(body).to_lowercase();
    if text.contains("response_format") || text.contains("schema") {
        return false;
    }
    [
        "context_length",
        "context length",
        "context window",
        "context size",
        "model_not_found",
        "invalid model",
    ]
    .iter()
    .any(|known| text.contains(known))
        || (text.contains("model") && (text.contains("not found") || text.contains("not exist")))
}

async fn read(checked: &Checked, mut response: Response) -> Result<Vec<u8>> {
    let mut body = Vec::new();
    while let Some(part) = response
        .chunk()
        .await
        .map_err(|e| unreachable(checked, &e))?
    {
        if body.len() + part.len() > MAX_RESPONSE {
            return Err("The answer of the service is too large.".into());
        }
        body.extend_from_slice(&part);
    }
    Ok(body)
}

fn answer(body: &[u8]) -> Result<Reply> {
    let odd = "This address does not answer like an OpenAI-compatible service.";
    let value: Value = serde_json::from_slice(body).map_err(|_| odd)?;
    let choice = &value["choices"][0];
    let message = choice.get("message").ok_or(odd)?;
    let text = match &message["content"] {
        Value::String(text) => text.clone(),
        Value::Array(parts) => parts.iter().filter_map(|p| p["text"].as_str()).collect(),
        _ => String::new(),
    };
    let refused = message["refusal"].as_str().is_some_and(|r| !r.is_empty());
    match choice["finish_reason"].as_str() {
        _ if refused => return Err("The model declined to answer.".into()),
        Some("content_filter") => return Err("The service filtered the answer.".into()),
        Some("length") => return Err("The model stopped before its answer was complete. Raise its context length or output limit, or choose another model.".into()),
        _ => {}
    }
    if text.trim().is_empty() {
        return Err("The model gave an empty answer.".into());
    }
    Ok(Reply {
        text,
        prompt_tokens: value["usage"]["prompt_tokens"].as_u64(),
    })
}

fn refused(status: StatusCode, body: &[u8], key: Option<&str>) -> String {
    let what = match status.as_u16() {
        401 | 403 => "The service did not accept the key, or the key may not use this model.",
        404 => "The service does not know this address or model.",
        407 => "The proxy of this network wants a sign-in, which WackOps cannot do.",
        408 | 504 => "The service took too long.",
        413 => "The request is too long for this service.",
        429 => "The service is busy, or your quota is used up.",
        300..=399 => {
            "The service points to another address, which is not followed. Check the address."
        }
        _ => {
            return format!(
                "The service answered with error {}.{}",
                status.as_u16(),
                says(body, key)
            )
        }
    };
    format!("{what}{}", says(body, key))
}

/// The service's own words, as one short line. Some repeat the key.
fn says(body: &[u8], key: Option<&str>) -> String {
    let Ok(value) = serde_json::from_slice::<Value>(body) else {
        return String::new();
    };
    let Some(text) = value["error"]["message"]
        .as_str()
        .or(value["error"].as_str())
        .or(value["message"].as_str())
        .or(value["detail"].as_str())
    else {
        return String::new();
    };
    let text = match key {
        Some(key) => text.replace(key, "***"),
        None => text.to_string(),
    };
    let line = text
        .split(|c: char| c.is_whitespace() || c.is_control())
        .filter(|w| !w.is_empty())
        .collect::<Vec<_>>()
        .join(" ");
    let short: String = line.chars().take(200).collect();
    let more = if short.len() < line.len() { "..." } else { "" };
    if short.is_empty() {
        String::new()
    } else {
        format!(" It says: {short}{more}")
    }
}

fn unreachable(checked: &Checked, error: &reqwest::Error) -> String {
    let host = super::host(&checked.url);
    if is_certificate(error) {
        return format!("The certificate of {host} is not valid on this PC, so nothing was sent.");
    }
    let proxy = if checked.place == Place::Secure && has_proxy_script() {
        " This network finds its proxy with a script, which WackOps cannot read. Set the variable HTTPS_PROXY to the proxy and open the app again."
    } else {
        ""
    };
    if error.is_timeout() && !error.is_connect() {
        format!("{host} took too long to answer.")
    } else if error.is_connect() || error.is_timeout() {
        format!("{host} cannot be reached.{proxy}")
    } else {
        format!("The connection to {host} was lost.{proxy}")
    }
}

/// By the error codes of Windows, because the texts are translated.
fn is_certificate(error: &reqwest::Error) -> bool {
    let mut source = error.source();
    while let Some(e) = source {
        if let Some(code) = e
            .downcast_ref::<std::io::Error>()
            .and_then(std::io::Error::raw_os_error)
        {
            let code = code as u32;
            // CERT_E_*, and SEC_E_ for a wrong name, an unknown root, a broken and an expired certificate.
            if (0x800B_0100..=0x800B_01FF).contains(&code)
                || matches!(code, 0x8009_0322 | 0x8009_0325 | 0x8009_0327 | 0x8009_0328)
            {
                return true;
            }
        }
        source = e.source();
    }
    false
}

/// Whether Windows is set to find its proxy with a PAC script.
#[cfg(windows)]
fn has_proxy_script() -> bool {
    use windows_sys::Win32::System::Registry::{RegGetValueW, HKEY_CURRENT_USER, RRF_RT_REG_SZ};
    let wide = |s: &str| s.encode_utf16().chain([0]).collect::<Vec<u16>>();
    let key = wide("Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings");
    let value = wide("AutoConfigURL");
    let mut size = 0;
    // SAFETY: asks only for the size of the value. The strings outlive the call.
    let found = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            key.as_ptr(),
            value.as_ptr(),
            RRF_RT_REG_SZ,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
            &mut size,
        )
    };
    found == 0 && size > 2
}

#[cfg(not(windows))]
fn has_proxy_script() -> bool {
    false
}
