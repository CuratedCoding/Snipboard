//! Running AI requests on the Qt thread: detection probes, the reachability check with backups, the streamed answer
//! with its two limits, and the Test button. HTTP goes through cpp/ai_helper.cpp (QNetworkAccessManager), which
//! hands every piece back to `ai_http_event`. Also: the saved AI configuration, and API keys in KDE Wallet.

use std::cell::RefCell;
use std::collections::{HashMap, HashSet, VecDeque};
use std::path::PathBuf;
use std::rc::Rc;
use std::time::Instant;

use crate::ai::{self, AiConfig, HttpRequest, ProbeResult, Profile, Sampling, StreamReader, Work};
use crate::format::Call;
use crate::qt_clipboard::ffi;

// ---- Saved configuration (Qt thread) ----

thread_local! {
    static CONFIG: RefCell<Option<(AiConfig, PathBuf)>> = const { RefCell::new(None) };
    static JOBS: RefCell<Jobs> = RefCell::new(Jobs::default());
    /// What a server has refused this session, by "address model": (the thinking switch, the sampling settings).
    /// Later requests leave those out instead of failing first.
    static REFUSED: RefCell<HashMap<String, (bool, bool)>> = RefCell::new(HashMap::new());
    /// The models (by "address model") that refused the writing tools this session: they're asked for words only.
    static NO_TOOLS: RefCell<HashSet<String>> = RefCell::new(HashSet::new());
}

fn ensure_config() {
    CONFIG.with(|c| {
        if c.borrow().is_none() {
            let o = crate::state::options();
            if o.screenshot.is_some() {
                // Pictures show sample models, never the real ones (and nothing is saved).
                *c.borrow_mut() = Some((sample_config(), std::env::temp_dir().join(format!("snipboard-shot-ai-{}.json", std::process::id()))));
                return;
            }
            let path = AiConfig::path(o.store.as_deref());
            let cfg = AiConfig::load(&path);
            crate::builtin::set_model_folders(&cfg.model_folders);
            *c.borrow_mut() = Some((cfg, path));
        }
    });
}

/// The models shown in screenshots.
fn sample_config() -> AiConfig {
    let mut a = Profile {
        id: "sample-1".into(),
        name: "Qwen3 8B on my server".into(),
        endpoint: "http://192.168.0.20:11434/v1".into(),
        engine: "ollama".into(),
        model: "qwen3:8b".into(),
        ..Default::default()
    };
    a.sanitize();
    let mut b = Profile {
        id: "sample-2".into(),
        name: "Gemma 3 on this computer".into(),
        endpoint: "http://localhost:1234/v1".into(),
        engine: "lmstudio".into(),
        model: "google/gemma-3-4b".into(),
        thinking: "default".into(),
        first_reply_secs: 300,
        ..Default::default()
    };
    b.sanitize();
    let mut c = Profile { id: "sample-3".into(), engine: "builtin".into(), model: "qwen3-1.7b".into(), ..Default::default() };
    c.sanitize();
    AiConfig { profiles: vec![a, b, c], ..Default::default() }
}

pub fn config() -> AiConfig {
    ensure_config();
    CONFIG.with(|c| c.borrow().as_ref().map(|c| c.0.clone()).unwrap_or_default())
}

pub fn update_config(f: impl FnOnce(&mut AiConfig)) {
    ensure_config();
    CONFIG.with(|c| {
        if let Some((cfg, path)) = c.borrow_mut().as_mut() {
            f(cfg);
            crate::builtin::set_model_folders(&cfg.model_folders);
            cfg.save(path);
        }
    });
}

// ---- API keys: KDE Wallet (or, for tests, a JSON file named by SNIPBOARD_KEYS_FILE) ----

fn keys_file() -> Option<PathBuf> {
    std::env::var_os("SNIPBOARD_KEYS_FILE").map(PathBuf::from)
}

fn wallet_name(profile_id: &str) -> String {
    format!("model-{profile_id}")
}

pub fn read_key(profile_id: &str) -> Result<String, String> {
    if let Some(f) = keys_file() {
        let map: HashMap<String, String> = std::fs::read(&f).ok().and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or_default();
        return Ok(map.get(profile_id).cloned().unwrap_or_default());
    }
    let r = ffi::wallet_call("read", &wallet_name(profile_id), "");
    if r.ok { Ok(r.value) } else { Err(r.error) }
}

pub fn write_key(profile_id: &str, key: &str) -> Result<(), String> {
    if let Some(f) = keys_file() {
        let mut map: HashMap<String, String> = std::fs::read(&f).ok().and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or_default();
        map.insert(profile_id.into(), key.into());
        return std::fs::write(&f, serde_json::to_vec(&map).unwrap_or_default()).map_err(|e| e.to_string());
    }
    let r = ffi::wallet_call("write", &wallet_name(profile_id), key);
    if r.ok { Ok(()) } else { Err(r.error) }
}

pub fn remove_key(profile_id: &str) {
    if let Some(f) = keys_file() {
        let mut map: HashMap<String, String> = std::fs::read(&f).ok().and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or_default();
        map.remove(profile_id);
        let _ = std::fs::write(&f, serde_json::to_vec(&map).unwrap_or_default());
        return;
    }
    let _ = ffi::wallet_call("remove", &wallet_name(profile_id), "");
}

/// The key to send for a profile: none, or the saved one.
fn key_for(p: &Profile) -> Result<String, String> {
    if let Some(k) = KEY_OVERRIDES.with(|o| o.borrow().get(&p.id).cloned()) {
        return Ok(k);
    }
    if p.has_key { read_key(&p.id) } else { Ok(String::new()) }
}

/// The picture server's key.
pub fn picture_key(s: &crate::pictures::PictureServer) -> Result<String, String> {
    key_for(&Profile { id: crate::pictures::KEY_ID.into(), has_key: s.has_key, ..Default::default() })
}

thread_local! {
    /// Keys given directly for a profile id (the Test button with a key not saved yet, or SNIPBOARD_AI_KEY on the
    /// command line), used instead of the wallet.
    static KEY_OVERRIDES: RefCell<HashMap<String, String>> = RefCell::new(HashMap::new());
}

pub fn set_key_override(profile_id: &str, key: Option<String>) {
    KEY_OVERRIDES.with(|o| {
        let mut o = o.borrow_mut();
        match key {
            Some(k) => o.insert(profile_id.to_string(), k),
            None => o.remove(profile_id),
        };
    });
}

// ---- Jobs ----

/// What a job reports. Handed to the job's sink on the Qt thread.
#[derive(Debug, Clone)]
pub enum Event {
    /// The answer is on its way: "connecting", "thinking" or "writing"; the end of the answer so far; the model.
    Progress { phase: String, preview: String, model: String },
    /// Detection finished (JSON of ai::Detection).
    Detected(String),
    /// A request finished: the cleaned answer (ok) or the problem in plain words; `note` adds a remark (a backup
    /// stood in, the switch didn't work, …).
    Done { ok: bool, text: String, message: String, model: String },
    /// The model called the writing tools (only for a request that offers them): the calls, remarks, and the model.
    Calls { calls: Vec<Call>, notes: Vec<String>, profile: Box<Profile> },
}

pub type Sink = Rc<dyn Fn(Event)>;

/// What a chat job asks.
#[derive(Clone)]
pub enum Ask {
    Transform(Work),
    Test,
}

enum Stage {
    Checking,
    Streaming,
}

struct Chat {
    chain: Vec<Profile>,
    idx: usize,
    ask: Ask,
    stage: Stage,
    key: String,
    reader: StreamReader,
    started: Instant,
    first_token: Option<Instant>,
    first_answer: Option<Instant>,
    last_progress: Option<Instant>,
    last_phase: String,
    /// Models that couldn't be reached: (name, why).
    skipped: Vec<(String, String)>,
    http: u32,
    /// The current model has been retried once without what its server refused.
    retried: bool,
    /// The current model can't use the writing tools, so it's asked for new words only.
    no_tools: bool,
    /// Remarks for the final message (a refused switch, …).
    notes: Vec<String>,
    /// Test only: the first run's result while a second run, without the switch, checks whether the model thinks
    /// on its own: (answer, time in ms).
    compare: Option<(String, u64)>,
    /// The built-in model: when its helper was asked to start, and whether "loading" has been shown.
    load_started: Option<Instant>,
    loading_shown: bool,
}

/// A model being downloaded for the built-in engine: one file after the other.
struct Download {
    model: String,
    dir: PathBuf,
    /// The file on its way, then those still to come.
    parts: VecDeque<crate::builtin::Part>,
    file: std::fs::File,
    part: PathBuf,
    hasher: sha2::Sha256,
    /// Bytes of this file, of the files before it, and of all of them.
    done: u64,
    before: u64,
    total: u64,
    last_progress: Option<Instant>,
}

/// A whole reply, for `fetch`.
pub struct Fetched {
    pub code: i32,
    pub status: i32,
    pub timed_out: bool,
    pub body: Vec<u8>,
}

struct Fetch {
    body: Vec<u8>,
    then: Box<dyn FnOnce(Fetched)>,
}

struct Detect {
    base: String,
    probes: Vec<Option<ProbeResult>>,
    bodies: Vec<Vec<u8>>,
}

enum Kind {
    Chat(Box<Chat>),
    Detect(Detect),
    Download(Box<Download>),
    Fetch(Box<Fetch>),
    /// Work on another thread (reading a picture); `still_wanted` ends it.
    Waiting,
}

struct Job {
    kind: Kind,
    sink: Sink,
}

/// Holds job number `job` while something else is being done for it.
pub fn wait(job: i32) {
    JOBS.with(|j| j.borrow_mut().jobs.insert(job, Job { kind: Kind::Waiting, sink: Rc::new(|_| {}) }));
}

/// The waiting is over: false when the job was cancelled meanwhile.
pub fn still_wanted(job: i32) -> bool {
    JOBS.with(|j| j.borrow_mut().jobs.remove(&job)).is_some()
}

/// Sends a request and hands its whole reply to `then` (not when the job is cancelled first).
pub fn fetch(job: i32, r: &HttpRequest, first_ms: u32, then: Box<dyn FnOnce(Fetched)>) {
    let id = JOBS.with(|j| {
        let mut j = j.borrow_mut();
        j.jobs.insert(job, Job { kind: Kind::Fetch(Box::new(Fetch { body: Vec::new(), then })), sink: Rc::new(|_| {}) });
        j.http_id(job, 0)
    });
    start_http(id, r, first_ms, 60_000);
}

fn fetch_event(job: i32, id: u32, kind: u8, code: i32, status: i32, data: &[u8]) {
    const MOST: usize = 60 << 20;
    let finished = JOBS.with(|j| {
        let mut j = j.borrow_mut();
        let Some(Job { kind: Kind::Fetch(f), .. }) = j.jobs.get_mut(&job) else { return None };
        if kind == 0 && f.body.len() <= MOST {
            f.body.extend_from_slice(data);
            return None;
        }
        j.jobs.remove(&job)
    });
    if kind == 0 {
        // (Too long a reply is stopped; its start is no picture.)
        if finished.is_some() {
            ffi::ai_http_cancel(id);
        } else {
            ffi::ai_http_activity(id);
        }
    }
    if let Some(Job { kind: Kind::Fetch(f), .. }) = finished {
        (f.then)(Fetched { code, status, timed_out: kind > 1, body: f.body });
    }
}

#[derive(Default)]
struct Jobs {
    next_job: i32,
    next_http: u32,
    jobs: HashMap<i32, Job>,
    /// HTTP request → (job, probe slot).
    http: HashMap<u32, (i32, usize)>,
}

impl Jobs {
    fn http_id(&mut self, job: i32, slot: usize) -> u32 {
        self.next_http += 1;
        self.http.insert(self.next_http, (job, slot));
        self.next_http
    }
}

const PROBE_MS: u32 = 4000;

fn start_http(id: u32, r: &HttpRequest, first_ms: u32, silence_ms: u32) {
    ffi::ai_http_start(id, r.method, &r.url, &r.headers, &r.body, first_ms, silence_ms);
}

fn get(id: u32, url: &str, key: &str) {
    let headers = ai::auth_headers(key);
    ffi::ai_http_start(id, "GET", url, &headers, &[], PROBE_MS, PROBE_MS);
}

/// Sends the deferred events after the job table is released (a sink may start or cancel jobs).
fn emit(out: Vec<(Sink, Event)>) {
    for (sink, ev) in out {
        sink(ev);
    }
}

/// A number for a new job, so its sink can know it before the job starts reporting.
pub fn reserve_job() -> i32 {
    JOBS.with(|j| {
        let mut j = j.borrow_mut();
        j.next_job += 1;
        j.next_job
    })
}

/// Finds out what's at `base` (an address from `ai::normalize_endpoint`). Reports Event::Detected.
pub fn detect(job: i32, base: &str, key: &str, sink: Sink) {
    let urls = ai::probe_urls(base);
    let ids = JOBS.with(|j| {
        let mut j = j.borrow_mut();
        let ids: Vec<u32> = (0..urls.len()).map(|slot| j.http_id(job, slot)).collect();
        j.jobs.insert(
            job,
            Job {
                kind: Kind::Detect(Detect { base: base.into(), probes: vec![None; urls.len()], bodies: vec![Vec::new(); urls.len()] }),
                sink,
            },
        );
        ids
    });
    for (id, url) in ids.iter().zip(&urls) {
        get(*id, url, key);
    }
}

/// Starts a chat job over `chain` (the chosen model, then backups). Reports Progress and Done.
pub fn chat(job: i32, chain: Vec<Profile>, ask: Ask, sink: Sink) {
    JOBS.with(|j| {
        let mut j = j.borrow_mut();
        j.jobs.insert(
            job,
            Job {
                kind: Kind::Chat(Box::new(Chat {
                    chain,
                    idx: 0,
                    ask,
                    stage: Stage::Checking,
                    key: String::new(),
                    reader: StreamReader::default(),
                    started: Instant::now(),
                    first_token: None,
                    first_answer: None,
                    last_progress: None,
                    last_phase: String::new(),
                    skipped: Vec::new(),
                    http: 0,
                    retried: false,
                    no_tools: false,
                    notes: Vec::new(),
                    compare: None,
                    load_started: None,
                    loading_shown: false,
                })),
                sink,
            },
        );
    });
    let out = check_next(job);
    emit(out);
}

/// Stops a job; nothing more is reported for it.
pub fn cancel(job: i32) {
    let ids: Vec<u32> = JOBS.with(|j| {
        let mut j = j.borrow_mut();
        let ids: Vec<u32> = j.http.iter().filter(|(_, (jb, _))| *jb == job).map(|(id, _)| *id).collect();
        for id in &ids {
            j.http.remove(id);
        }
        if let Some(Job { kind: Kind::Download(d), .. }) = j.jobs.remove(&job) {
            let _ = std::fs::remove_file(&d.part);
        }
        ids
    });
    crate::builtin::cancel_move(job);
    for id in ids {
        ffi::ai_http_cancel(id);
    }
}

/// Starts the reachability check of the current model in the chain (or reports that none could be reached).
fn check_next(job: i32) -> Vec<(Sink, Event)> {
    let mut out = Vec::new();
    // The key is read outside the job table: KDE Wallet may take a moment.
    let profile = JOBS.with(|j| match j.borrow().jobs.get(&job).map(|jb| &jb.kind) {
        Some(Kind::Chat(c)) => c.chain.get(c.idx).cloned(),
        _ => None,
    });
    let Some(p) = profile else {
        return finish_unreachable(job);
    };
    if p.engine == "builtin" {
        return builtin_start(job, p);
    }
    let key = match key_for(&p) {
        Ok(k) => k,
        Err(e) => {
            JOBS.with(|j| {
                if let Some(jb) = j.borrow_mut().jobs.remove(&job) {
                    out.push((jb.sink, Event::Done { ok: false, text: String::new(), message: format!("The API key for “{}” couldn't be read: {e}", p.name), model: p.name.clone() }));
                }
            });
            return out;
        }
    };
    let id = JOBS.with(|j| {
        let mut j = j.borrow_mut();
        let id = j.http_id(job, 0);
        if let Some(Job { kind: Kind::Chat(c), sink }) = j.jobs.get_mut(&job) {
            c.stage = Stage::Checking;
            c.key = key.clone();
            c.http = id;
            out.push((sink.clone(), Event::Progress { phase: "connecting".into(), preview: String::new(), model: p.name.clone() }));
        }
        id
    });
    get(id, &ai::reachability_url(&p), &key);
    out
}

fn finish_unreachable(job: i32) -> Vec<(Sink, Event)> {
    let mut out = Vec::new();
    JOBS.with(|j| {
        if let Some(Job { kind: Kind::Chat(c), sink }) = j.borrow_mut().jobs.remove(&job) {
            // The built-in model isn't "reached": it can't be used (not downloaded, or its engine stopped).
            let verb = |name: &str| if c.chain.iter().any(|p| p.name == name && p.engine == "builtin") { "can't be used" } else { "can't be reached" };
            let message = match c.skipped.as_slice() {
                [] => "There's no model to use yet. Add one in Settings > AI.".to_string(),
                [(name, why)] => format!("“{name}” {}. {why}", verb(name)),
                [(name, why), rest @ ..] => {
                    let others = rest.iter().map(|(n, _)| format!("“{n}”")).collect::<Vec<_>>().join(", ");
                    format!("“{name}” {}. {why} The backup model{} {others} couldn't be used either.", verb(name), if rest.len() == 1 { "" } else { "s" })
                }
            };
            let model = c.skipped.first().map(|s| s.0.clone()).unwrap_or_default();
            out.push((sink, Event::Done { ok: false, text: String::new(), message, model }));
        }
    });
    out
}

// ---- The built-in model ----

/// The code ai_timer's events carry (kind 1), so a timer is never taken for a reply.
const TIMER: i32 = -100;

/// The built-in model: starts its helper program (or reuses it) and waits for it to be ready.
fn builtin_start(job: i32, p: Profile) -> Vec<(Sink, Event)> {
    let (chars, extra, sees) = JOBS.with(|j| match j.borrow().jobs.get(&job).map(|jb| &jb.kind) {
        Some(Kind::Chat(c)) => match &c.ask {
            Ask::Transform(w) => (w.text.chars().count(), w.extra, w.picture.is_some()),
            Ask::Test => (ai::TEST_TEXT.len(), 0, false),
        },
        _ => (0, 0, false),
    });
    let too_long = chars > crate::builtin::MAX_CHARS;
    let eyes = if sees { crate::builtin::eyes_file(&p.model) } else { None };
    let started = match crate::builtin::model_file(&p.model) {
        _ if too_long => Err(
            "The text is too long for it: the built-in model takes up to 4,000 characters (about a page). Use a model on a server for long texts, or select part of the text.".to_string(),
        ),
        Some(f) if f.is_file() => crate::builtin::ensure(&f, crate::builtin::context_for(chars, extra), eyes),
        _ if crate::builtin::missing_folder(&p.model).is_some() => Err(format!(
            "Its model's folder can't be found ({}). If it's on a drive that isn't connected, connect it; or download the model again in Settings > AI (press Edit next to the model).",
            crate::builtin::missing_folder(&p.model).unwrap_or_default().display()
        )),
        _ => Err("Its model isn't downloaded yet. Download it in Settings > AI (press Edit next to the model).".to_string()),
    };
    match started {
        Err(why) => {
            builtin_skip(job, &p, why);
            check_next(job)
        }
        Ok((port, key)) => {
            let mut out = Vec::new();
            JOBS.with(|j| {
                if let Some(Job { kind: Kind::Chat(c), sink }) = j.borrow_mut().jobs.get_mut(&job) {
                    c.chain[c.idx].endpoint = format!("http://127.0.0.1:{port}/v1");
                    c.key = key;
                    c.load_started = Some(Instant::now());
                    c.loading_shown = false;
                    out.push((sink.clone(), Event::Progress { phase: "connecting".into(), preview: String::new(), model: p.name.clone() }));
                }
            });
            builtin_poll(job);
            out
        }
    }
}

/// The built-in model can't be used: on to the backups.
fn builtin_skip(job: i32, p: &Profile, why: String) {
    JOBS.with(|j| {
        if let Some(Job { kind: Kind::Chat(c), .. }) = j.borrow_mut().jobs.get_mut(&job) {
            c.skipped.push((p.name.clone(), why));
            c.idx += 1;
            c.retried = false;
        }
    });
}

/// Asks the helper whether it's ready; the answer comes to `builtin_check`.
fn builtin_poll(job: i32) {
    let req = JOBS.with(|j| {
        let mut j = j.borrow_mut();
        let id = j.http_id(job, 0);
        let Some(Job { kind: Kind::Chat(c), .. }) = j.jobs.get_mut(&job) else { return None };
        c.stage = Stage::Checking;
        c.http = id;
        Some((id, ai::reachability_url(&c.chain[c.idx]), c.key.clone()))
    });
    if let Some((id, url, key)) = req {
        ffi::ai_http_start(id, "GET", &url, &ai::auth_headers(&key), &[], 2000, 2000);
    }
}

/// The helper answered /health (or didn't, or a wait ended): send the request, ask again shortly, or give up.
fn builtin_check(job: i32, code: i32, status: i32) -> Vec<(Sink, Event)> {
    if code == TIMER {
        builtin_poll(job);
        return Vec::new();
    }
    if code == 0 && status == 200 {
        crate::builtin::touch();
        start_request(job);
        return Vec::new();
    }
    // Still loading the model (503), not listening yet, or no answer: wait while it's running.
    let mut out = Vec::new();
    let Some(p) = JOBS.with(|j| match j.borrow().jobs.get(&job).map(|jb| &jb.kind) {
        Some(Kind::Chat(c)) => c.chain.get(c.idx).cloned(),
        _ => None,
    }) else {
        return out;
    };
    if let Err(why) = crate::builtin::alive() {
        builtin_skip(job, &p, why);
        return check_next(job);
    }
    let waited = JOBS.with(|j| match j.borrow().jobs.get(&job).map(|jb| &jb.kind) {
        Some(Kind::Chat(c)) => c.load_started.map(|t| t.elapsed().as_secs()).unwrap_or(0),
        _ => 0,
    });
    if p.first_reply_secs > 0 && waited >= p.first_reply_secs as u64 {
        builtin_skip(job, &p, format!("It didn't finish loading the model within {}.", ai::duration_words(p.first_reply_secs)));
        return check_next(job);
    }
    let id = JOBS.with(|j| {
        let mut j = j.borrow_mut();
        let id = j.http_id(job, 0);
        if let Some(Job { kind: Kind::Chat(c), sink }) = j.jobs.get_mut(&job) {
            c.http = id;
            if !c.loading_shown {
                c.loading_shown = true;
                out.push((sink.clone(), Event::Progress { phase: "loading".into(), preview: String::new(), model: p.name.clone() }));
            }
        }
        id
    });
    ffi::ai_timer(id, 250);
    out
}

/// Records the folder a model is stored in (nothing for SnipBoard's own folder).
pub fn record_model_folder(model: &str, dir: &std::path::Path) {
    let setting = crate::builtin::folder_setting(dir);
    update_config(|c| match setting {
        Some(f) => {
            c.model_folders.insert(model.to_string(), f);
        }
        None => {
            c.model_folders.remove(model);
        }
    });
}

/// Downloads a catalog model for the built-in engine into `folder` (None = SnipBoard's own models folder, which is
/// made if needed; a folder the person picked must exist). Reports Progress (phase "download", preview
/// "done total") and Done; on success the folder is recorded for the model.
pub fn download(job: i32, model: &str, folder: Option<PathBuf>, sink: Sink) {
    let fail = |m: String| sink(Event::Done { ok: false, text: String::new(), message: m, model: model.to_string() });
    let Some(m) = crate::builtin::catalog(model) else {
        fail("SnipBoard doesn't know that model.".into());
        return;
    };
    let dir = match folder {
        Some(d) => d,
        None => {
            let d = crate::builtin::models_dir();
            if let Err(e) = std::fs::create_dir_all(&d) {
                fail(format!("Couldn't make the folder {}: {e}", d.display()));
                return;
            }
            d
        }
    };
    if !dir.is_dir() {
        fail(format!("There's no folder at {}.", dir.display()));
        return;
    }
    let parts: VecDeque<_> = m.missing(&dir).into();
    let total: u64 = parts.iter().map(|p| p.size).sum();
    let Some(first) = parts.front().copied() else {
        record_model_folder(model, &dir);
        sink(Event::Done { ok: true, text: String::new(), message: "It's already downloaded.".into(), model: model.to_string() });
        return;
    };
    if let Some(free) = crate::builtin::free_space(&dir) {
        if free < total + 200_000_000 {
            fail(format!(
                "There isn't enough free space: the model needs {}, and {} is free in {}.",
                crate::builtin::size_text(total),
                crate::builtin::size_text(free),
                dir.display()
            ));
            return;
        }
    }
    let (part, file) = match new_part(&dir, &first) {
        Ok(f) => f,
        Err(e) => {
            fail(e);
            return;
        }
    };
    use sha2::Digest;
    let d = Download { model: model.to_string(), dir, parts, file, part, hasher: sha2::Sha256::new(), done: 0, before: 0, total, last_progress: None };
    let id = JOBS.with(|j| {
        let mut j = j.borrow_mut();
        j.jobs.insert(job, Job { kind: Kind::Download(Box::new(d)), sink });
        j.http_id(job, 0)
    });
    get_part(id, &first);
}

/// An empty file for a download.
fn new_part(dir: &std::path::Path, p: &crate::builtin::Part) -> Result<(PathBuf, std::fs::File), String> {
    let part = dir.join(format!("{}.part", p.file));
    match std::fs::File::create(&part) {
        Ok(f) => Ok((part, f)),
        Err(e) if e.kind() == std::io::ErrorKind::PermissionDenied => Err(format!("SnipBoard isn't allowed to write in {}. Pick a folder of your own.", dir.display())),
        Err(e) => Err(format!("Couldn't write {}: {e}", part.display())),
    }
}

fn get_part(id: u32, p: &crate::builtin::Part) {
    // (For tests, SNIPBOARD_MODELS_URL is another place with the same files; their checksums are checked all the same.)
    let url = std::env::var("SNIPBOARD_MODELS_URL").map_or_else(|_| p.url.to_string(), |base| format!("{base}/{}", p.file));
    ffi::ai_http_start(id, "GET", &url, &["Accept: */*".to_string()], &[], 30_000, 60_000);
}

fn download_event(job: i32, id: u32, kind: u8, code: i32, status: i32, data: &[u8]) -> Vec<(Sink, Event)> {
    use sha2::Digest;
    use std::io::Write;
    let mut out = Vec::new();
    let mut finished: Option<(bool, String)> = None;
    let mut next = None;
    JOBS.with(|j| {
        let mut j = j.borrow_mut();
        let Some(Job { kind: Kind::Download(d), sink }) = j.jobs.get_mut(&job) else { return };
        match kind {
            0 => {
                if status >= 400 {
                    return;
                }
                ffi::ai_http_activity(id);
                if let Err(e) = d.file.write_all(data) {
                    ffi::ai_http_cancel(id);
                    finished = Some((false, format!("The model couldn't be saved: {e}")));
                    return;
                }
                d.hasher.update(data);
                d.done += data.len() as u64;
                let now = Instant::now();
                if d.last_progress.is_none_or(|t| now.duration_since(t).as_millis() >= 250) {
                    d.last_progress = Some(now);
                    out.push((sink.clone(), Event::Progress { phase: "download".into(), preview: format!("{} {}", d.before + d.done, d.total), model: d.model.clone() }));
                }
            }
            1 => {
                if code != 0 || status >= 400 || status == 0 {
                    let why = if status >= 400 { format!("the server answered {status}") } else { "the connection failed".to_string() };
                    finished = Some((false, format!("The download didn't finish ({why}). Check the internet connection and try again.")));
                    return;
                }
                let _ = d.file.flush();
                let digest = std::mem::take(&mut d.hasher).finalize();
                let hex: String = digest.iter().map(|b| format!("{b:02x}")).collect();
                let Some(p) = d.parts.pop_front() else { return };
                if d.done != p.size || hex != p.sha256 {
                    finished = Some((false, "The downloaded file was damaged (its checksum didn't match), so it was deleted. Try again.".into()));
                    return;
                }
                if let Err(e) = std::fs::rename(&d.part, d.dir.join(p.file)) {
                    finished = Some((false, format!("The model couldn't be saved: {e}")));
                    return;
                }
                d.before += p.size;
                d.done = 0;
                if let Some(p) = d.parts.front().copied() {
                    match new_part(&d.dir, &p) {
                        Ok((part, file)) => {
                            (d.part, d.file) = (part, file);
                            next = Some(p);
                        }
                        Err(e) => finished = Some((false, e)),
                    }
                    return;
                }
                finished = Some((true, format!("Downloaded and checked ({}).", crate::builtin::size_text(d.total))));
            }
            _ => finished = Some((false, "The download stopped: nothing arrived for a minute. Try again.".into())),
        }
    });
    if let Some(p) = next {
        let id = JOBS.with(|j| j.borrow_mut().http_id(job, 0));
        get_part(id, &p);
    }
    if let Some((ok, message)) = finished {
        if let Some(Job { kind: Kind::Download(d), sink }) = JOBS.with(|j| j.borrow_mut().jobs.remove(&job)) {
            if ok {
                record_model_folder(&d.model, &d.dir);
            } else {
                let _ = std::fs::remove_file(&d.part);
            }
            out.push((sink, Event::Done { ok, text: String::new(), message, model: d.model.clone() }));
        }
    }
    out
}

/// Called by cpp/ai_helper.cpp for every piece of every request (and when an ai_timer wait ends).
pub fn ai_http_event(id: u32, kind: u8, code: i32, status: i32, data: &[u8]) {
    let Some((job, slot)) = JOBS.with(|j| j.borrow().http.get(&id).copied()) else { return };
    if kind != 0 {
        JOBS.with(|j| j.borrow_mut().http.remove(&id));
    }
    let which = JOBS.with(|j| match j.borrow().jobs.get(&job).map(|jb| &jb.kind) {
        Some(Kind::Detect(_)) => 0,
        Some(Kind::Download(_)) => 2,
        Some(Kind::Fetch(_)) => 3,
        _ => 1,
    });
    let out = match which {
        0 => detect_event(job, slot, id, kind, code, status, data),
        2 => download_event(job, id, kind, code, status, data),
        3 => {
            fetch_event(job, id, kind, code, status, data);
            return;
        }
        _ => chat_event(job, id, kind, code, status, data),
    };
    emit(out);
}

fn detect_event(job: i32, slot: usize, id: u32, kind: u8, code: i32, status: i32, data: &[u8]) -> Vec<(Sink, Event)> {
    let mut out = Vec::new();
    if kind == 0 {
        ffi::ai_http_activity(id);
    }
    JOBS.with(|j| {
        let mut j = j.borrow_mut();
        let done = {
            let Some(Job { kind: Kind::Detect(d), .. }) = j.jobs.get_mut(&job) else { return };
            match kind {
                0 => {
                    if d.bodies[slot].len() < 4 << 20 {
                        d.bodies[slot].extend_from_slice(data);
                    }
                }
                1 => d.probes[slot] = Some(ProbeResult { code, status, body: std::mem::take(&mut d.bodies[slot]), timed_out: false }),
                _ => d.probes[slot] = Some(ProbeResult { code: 4, status: 0, body: Vec::new(), timed_out: true }),
            }
            d.probes.iter().all(|p| p.is_some())
        };
        if done {
            if let Some(Job { kind: Kind::Detect(d), sink }) = j.jobs.remove(&job) {
                let probes: Vec<ProbeResult> = d.probes.into_iter().map(|p| p.unwrap_or_default()).collect();
                let r = ai::detect(&d.base, &probes);
                out.push((sink, Event::Detected(serde_json::to_string(&r).unwrap_or_default())));
            }
        }
    });
    out
}

fn chat_event(job: i32, id: u32, kind: u8, code: i32, status: i32, data: &[u8]) -> Vec<(Sink, Event)> {
    let checking = JOBS.with(|j| matches!(j.borrow().jobs.get(&job).map(|jb| &jb.kind), Some(Kind::Chat(c)) if matches!(c.stage, Stage::Checking) && c.http == id));
    if checking {
        return check_event(job, id, kind, code, status);
    }
    let mut out = Vec::new();
    let mut finished = false;
    let mut again = false;
    JOBS.with(|j| {
        let mut j = j.borrow_mut();
        let Some(Job { kind: Kind::Chat(c), sink }) = j.jobs.get_mut(&job) else { return };
        if c.http != id {
            return;
        }
        let p = c.chain[c.idx].clone();
        if kind == 0 && c.compare.is_some() {
            // Test's second run only needs to see how the reply starts: thinking, or straight to the answer.
            c.reader.feed(data);
            let thinks = c.reader.thinking_chars > 0;
            let answers = ai::clean_answer(&c.reader.content).chars().count() >= 20;
            if thinks || answers || c.reader.error.is_some() {
                ffi::ai_http_cancel(id);
                let verdict = if c.reader.error.is_some() { None } else { Some(thinks) };
                out.push((sink.clone(), test_verdict(c, &p, verdict)));
                finished = true;
            } else {
                ffi::ai_http_activity(id);
            }
            return;
        }
        if kind != 0 && c.compare.is_some() {
            // It ended (or timed out) before showing either: report the first run as it was.
            let thinks = if kind == 1 && c.reader.error.is_none() && c.reader.thinking_chars > 0 { Some(true) } else { None };
            out.push((sink.clone(), test_verdict(c, &p, thinks)));
            finished = true;
            return;
        }
        match kind {
            0 => {
                let progress = c.reader.feed(data);
                if p.engine == "builtin" {
                    crate::builtin::touch();
                    if crate::builtin::looping(&c.reader.content) {
                        ffi::ai_http_cancel(id);
                        out.push((
                            sink.clone(),
                            Event::Done {
                                ok: false,
                                text: String::new(),
                                message: "The built-in model got stuck repeating itself, so it was stopped. Try again, or word the request differently.".into(),
                                model: p.name.clone(),
                            },
                        ));
                        finished = true;
                        return;
                    }
                }
                if progress.alive {
                    ffi::ai_http_activity(id);
                    let now = Instant::now();
                    c.first_token.get_or_insert(now);
                    if c.first_answer.is_none() && c.reader.phase() == "writing" {
                        c.first_answer = Some(now);
                    }
                    let phase = c.reader.phase().to_string();
                    let due = c.last_progress.is_none_or(|t| now.duration_since(t).as_millis() >= 150) || phase != c.last_phase;
                    if due {
                        c.last_progress = Some(now);
                        c.last_phase = phase.clone();
                        out.push((sink.clone(), Event::Progress { phase, preview: c.reader.preview(), model: p.name.clone() }));
                    }
                }
                if let Some(e) = c.reader.error.clone() {
                    // The server reported a problem in the middle of the stream: stop here.
                    ffi::ai_http_cancel(id);
                    out.push((sink.clone(), Event::Done { ok: false, text: String::new(), message: stream_error(&p, 0, 500, &e), model: p.name.clone() }));
                    finished = true;
                }
            }
            1 => {
                c.reader.finish();
                match chat_result(c, &p, code, status) {
                    Outcome::Done(ev) => {
                        out.push((sink.clone(), ev));
                        finished = true;
                    }
                    Outcome::Again => again = true,
                }
            }
            2 => {
                let limit = ai::duration_words(p.first_reply_secs);
                out.push((
                    sink.clone(),
                    Event::Done {
                        ok: false,
                        text: String::new(),
                        message: format!("“{}” didn't start answering within {limit}. It may still be loading the model, or be busy. You can give it longer in Settings > AI (Wait for the first reply).", p.name),
                        model: p.name.clone(),
                    },
                ));
                finished = true;
            }
            _ => {
                let limit = ai::duration_words(p.quiet_secs);
                let what = if c.reader.phase() == "thinking" { "while thinking" } else { "partway through its answer" };
                out.push((
                    sink.clone(),
                    Event::Done {
                        ok: false,
                        text: String::new(),
                        message: format!("“{}” went quiet for {limit} {what}, so it was stopped. You can allow longer pauses in Settings > AI (Stop if it goes quiet for).", p.name),
                        model: p.name.clone(),
                    },
                ));
                finished = true;
            }
        }
    });
    if finished {
        JOBS.with(|j| j.borrow_mut().jobs.remove(&job));
    }
    if again {
        start_request(job);
    }
    out
}

/// The reachability check answered (or didn't): send the request, or try the next model.
fn check_event(job: i32, id: u32, kind: u8, code: i32, status: i32) -> Vec<(Sink, Event)> {
    if kind == 0 {
        ffi::ai_http_activity(id);
        return Vec::new();
    }
    let builtin = JOBS.with(|j| matches!(j.borrow().jobs.get(&job).map(|jb| &jb.kind), Some(Kind::Chat(c)) if c.chain.get(c.idx).is_some_and(|p| p.engine == "builtin")));
    if builtin {
        return builtin_check(job, if kind == 1 { code } else { 4 }, status);
    }
    // Anything the server answered (even an error page) means it can be reached.
    let reachable = kind == 1 && (code == 0 || status >= 200);
    let next = JOBS.with(|j| {
        let mut j = j.borrow_mut();
        let Some(Job { kind: Kind::Chat(c), .. }) = j.jobs.get_mut(&job) else { return None };
        let p = c.chain[c.idx].clone();
        if !reachable {
            c.skipped.push((p.name.clone(), ai::connection_problem(&p.endpoint, code, status, kind != 1, &[])));
            c.idx += 1;
            c.retried = false;
            return Some(false);
        }
        Some(true)
    });
    match next {
        None => Vec::new(),
        Some(false) => check_next(job),
        Some(true) => {
            start_request(job);
            Vec::new()
        }
    }
}

fn refused_key(p: &Profile) -> String {
    format!("{} {}", p.endpoint, p.model)
}

/// Sends the current model's request (again, after a refusal or for Test's second run).
fn start_request(job: i32) {
    let started = JOBS.with(|j| {
        let mut j = j.borrow_mut();
        let id = j.http_id(job, 0);
        let Some(Job { kind: Kind::Chat(c), .. }) = j.jobs.get_mut(&job) else { return None };
        let mut p = c.chain[c.idx].clone();
        if c.compare.is_some() {
            // Test's second run: the same request with Thinking left to the model.
            p.thinking = "default".into();
        }
        let (no_switch, no_sampling) = REFUSED.with(|r| r.borrow().get(&refused_key(&p)).copied().unwrap_or_default());
        c.no_tools = NO_TOOLS.with(|n| n.borrow().contains(&refused_key(&p)));
        let temperature = match &c.ask {
            Ask::Transform(w) if w.tools && !c.no_tools => w.temperature.min(ai::EXACT),
            Ask::Transform(w) => w.temperature,
            Ask::Test => ai::BALANCED,
        };
        let mut sampling = Sampling::for_text(temperature, 0);
        if no_sampling {
            sampling.temperature = None;
            sampling.max_tokens = None;
        }
        sampling.send_switch = !no_switch;
        let req = match &c.ask {
            Ask::Transform(w) if w.tools && c.no_tools => ai::transform_request(&p, &c.key, &Work { tools: false, ..w.clone() }, &sampling),
            Ask::Transform(w) => ai::transform_request(&p, &c.key, w, &sampling),
            Ask::Test => ai::test_request(&p, &c.key, &sampling),
        };
        c.stage = Stage::Streaming;
        c.reader = StreamReader::new(&req.protocol);
        c.started = Instant::now();
        c.first_token = None;
        c.first_answer = None;
        c.last_phase.clear();
        c.http = id;
        Some((id, req, p))
    });
    if let Some((id, req, p)) = started {
        start_http(id, &req, p.first_reply_secs.saturating_mul(1000), p.quiet_secs.saturating_mul(1000));
    }
}

/// What to do when a request ends.
enum Outcome {
    Done(Event),
    /// Send the request again (`start_request`): after a refusal, or for Test's second run.
    Again,
}

fn stream_error(p: &Profile, code: i32, status: i32, server: &str) -> String {
    let lower = server.to_lowercase();
    if lower.contains("not found") && (lower.contains("model") || status == 404) {
        return format!("{} doesn't have the model “{}”. Pick another one in the model's setup (Settings > AI).", ai::host_of(&p.endpoint), p.model);
    }
    if status == 400 && p.thinking != "default" && ai::switch_rejected(server) {
        return format!(
            "“{}” didn't accept the thinking switch ({server}). Change or clear the switch in the model's setup (Settings > AI), or set Thinking to “Model default”.",
            p.name
        );
    }
    let body = serde_json::json!({"error": server}).to_string();
    ai::connection_problem(&p.endpoint, code, status, false, body.as_bytes())
}

fn chat_result(c: &mut Chat, p: &Profile, code: i32, status: i32) -> Outcome {
    let fail = |message: String| Outcome::Done(Event::Done { ok: false, text: String::new(), message, model: p.name.clone() });
    let offered = matches!(&c.ask, Ask::Transform(w) if w.tools) && !c.no_tools;
    // The server or model refused the list of tools: ask for new words only.
    if offered && matches!(status, 400 | 404 | 422 | 500 | 501) {
        let said = c.reader.error.as_deref().unwrap_or(&c.reader.other);
        if crate::format::matches(said, r"\btools?\b|tool_choice|function call") {
            NO_TOOLS.with(|n| n.borrow_mut().insert(refused_key(p)));
            return Outcome::Again;
        }
    }
    // A "bad request" naming the thinking switch or the sampling settings: try once more without them, and leave
    // them out for this model from now on.
    if status == 400 && !c.retried {
        let server = c.reader.error.clone().unwrap_or_else(|| c.reader.other.clone());
        let (switch, sampling) = ai::rejected_parts(&ai::server_error_text(server.as_bytes()).to_string());
        let (switch, sampling) = if switch || sampling { (switch, sampling) } else { ai::rejected_parts(&server) };
        let switch = switch && p.thinking != "default";
        if switch || sampling {
            REFUSED.with(|r| {
                let mut r = r.borrow_mut();
                let e = r.entry(refused_key(p)).or_default();
                e.0 |= switch;
                e.1 |= sampling;
            });
            if switch {
                c.notes.push(format!("{} didn't accept the thinking switch, so it was sent without it.", ai::engine_title(&p.engine)));
            }
            c.retried = true;
            return Outcome::Again;
        }
    }
    if let Some(e) = &c.reader.error {
        return fail(stream_error(p, code, status, e));
    }
    if status >= 400 || (code != 0 && status == 0) {
        if code != 0 && status == 0 && !c.reader.content.is_empty() {
            return fail(format!("The connection to {} was lost before the answer was finished.", ai::host_of(&p.endpoint)));
        }
        if status >= 400 {
            return fail(stream_error(p, code, status, &c.reader.other));
        }
        return fail(ai::connection_problem(&p.endpoint, code, status, false, c.reader.other.as_bytes()));
    }
    let mut answer = ai::clean_answer(&c.reader.content);
    if p.engine == "builtin" {
        answer = crate::builtin::trim_line_ends(&answer);
    }
    let thought_ms = match (c.first_token, c.first_answer) {
        (Some(t), Some(a)) if c.reader.thinking_chars > 0 => a.duration_since(t).as_millis() as u64,
        (Some(t), None) if c.reader.thinking_chars > 0 => t.elapsed().as_millis() as u64,
        _ => 0,
    };
    let total_ms = c.started.elapsed().as_millis() as u64;
    let mut notes = c.notes.clone();
    if let Some((n, _)) = c.skipped.first() {
        notes.insert(0, format!("“{n}” couldn't be reached, so “{}” answered.", p.name));
    }
    if c.reader.cut_off {
        notes.push("The answer reached the length limit, so it may be cut short.".into());
    }
    let done = |text: String, message: String| Outcome::Done(Event::Done { ok: true, text, message, model: p.name.clone() });
    match &c.ask {
        Ask::Test => {
            if answer.is_empty() {
                let m = if c.reader.thinking_chars > 0 {
                    format!("It answered, but only with thinking ({} of it) and no reply. Set Thinking to Off, or allow it more time.", ai::seconds_words(thought_ms))
                } else {
                    "It answered, but with no text at all. Check that the model is a chat model.".to_string()
                };
                return fail(m);
            }
            let mut m = format!("It works. {} answered in {}", ai::engine_title(&p.engine), ai::seconds_words(total_ms));
            if c.reader.thinking_chars > 0 {
                if p.thinking == "off" && !c.notes.iter().any(|n| n.contains("thinking switch")) {
                    m.push_str(&format!(
                        ", but it still thought for {} even though Thinking is Off, so the off switch didn't work for this model.",
                        ai::seconds_words(thought_ms)
                    ));
                    if let Some(h) = ai::family_hint(&p.model, &p.engine) {
                        m.push_str(&format!(" {}", h.text));
                    }
                    return done(answer, join_notes(m, &notes));
                }
                m.push_str(&format!(" (it thought for {} first).", ai::seconds_words(thought_ms)));
            } else if p.thinking == "off" && !c.notes.iter().any(|n| n.contains("thinking switch")) {
                // It didn't think. Was that the switch, or doesn't this model think anyway? A second run without
                // the switch, stopped as soon as it shows which, tells.
                m.push_str(" with thinking off.");
                c.compare = Some((answer, total_ms));
                c.notes = vec![join_notes(m, &notes)];
                return Outcome::Again;
            } else {
                m.push('.');
            }
            done(answer.clone(), join_notes(format!("{m} {}", rewrite_quote(&answer)), &notes))
        }
        Ask::Transform(w) => {
            let calls = if offered { c.reader.calls() } else { Vec::new() };
            if !calls.is_empty() {
                return Outcome::Done(Event::Calls { calls, notes, profile: Box::new(p.clone()) });
            }
            if answer.is_empty() {
                return fail(if c.reader.thinking_chars > 0 {
                    "The model only thought and gave no answer. Try again, or set Thinking to Off in the model's setup (Settings > AI).".into()
                } else if c.reader.cut_off {
                    "The answer reached the length limit before any text came.".into()
                } else {
                    "The model returned nothing. Try rewording the request.".into()
                });
            }
            if offered {
                notes.push("The model wrote text instead of using the formatting tools, so check the words.".into());
            } else if w.tools {
                notes.push(format!("“{}” can't use formatting tools, so only the words could change.", p.name));
            }
            done(answer, notes.join(" "))
        }
    }
}

fn join_notes(m: String, notes: &[String]) -> String {
    std::iter::once(m).chain(notes.iter().cloned()).collect::<Vec<_>>().join(" ")
}

/// “I am unable to attend…” for Test's message.
fn rewrite_quote(answer: &str) -> String {
    let one_line = answer.split_whitespace().collect::<Vec<_>>().join(" ");
    let short: String = one_line.chars().take(60).collect();
    let more = if one_line.chars().count() > 60 { "…" } else { "" };
    format!("Its rewrite: “{short}{more}”")
}

/// Test's final message after the second run: `thinks` says whether the model thought without the switch (None:
/// couldn't tell).
fn test_verdict(c: &Chat, p: &Profile, thinks: Option<bool>) -> Event {
    let (answer, _) = c.compare.clone().unwrap_or_default();
    let first = c.notes.first().cloned().unwrap_or_default();
    let verdict = match thinks {
        Some(true) => " Without the switch this model thinks before answering, so the switch saves that time.",
        Some(false) => " This model doesn't think on its own, so the switch makes no difference to it.",
        None => "",
    };
    let message = format!("{first}{verdict} {}", rewrite_quote(&answer));
    Event::Done { ok: true, text: answer, message, model: p.name.clone() }
}

// ---- Command-line checks (hidden): `--ai-detect <address>` and `--ai-ask <address> <model> <instruction>` ----

/// Runs a detection or a request without any window and prints what happens (for tests and troubleshooting).
/// The key comes from SNIPBOARD_AI_KEY. Options: --engine <e> (skips detection), --thinking off|on|default,
/// --first <secs>, --quiet <secs>, --switch <json>, --prompt-switch <text>, --temperature <t>, --backup <address>
/// <model>; the text comes from standard input. `--ai-ask … --picture <file>`: the request is about a picture, and the
/// text is what was read from it. `--ai-format` (the same options, and --pictures <address> <model>) may change the
/// text's look too, and prints the finished tile as JSON.
pub fn command_line(mode: &str, args: Vec<String>) -> i32 {
    if std::env::var_os("DISPLAY").is_none() && std::env::var_os("QT_QPA_PLATFORM").is_none() {
        // SAFETY: called at start, before any thread exists.
        unsafe { std::env::set_var("QT_QPA_PLATFORM", "offscreen") };
    }
    ffi::app_create();
    // The saved settings say where downloaded models are.
    ensure_config();
    let key = std::env::var("SNIPBOARD_AI_KEY").unwrap_or_default();
    let mut pos = Vec::new();
    let mut p = Profile { id: "cli".into(), ..Default::default() };
    let mut engine = String::new();
    let mut switch = None;
    let mut temperature = ai::BALANCED;
    let (mut picture, mut backup) = (None, None);
    let mut it = args.into_iter();
    while let Some(a) = it.next() {
        match a.as_str() {
            "--engine" => engine = it.next().unwrap_or_default(),
            "--thinking" => p.thinking = it.next().unwrap_or_default(),
            "--first" => p.first_reply_secs = it.next().and_then(|v| v.parse().ok()).unwrap_or(120),
            "--quiet" => p.quiet_secs = it.next().and_then(|v| v.parse().ok()).unwrap_or(60),
            "--switch" => switch = it.next(),
            "--prompt-switch" => p.prompt_switch = it.next().unwrap_or_default(),
            "--temperature" => temperature = it.next().and_then(|v| v.parse().ok()).unwrap_or(ai::BALANCED),
            "--picture" => picture = it.next(),
            "--backup" => backup = Some((it.next().unwrap_or_default(), it.next().unwrap_or_default())),
            "--pictures" => {
                let endpoint = ai::normalize_endpoint(&it.next().unwrap_or_default()).unwrap_or_default();
                let s = crate::pictures::PictureServer { endpoint, model: it.next().unwrap_or_default(), has_key: false };
                // For this run only: nothing is saved.
                CONFIG.with(|c| c.borrow_mut().as_mut().map(|c| c.0.pictures = Some(s)));
            }
            _ => pos.push(a),
        }
    }
    // "builtin" as the address means the built-in model (its model: a catalog id or a GGUF file's path).
    let builtin = pos.first().map(String::as_str) == Some("builtin") || mode == "download";
    let base = if builtin {
        String::new()
    } else {
        match ai::normalize_endpoint(pos.first().map(String::as_str).unwrap_or("")) {
            Ok(b) => b,
            Err(e) => {
                eprintln!("{e}");
                return 2;
            }
        }
    };
    let status = Rc::new(RefCell::new(1));
    let st = status.clone();
    // Set when the job has finished; it can finish before the event loop starts (a missing built-in model), and
    // quitting then would be lost.
    let done = Rc::new(std::cell::Cell::new(false));
    let fin = done.clone();
    let last_pct = Rc::new(RefCell::new(-1i64));
    let tile: Rc<RefCell<Option<crate::ai_format::SharedTile>>> = Rc::new(RefCell::new(None));
    let shown = if mode == "format" { Some(tile.clone()) } else { None };
    let begun = Instant::now();
    let quit_sink: Sink = Rc::new(move |ev: Event| match ev {
        Event::Progress { phase, preview, model } if phase == "download" => {
            let n: Vec<f64> = preview.split(' ').filter_map(|v| v.parse().ok()).collect();
            if let [done, total] = n[..] {
                let pct = (done / total.max(1.0) * 100.0) as i64;
                if pct / 5 != *last_pct.borrow() / 5 {
                    *last_pct.borrow_mut() = pct;
                    eprintln!("[{model}] downloaded {pct}%");
                }
            }
        }
        Event::Progress { phase, preview, model } => eprintln!("[{model}] {phase}: {preview}"),
        Event::Detected(json) => {
            println!("{json}");
            *st.borrow_mut() = 0;
            fin.set(true);
            ffi::app_quit();
        }
        Event::Done { ok, text, message, model } => {
            if ok {
                match shown.as_ref().and_then(|t| t.borrow().clone()) {
                    Some(t) => {
                        let t = t.borrow();
                        println!("{}", t.editor.result_json(t.calls.as_deref(), &message, begun.elapsed().as_secs_f64()));
                    }
                    None => println!("{text}"),
                }
                if !message.is_empty() {
                    eprintln!("[{model}] {message}");
                }
                *st.borrow_mut() = 0;
            } else {
                eprintln!("[{model}] FAILED: {message}");
            }
            fin.set(true);
            ffi::app_quit();
        }
        Event::Calls { .. } => {}
    });
    if mode == "detect" {
        detect(reserve_job(), &base, &key, quit_sink);
    } else if mode == "download" {
        let Some(model) = pos.first() else {
            eprintln!("Usage: snipboard --ai-download <model id> [folder]");
            return 2;
        };
        let folder = match pos.get(1).map(|f| crate::builtin::folder_from_input(f)) {
            Some(Err(e)) => {
                eprintln!("{e}");
                return 2;
            }
            Some(Ok(f)) => Some(f),
            None => None,
        };
        download(reserve_job(), model, folder, quit_sink);
    } else {
        let (Some(model), Some(instruction)) = (pos.get(1), pos.get(2)) else {
            eprintln!("Usage: snipboard --ai-ask <address> <model> <instruction> [options] < text");
            return 2;
        };
        let mut text = String::new();
        if instruction != "--test" {
            let _ = std::io::Read::read_to_string(&mut std::io::stdin(), &mut text);
        }
        p.endpoint = base.clone();
        p.engine = if builtin { "builtin".into() } else if engine.is_empty() { "openai".into() } else { engine };
        p.model = model.clone();
        p.name = model.clone();
        p.off_switch = switch.unwrap_or_default();
        p.sanitize();
        // The key is given directly (SNIPBOARD_AI_KEY), not read from the wallet.
        set_key_override("cli", Some(key.clone()));
        let mut chain = vec![p.clone()];
        if let Some((address, model)) = backup {
            let engine = if address == "builtin" { "builtin".into() } else { "openai".into() };
            chain.push(Profile { id: "backup".into(), endpoint: ai::normalize_endpoint(&address).unwrap_or_default(), name: model.clone(), model, engine, ..p });
        }
        if instruction == "--test" {
            chat(reserve_job(), chain, Ask::Test, quit_sink);
        } else {
            let text = text.trim_matches('\n').to_string();
            let t = Rc::new(RefCell::new(crate::ai_format::Tile { editor: crate::restyle::editor(&text, None, false, if mode == "format" { instruction } else { "" }), calls: None }));
            *tile.borrow_mut() = Some(t.clone());
            let picture = picture.and_then(|f| std::fs::read(f).ok());
            let work = Work { instruction: instruction.clone(), text, temperature, ..Default::default() };
            crate::ai_format::run(reserve_job(), chain, t, work, picture, quit_sink);
        }
    }
    if !done.get() {
        ffi::app_exec();
    }
    crate::builtin::shutdown();
    let code = *status.borrow();
    code
}

/// `snipboard --ai-move-model <model id> <folder>` (for tests): moves a downloaded model like Change… does.
pub fn move_command(args: Vec<String>) -> i32 {
    let (Some(model), Some(folder)) = (args.first(), args.get(1)) else {
        eprintln!("Usage: snipboard --ai-move-model <model id> <folder>");
        return 2;
    };
    ensure_config();
    let to = match crate::builtin::folder_from_input(folder) {
        Ok(f) => f,
        Err(e) => {
            eprintln!("FAILED: {e}");
            return 1;
        }
    };
    let mut last = 0;
    match crate::builtin::move_model(0, model, &to, |done, total| {
        let pct = done * 100 / total.max(1);
        if pct / 10 != last / 10 {
            last = pct;
            eprintln!("[{model}] copied {pct}%");
        }
    }) {
        Ok(msg) => {
            record_model_folder(model, &to);
            println!("{msg}");
            0
        }
        Err(e) => {
            eprintln!("FAILED: {e}");
            1
        }
    }
}
