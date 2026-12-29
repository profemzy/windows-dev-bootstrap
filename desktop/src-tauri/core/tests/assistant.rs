//! The connection to a model, against a small server that answers like the real ones do, good and bad.

use std::io::{BufRead, BufReader, Read, Write};
use std::net::TcpListener;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use serde_json::{json, Value};
use wackops_core::assistant::{Assistant, Question, Size};

#[derive(Clone, Debug, Default)]
struct Seen {
    line: String,
    authorization: Option<String>,
    body: Value,
}

struct Server {
    address: String,
    seen: Arc<Mutex<Vec<Seen>>>,
}

/// Gives the answers in order, then repeats the last one.
fn serve(answers: Vec<(u16, &'static str, String)>) -> Server {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = format!("http://{}/v1", listener.local_addr().unwrap());
    let seen = Arc::new(Mutex::new(Vec::new()));
    let log = seen.clone();
    std::thread::spawn(move || {
        for (index, stream) in listener.incoming().enumerate() {
            let mut stream = stream.unwrap();
            let mut reader = BufReader::new(stream.try_clone().unwrap());
            let mut request = Seen::default();
            reader.read_line(&mut request.line).unwrap();
            let mut length = 0;
            loop {
                let mut line = String::new();
                reader.read_line(&mut line).unwrap();
                let Some((name, value)) = line.trim().split_once(": ") else {
                    break;
                };
                match name.to_ascii_lowercase().as_str() {
                    "content-length" => length = value.parse().unwrap(),
                    "authorization" => request.authorization = Some(value.into()),
                    _ => {}
                }
            }
            let mut body = vec![0; length];
            reader.read_exact(&mut body).unwrap();
            request.body = serde_json::from_slice(&body).unwrap_or_default();
            log.lock().unwrap().push(request);
            let (status, headers, body) = &answers[index.min(answers.len() - 1)];
            if *status == 0 {
                // Never answers.
                std::thread::sleep(Duration::from_secs(20));
                continue;
            }
            let _ = write!(
                stream,
                "HTTP/1.1 {status} X\r\n{headers}content-length: {}\r\nconnection: close\r\n\r\n{body}",
                body.len()
            );
        }
    });
    Server { address, seen }
}

fn good(content: &str) -> (u16, &'static str, String) {
    let body = json!({
        "choices": [{ "message": { "role": "assistant", "content": content }, "finish_reason": "stop" }],
        "usage": { "prompt_tokens": 42 },
    });
    (200, "", body.to_string())
}

fn odd(finish: &str, message: Value) -> (u16, &'static str, String) {
    let body = json!({ "choices": [{ "message": message, "finish_reason": finish }] });
    (200, "", body.to_string())
}

fn file(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("wackops-assistant-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let file = dir.join(format!("{name}.json"));
    let _ = std::fs::remove_file(&file);
    file
}

fn question() -> Question {
    Question {
        system: "rules".into(),
        user: "text".into(),
        schema: json!({ "type": "object" }),
    }
}

async fn prepared(name: &str, server: &Server, key: &str) -> (Assistant, PathBuf) {
    let (assistant, file) = (Assistant::default(), file(name));
    let (checked, new) = assistant.check(&file, &server.address, "").await.unwrap();
    assert!(!new, "this PC needs no agreement");
    assistant
        .prepare(1, &file, &checked, key, "some-model")
        .unwrap();
    (assistant, file)
}

#[tokio::test]
async fn connects_asks_saves_and_forgets() {
    let server = serve(vec![good("{}")]);
    let (assistant, file) = prepared("whole", &server, "sk-secret").await;
    let reply = assistant.ask(1, &file, &question(), true).await.unwrap();
    assert_eq!((reply.text.as_str(), reply.prompt_tokens), ("{}", Some(42)));
    assert!(assistant.ask(1, &file, &question(), false).await.is_err());

    let status = assistant.save(&file, Size::Short).unwrap();
    assert!(status.has_key);
    assert_eq!(status.model, "some-model");
    assert_eq!(status.size, Size::Short);
    assert!(!std::fs::read_to_string(&file).unwrap().contains("secret"));

    // A new start of the app.
    let assistant = Assistant::default();
    assistant.ask(1, &file, &question(), false).await.unwrap();
    {
        let seen = server.seen.lock().unwrap();
        assert_eq!(seen.len(), 2);
        for request in seen.iter() {
            assert_eq!(request.line.trim(), "POST /v1/chat/completions HTTP/1.1");
            assert_eq!(request.authorization.as_deref(), Some("Bearer sk-secret"));
            assert_eq!(request.body["model"], "some-model");
            assert_eq!(request.body["messages"][1]["content"], "text");
            assert_eq!(request.body["response_format"]["type"], "json_schema");
        }
    }

    assistant.forget(&file).unwrap();
    assert_eq!(wackops_core::assistant::status(&file), None);
}

#[tokio::test]
async fn a_saved_key_goes_only_to_its_own_address() {
    let first = serve(vec![good("{}")]);
    let second = serve(vec![good("{}")]);
    let (assistant, file) = prepared("origin", &first, "sk-first").await;
    assistant.ask(1, &file, &question(), true).await.unwrap();
    assistant.save(&file, Size::Full).unwrap();

    // An empty key field keeps the key for the same address.
    let (same, _) = assistant.check(&file, &first.address, "").await.unwrap();
    assistant
        .prepare(1, &file, &same, "", "other-model")
        .unwrap();
    assistant.ask(1, &file, &question(), true).await.unwrap();
    let (other, new) = assistant.check(&file, &second.address, "").await.unwrap();
    assert!(!new);
    assistant
        .prepare(1, &file, &other, "", "some-model")
        .unwrap();
    assistant.ask(1, &file, &question(), true).await.unwrap();
    assert!(!assistant.save(&file, Size::Full).unwrap().has_key);

    let key = |s: &Server, i: usize| s.seen.lock().unwrap()[i].authorization.clone();
    assert_eq!(key(&first, 0).as_deref(), Some("Bearer sk-first"));
    assert_eq!(key(&first, 1).as_deref(), Some("Bearer sk-first"));
    assert_eq!(key(&second, 0), None);
    // The key of the address that is no longer used is gone.
    let (back, _) = assistant.check(&file, &first.address, "").await.unwrap();
    assistant
        .prepare(1, &file, &back, "", "some-model")
        .unwrap();
    assistant.ask(1, &file, &question(), true).await.unwrap();
    assert_eq!(key(&first, 2), None);
    assistant.forget(&file).unwrap();
}

#[tokio::test]
async fn falls_back_when_the_service_has_no_schemas_and_remembers_it() {
    let no = || {
        (
            400,
            "",
            json!({ "error": "unknown response_format" }).to_string(),
        )
    };
    let server = serve(vec![no(), no(), good("{}")]);
    let (assistant, file) = prepared("format", &server, "").await;
    assistant.ask(1, &file, &question(), true).await.unwrap();
    assistant.save(&file, Size::Full).unwrap();
    assistant.ask(1, &file, &question(), false).await.unwrap();
    let seen = server.seen.lock().unwrap();
    let types: Vec<_> = seen
        .iter()
        .map(|r| r.body["response_format"]["type"].as_str())
        .collect();
    assert_eq!(
        types,
        [Some("json_schema"), Some("json_object"), None, None]
    );
    assert!(seen.iter().all(|r| r.authorization.is_none()));
}

#[tokio::test]
async fn says_what_went_wrong() {
    let error = |status, text: &str| {
        (
            status,
            "",
            json!({ "error": { "message": text } }).to_string(),
        )
    };
    let cases = [
        (
            "401",
            error(401, "Incorrect API key: sk-secret"),
            "did not accept the key",
        ),
        (
            "404",
            error(404, "model not found"),
            "does not know this address or model. It says: model not found",
        ),
        (
            "429",
            (429, "retry-after: 600\r\n", "{}".into()),
            "busy, or your quota",
        ),
        (
            "302",
            (302, "location: http://127.0.0.1:9/\r\n", String::new()),
            "not followed",
        ),
        ("500", (500, "", "<html>".into()), "error 500."),
        ("html", (200, "", "<html>".into()), "does not answer like"),
        (
            "refusal",
            odd("stop", json!({ "content": null, "refusal": "No." })),
            "declined",
        ),
        (
            "length",
            odd("length", json!({ "content": "{" })),
            "before its answer was complete",
        ),
        (
            "empty",
            odd("stop", json!({ "content": " " })),
            "empty answer",
        ),
        ("large", good(&"x".repeat(1024 * 1024)), "too large"),
    ];
    for (name, answer, expected) in cases {
        let server = serve(vec![answer]);
        let (assistant, file) = prepared(name, &server, "sk-secret").await;
        let message = assistant
            .ask(1, &file, &question(), true)
            .await
            .unwrap_err();
        assert!(message.contains(expected), "{name}: {message}");
        assert!(!message.contains("sk-secret"), "{name}: {message}");
        assert_eq!(server.seen.lock().unwrap().len(), 1, "{name}");
    }
}

#[tokio::test]
async fn waits_once_when_the_service_asks_for_it() {
    let server = serve(vec![(429, "retry-after: 1\r\n", "{}".into()), good("{}")]);
    let (assistant, file) = prepared("retry", &server, "").await;
    assistant.ask(1, &file, &question(), true).await.unwrap();
    assert_eq!(server.seen.lock().unwrap().len(), 2);
}

#[tokio::test]
async fn can_be_cancelled() {
    let server = serve(vec![(0, "", String::new())]);
    let (assistant, file) = prepared("cancel", &server, "").await;
    let started = Instant::now();
    let q = question();
    let (result, ()) = tokio::join!(assistant.ask(1, &file, &q, true), async {
        tokio::time::sleep(Duration::from_millis(200)).await;
        assistant.cancel(1);
    });
    assert_eq!(result.unwrap_err(), "Cancelled.");
    assert!(started.elapsed() < Duration::from_secs(5));
}

#[tokio::test]
async fn an_address_where_nothing_listens_is_named() {
    let port = TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap()
        .port();
    let (assistant, file) = (Assistant::default(), file("nobody"));
    let (checked, _) = assistant
        .check(&file, &format!("http://127.0.0.1:{port}"), "")
        .await
        .unwrap();
    let message = assistant.models(1, &file, &checked, "").await.unwrap_err();
    assert_eq!(message, format!("127.0.0.1:{port} cannot be reached."));
}

#[tokio::test]
async fn a_key_does_not_go_over_http_on_a_network() {
    let (assistant, file) = (Assistant::default(), file("network"));
    let (checked, _) = assistant
        .check(&file, "http://192.168.1.20:4000", "")
        .await
        .unwrap();
    assert!(assistant
        .prepare(1, &file, &checked, "sk-secret", "m")
        .unwrap_err()
        .contains("not sent over http"));
    assistant.prepare(1, &file, &checked, "", "m").unwrap();
}

#[tokio::test]
async fn lists_the_models() {
    let list = json!({ "data": [{ "id": "b" }, { "id": "a" }, { "id": "a" }, { "id": "" }, {}] });
    let server = serve(vec![(200, "", list.to_string())]);
    let (assistant, file) = (Assistant::default(), file("models"));
    let (checked, _) = assistant.check(&file, &server.address, "").await.unwrap();
    assert_eq!(
        assistant.models(1, &file, &checked, "").await.unwrap(),
        ["a", "b"]
    );
    assert_eq!(
        server.seen.lock().unwrap()[0].line.trim(),
        "GET /v1/models HTTP/1.1"
    );
}

#[tokio::test]
async fn a_refused_key_never_leads_to_an_agreement() {
    let (assistant, file) = (Assistant::default(), file("refused"));
    let address = "http://192.168.1.20:4000";
    // Refused by the check, which comes before the dialog and the agreement.
    let refused = assistant.check(&file, address, "sk-secret").await;
    assert!(refused.err().unwrap().contains("not sent over http"));
    assert!(assistant
        .check(&file, "https://x.example", "two words")
        .await
        .is_err());
    let (checked, new) = assistant.check(&file, address, "").await.unwrap();
    assert!(new, "the refused try must not count as an agreement");
    assistant.agree(&checked);
    assert!(!assistant.check(&file, address, "").await.unwrap().1);
}

#[tokio::test]
async fn an_early_cancel_counts_and_drops_the_connection() {
    let server = serve(vec![good("{}")]);
    let (assistant, file) = prepared("early", &server, "sk-secret").await;
    assistant.cancel(5);
    // The candidate and its key are gone, and the numbers up to 5 stay cancelled.
    assert!(assistant.save(&file, Size::Full).is_err());
    let (checked, _) = assistant.check(&file, &server.address, "").await.unwrap();
    assert_eq!(
        assistant.prepare(5, &file, &checked, "", "m").unwrap_err(),
        "Cancelled."
    );
    assistant.prepare(6, &file, &checked, "", "m").unwrap();
    assert_eq!(
        assistant
            .ask(5, &file, &question(), true)
            .await
            .unwrap_err(),
        "Cancelled."
    );
    assert!(server.seen.lock().unwrap().is_empty());
    assistant.ask(6, &file, &question(), true).await.unwrap();
}

#[tokio::test]
async fn saves_only_what_has_answered() {
    let server = serve(vec![(500, "", "{}".into())]);
    let (assistant, file) = prepared("untested", &server, "").await;
    assert!(assistant.ask(1, &file, &question(), true).await.is_err());
    assert_eq!(
        assistant.save(&file, Size::Full).unwrap_err(),
        "Test the connection first."
    );
    assert!(!file.exists());
}

#[tokio::test]
async fn does_not_repeat_errors_that_another_format_cannot_fix() {
    for (name, code, message) in [
        (
            "context",
            "context_length_exceeded",
            "This model's maximum context length is 4096 tokens.",
        ),
        ("model", "model_not_found", "The model `x` does not exist."),
    ] {
        let body = json!({ "error": { "code": code, "message": message } }).to_string();
        let server = serve(vec![(400, "", body)]);
        let (assistant, file) = prepared(name, &server, "").await;
        assistant
            .ask(1, &file, &question(), true)
            .await
            .unwrap_err();
        assert_eq!(server.seen.lock().unwrap().len(), 1, "{name}");
    }
    let body = json!({ "error": "response_format is not supported by this model" }).to_string();
    let server = serve(vec![(400, "", body), good("{}")]);
    let (assistant, file) = prepared("unsupported", &server, "").await;
    assistant.ask(1, &file, &question(), true).await.unwrap();
    assert_eq!(server.seen.lock().unwrap().len(), 2);
}
