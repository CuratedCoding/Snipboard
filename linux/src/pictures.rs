//! An optional server that makes new pictures for the AI box ("add a picture of a lighthouse"). Anything with
//! OpenAI's images/generations address works. Follows the Mac app's PictureServer.swift.

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::ai::{self, HttpRequest, Protocol};
use crate::ai_run::{self, Fetched};
use crate::format::{self, Picture};

/// The server's name in KDE Wallet (and among the keys given on the command line).
pub const KEY_ID: &str = "pictures";
const MOST_BYTES: usize = 40_000_000;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct PictureServer {
    pub endpoint: String,
    pub model: String,
    pub has_key: bool,
}

impl PictureServer {
    /// `plain`: only what every service understands.
    fn request(&self, subject: &str, key: &str, plain: bool) -> HttpRequest {
        let mut body = json!({"prompt": subject, "n": 1});
        if !self.model.is_empty() {
            body["model"] = json!(self.model);
        }
        if !plain {
            body["response_format"] = json!("b64_json");
            body["size"] = json!("512x512");
        }
        let mut headers = ai::auth_headers(key);
        headers.push("Content-Type: application/json".into());
        HttpRequest { method: "POST", url: format!("{}/images/generations", self.endpoint), headers, body: body.to_string().into_bytes(), protocol: Protocol::OpenAi }
    }

    pub fn summary(&self) -> String {
        [self.model.as_str(), &ai::host_of(&self.endpoint)].into_iter().filter(|s| !s.is_empty()).collect::<Vec<_>>().join(" on ")
    }
}

#[derive(Debug, PartialEq)]
enum Reply {
    Picture(Vec<u8>),
    Address(String),
    Nothing,
}

/// The picture in a reply: the picture itself, or the address it can be fetched from.
fn read(body: &[u8]) -> Reply {
    let v: Value = serde_json::from_slice(body).unwrap_or_default();
    let first = &v["data"][0];
    if let Some(b) = first["b64_json"].as_str() {
        let b = if b.starts_with("data:") { b.split_once(',').map_or("", |p| p.1) } else { b };
        return format::from_base64(b).map_or(Reply::Nothing, Reply::Picture);
    }
    match first["url"].as_str() {
        Some(u) if u.to_lowercase().starts_with("http://") || u.to_lowercase().starts_with("https://") => Reply::Address(u.into()),
        _ => Reply::Nothing,
    }
}

type Then = Box<dyn FnOnce(Result<Picture, String>)>;

/// Asks `server` for a picture of `subject` as job `job`; `then` gets it, or the problem in plain words. Nothing is
/// called when the job is cancelled.
pub fn draw(job: i32, server: &PictureServer, key: &str, subject: &str, then: Then) {
    send(job, server.clone(), key.to_string(), subject.to_string(), false, then);
}

fn send(job: i32, server: PictureServer, key: String, subject: String, plain: bool, then: Then) {
    let r = server.request(&subject, &key, plain);
    ai_run::fetch(
        job,
        &r,
        600_000,
        Box::new(move |f| {
            // Some services refuse the size or the form of the reply: ask again with neither.
            if !plain && (f.status == 400 || f.status == 422) {
                return send(job, server, key, subject, true, then);
            }
            if let Err(e) = check(&server, &f) {
                return then(Err(e));
            }
            match read(&f.body) {
                Reply::Picture(p) => then(finished(&p)),
                Reply::Nothing => then(finished(&[])),
                Reply::Address(url) => {
                    // Without the key: it may be another server.
                    let r = HttpRequest { method: "GET", url, headers: vec!["Accept: image/*".into()], body: Vec::new(), protocol: Protocol::OpenAi };
                    ai_run::fetch(job, &r, 60_000, Box::new(move |f| then(check(&server, &f).and_then(|_| finished(&f.body)))));
                }
            }
        }),
    );
}

fn check(server: &PictureServer, f: &Fetched) -> Result<(), String> {
    let host = ai::host_of(&server.endpoint);
    match f.status {
        200..=299 if f.code == 0 => Ok(()),
        401 | 403 => Err("The picture server wants an API key, or refused the one it got.".into()),
        404 => Err(format!("The server at {host} doesn't make pictures at this address, or doesn't have the model.")),
        s if s >= 400 => {
            let said = ai::server_error_text(&f.body);
            let said: String = said.split_whitespace().collect::<Vec<_>>().join(" ").chars().take(200).collect();
            Err(format!("The picture server answered with error {s}{}", if said.is_empty() { ".".into() } else { format!(": {said}") }))
        }
        _ if f.timed_out => Err(format!("The picture server at {host} took too long, so it was stopped.")),
        _ => Err(format!("The picture server can't be used. {}", ai::connection_problem(&server.endpoint, f.code, f.status, false, &[]))),
    }
}

fn finished(data: &[u8]) -> Result<Picture, String> {
    Some(data)
        .filter(|d| !d.is_empty() && d.len() < MOST_BYTES)
        .and_then(crate::restyle::made_picture)
        .ok_or_else(|| "The picture server's reply had no picture in it.".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn requests() {
        let s = PictureServer { endpoint: "http://10.0.0.5:8080/v1".into(), model: "flux".into(), has_key: false };
        let r = s.request("a lighthouse", "k", false);
        assert_eq!(r.url, "http://10.0.0.5:8080/v1/images/generations");
        assert!(r.headers.iter().any(|h| h == "Authorization: Bearer k"));
        let b: Value = serde_json::from_slice(&r.body).unwrap();
        assert_eq!(b, json!({"prompt": "a lighthouse", "n": 1, "model": "flux", "response_format": "b64_json", "size": "512x512"}));
        let b: Value = serde_json::from_slice(&PictureServer { model: String::new(), ..s.clone() }.request("x", "", true).body).unwrap();
        assert_eq!(b, json!({"prompt": "x", "n": 1}));
        assert_eq!(s.summary(), "flux on 10.0.0.5:8080");
    }

    #[test]
    fn replies() {
        assert_eq!(read(br#"{"data":[{"b64_json":"AQID"}]}"#), Reply::Picture(vec![1, 2, 3]));
        assert_eq!(read(br#"{"data":[{"b64_json":"data:image/png;base64,AQID"}]}"#), Reply::Picture(vec![1, 2, 3]));
        assert_eq!(read(br#"{"data":[{"url":"https://a.example/p.png"}]}"#), Reply::Address("https://a.example/p.png".into()));
        for b in [&br#"{"data":[{"url":"file:///etc/passwd"}]}"#[..], br#"{"data":[]}"#, b"no", br#"[1]"#] {
            assert_eq!(read(b), Reply::Nothing);
        }
    }
}
