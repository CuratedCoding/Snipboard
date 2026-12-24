//! The AI feature as seen from QML: the model profiles and saved actions (Settings > AI), detection and the Test
//! button (the model setup window), and requests from the clipboard's AI box. The work happens in `ai_run`.

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        #[qobject]
        #[qml_element]
        /// JSON: {showButton, profiles, actions, lastProfile, presets, limits, engines, freedom, freeTemperature}.
        #[qproperty(QString, config)]
        type Ai = super::AiRust;
    }

    unsafe extern "RustQt" {
        /// A request is on its way: phase "connecting", "thinking" or "writing", the end of the answer so far.
        #[qsignal]
        fn progress(self: Pin<&mut Ai>, request: i32, phase: QString, preview: QString, model: QString);
        /// A request from the AI box finished; `item` is the new tile's id when it worked.
        #[qsignal]
        fn finished(self: Pin<&mut Ai>, request: i32, ok: bool, message: QString, item: QString, model: QString);
        /// Detection finished: JSON of ai::Detection.
        #[qsignal]
        fn detected(self: Pin<&mut Ai>, request: i32, result: QString);
        /// The Test button's request finished.
        #[qsignal]
        fn tested(self: Pin<&mut Ai>, request: i32, ok: bool, message: QString);
        /// A built-in model's download: bytes so far of the total.
        #[qsignal]
        #[cxx_name = "downloadProgress"]
        fn download_progress(self: Pin<&mut Ai>, request: i32, done: f64, total: f64);
        /// A built-in model's download finished (or failed, or was damaged).
        #[qsignal]
        #[cxx_name = "downloadFinished"]
        fn download_finished(self: Pin<&mut Ai>, request: i32, ok: bool, message: QString);

        /// The picture server's test finished; `picture` is a data: address.
        #[qsignal]
        #[cxx_name = "picturesTested"]
        fn pictures_tested(self: Pin<&mut Ai>, request: i32, ok: bool, message: QString, picture: QString);

        #[qinvokable]
        fn refresh(self: Pin<&mut Ai>);
        #[qinvokable]
        #[cxx_name = "setShowButton"]
        fn set_show_button(self: Pin<&mut Ai>, on: bool);
        /// Saves a profile (new when its id is empty). `key_changed`: `key` replaces the saved key ("" removes it).
        /// Returns JSON {ok, id, error}.
        #[qinvokable]
        #[cxx_name = "saveProfile"]
        fn save_profile(self: Pin<&mut Ai>, json: &QString, key: &QString, key_changed: bool) -> QString;
        #[qinvokable]
        #[cxx_name = "removeProfile"]
        fn remove_profile(self: Pin<&mut Ai>, id: &QString);
        #[qinvokable]
        #[cxx_name = "moveProfile"]
        fn move_profile(self: Pin<&mut Ai>, id: &QString, delta: i32);
        #[qinvokable]
        #[cxx_name = "setLastProfile"]
        fn set_last_profile(self: Pin<&mut Ai>, id: &QString);
        #[qinvokable]
        #[cxx_name = "saveAction"]
        fn save_action(self: Pin<&mut Ai>, json: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "removeAction"]
        fn remove_action(self: Pin<&mut Ai>, id: &QString);
        #[qinvokable]
        #[cxx_name = "moveAction"]
        fn move_action(self: Pin<&mut Ai>, id: &QString, delta: i32);
        /// JSON {ok, base, error} for what the person typed.
        #[qinvokable]
        fn normalize(self: &Ai, url: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "defaultSwitch"]
        fn default_switch(self: &Ai, engine: &QString) -> QString;
        /// JSON {text, switch, prompt}, or "" when no family hint is known.
        #[qinvokable]
        fn hint(self: &Ai, model: &QString, engine: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "validSwitch"]
        fn valid_switch(self: &Ai, text: &QString) -> bool;
        /// Starts detection; the answer comes as `detected`. `key` "" with `profile_id` uses that profile's key.
        #[qinvokable]
        fn detect(self: Pin<&mut Ai>, url: &QString, key: &QString, profile_id: &QString) -> i32;
        /// Tests an unsaved profile (JSON); `key_changed` as in saveProfile. The answer comes as `tested`.
        #[qinvokable]
        fn test(self: Pin<&mut Ai>, json: &QString, key: &QString, key_changed: bool) -> i32;
        /// Applies `instruction` to a tile's text with a profile (and its backups). The answer comes as `finished`.
        #[qinvokable]
        /// `temperature` below 0 means the one for typed instructions (Balanced).
        fn run(self: Pin<&mut Ai>, profile_id: &QString, item_id: &QString, instruction: &QString, temperature: f64) -> i32;
        #[qinvokable]
        fn cancel(self: Pin<&mut Ai>, request: i32);
        /// Saves the picture server; "" in `key` keeps the saved key (unless the address is another server's).
        /// Returns JSON {ok, error}.
        #[qinvokable]
        #[cxx_name = "savePictures"]
        fn save_pictures(self: Pin<&mut Ai>, url: &QString, model: &QString, key: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "removePictures"]
        fn remove_pictures(self: Pin<&mut Ai>);
        /// Makes a picture with what's typed. The answer comes as picturesTested.
        #[qinvokable]
        #[cxx_name = "testPictures"]
        fn test_pictures(self: Pin<&mut Ai>, url: &QString, model: &QString, key: &QString) -> i32;
        /// Whether a key would be sent to this address without encryption.
        #[qinvokable]
        #[cxx_name = "isOpen"]
        fn is_open(self: &Ai, url: &QString) -> bool;
        #[qinvokable]
        #[cxx_name = "helpUrl"]
        fn help_url(self: &Ai) -> QString;
        #[qinvokable]
        #[cxx_name = "limitTitle"]
        fn limit_title(self: &Ai, secs: i32) -> QString;
        /// Downloads a built-in model (a catalog id). The answer comes as downloadProgress and downloadFinished.
        #[qinvokable]
        fn download(self: Pin<&mut Ai>, model: &QString, folder: &QString) -> i32;

        /// Makes SnipBoard's own models folder (if needed) and returns its path, where the folder picker opens.
        #[qinvokable]
        #[cxx_name = "prepareModelsFolder"]
        fn prepare_models_folder(self: &Ai) -> QString;

        /// Opens the folder picker in `start`. The answer comes as folderPicked with the returned request number.
        #[qinvokable]
        #[cxx_name = "pickFolder"]
        fn pick_folder(self: Pin<&mut Ai>, title: &QString, start: &QString) -> i32;
        /// `folder` is a path, or "" when the picker was cancelled.
        #[qsignal]
        #[cxx_name = "folderPicked"]
        fn folder_picked(self: Pin<&mut Ai>, request: i32, folder: QString);

        /// Moves a downloaded model into another folder (a file:// address or a typed path). Reports through
        /// downloadProgress and downloadFinished with the returned request number.
        #[qinvokable]
        #[cxx_name = "moveModel"]
        fn move_model(self: Pin<&mut Ai>, model: &QString, folder: &QString) -> i32;
        /// Deletes a downloaded built-in model's file.
        #[qinvokable]
        #[cxx_name = "removeDownload"]
        fn remove_download(self: Pin<&mut Ai>, model: &QString);
        /// JSON {ok, path, title, error} for a model file the person chose (a file:// URL or a path).
        #[qinvokable]
        #[cxx_name = "checkModelFile"]
        fn check_model_file(self: &Ai, url: &QString) -> QString;
    }

    impl cxx_qt::Threading for Ai {}
    impl cxx_qt::Initialize for Ai {}
}

use core::pin::Pin;
use std::rc::Rc;

use chrono::Utc;
use cxx_qt::Threading;
use cxx_qt_lib::QString;
use serde_json::json;

use crate::ai::{self, Action, Profile};
use crate::ai_run::{self, Ask, Event, Sink};
use crate::ai::Work;
use crate::ai_format::{self, Tile};
use crate::clip::model::{ClipItem, ClipKind, HTML, PNG};
use crate::pictures::{self, PictureServer};
use crate::qt_clipboard::qt_image_info;
use crate::state;

thread_local! {
    /// The open folder pickers' answers, by request number.
    static PICKS: std::cell::RefCell<std::collections::HashMap<u32, Box<dyn FnOnce(String)>>> = Default::default();
}

/// Called by cpp/snip_helper.cpp when a folder picker closes.
pub fn folder_picked(id: u32, path: &str) {
    if let Some(answer) = PICKS.with(|p| p.borrow_mut().remove(&id)) {
        answer(path.to_string());
    }
}

#[derive(Default)]
pub struct AiRust {
    config: QString,
}

impl cxx_qt::Initialize for qobject::Ai {
    fn initialize(self: Pin<&mut Self>) {
        self.refresh();
    }
}

fn qs(s: &str) -> QString {
    QString::from(s)
}

fn new_id() -> String {
    uuid::Uuid::new_v4().simple().to_string()[..12].to_string()
}

impl qobject::Ai {
    pub fn refresh(self: Pin<&mut Self>) {
        let c = ai_run::config();
        let profiles: Vec<serde_json::Value> = c
            .profiles
            .iter()
            .enumerate()
            .map(|(i, p)| {
                let mut v = serde_json::to_value(p).unwrap_or_default();
                v["summary"] = json!(p.summary());
                v["main"] = json!(i == 0);
                v["engineTitle"] = json!(ai::engine_title(&p.engine));
                v["where"] = json!(if p.engine == "builtin" {
                    if crate::builtin::is_downloaded(&p.model) { "Runs on this computer".to_string() } else { "Runs on this computer · its model isn't downloaded yet".to_string() }
                } else {
                    p.endpoint.clone()
                });
                v
            })
            .collect();
        let v = json!({
            "showButton": state::settings().clipboard_show_ai,
            "profiles": profiles,
            "actions": c.actions,
            "lastProfile": if c.profile(&c.last_profile).is_some() { c.last_profile.clone() } else { c.profiles.first().map(|p| p.id.clone()).unwrap_or_default() },
            "presets": ai::PRESETS.iter().map(|(t, u)| json!({"title": t, "url": u})).collect::<Vec<_>>(),
            "limits": ai::LIMIT_CHOICES.iter().map(|s| json!({"secs": s, "title": ai::limit_title(*s)})).collect::<Vec<_>>(),
            "engines": ai::ENGINES.iter().map(|(e, t)| json!({"id": e, "title": t})).collect::<Vec<_>>(),
            "freedom": ai::FREEDOM.iter().map(|(v, t, d)| json!({"value": v, "title": t, "detail": d})).collect::<Vec<_>>(),
            "freeTemperature": ai::BALANCED,
            "pictures": c.pictures.as_ref().map(|s| json!({"endpoint": s.endpoint, "model": s.model, "hasKey": s.has_key, "summary": s.summary()})),
            "builtin": {
                "engineFound": crate::builtin::engine_dir().is_some(),
                "folder": crate::builtin::models_dir().display().to_string(),
                "idleMinutes": crate::builtin::IDLE_SECS / 60,
                "offSwitch": ai::default_off_switch("builtin"),
                "models": crate::builtin::CATALOG.iter().map(|m| json!({
                    "id": m.id, "title": m.title, "detail": m.detail, "size": m.size as f64,
                    "sizeText": crate::builtin::size_text(m.size + m.eyes.map_or(0, |e| e.size)), "license": m.license,
                    // Downloaded before it could see: only the second file is missing.
                    "addPictures": m.eyes.filter(|_| crate::builtin::is_downloaded(m.id) && crate::builtin::eyes_file(m.id).is_none()).map_or(String::new(), |e| crate::builtin::size_text(e.size)),
                    "recommended": m.recommended, "downloaded": crate::builtin::is_downloaded(m.id),
                    "folder": crate::builtin::model_folder(m.id).display().to_string(),
                    "file": crate::builtin::model_folder(m.id).join(m.file).display().to_string(),
                    "folderMissing": crate::builtin::missing_folder(m.id).is_some(),
                })).collect::<Vec<_>>(),
            },
        });
        self.set_config(qs(&v.to_string()));
    }

    pub fn set_show_button(self: Pin<&mut Self>, on: bool) {
        state::update_settings(|s| s.clipboard_show_ai = on);
        self.refresh();
    }

    pub fn save_profile(mut self: Pin<&mut Self>, json: &QString, key: &QString, key_changed: bool) -> QString {
        let Ok(mut p) = serde_json::from_str::<Profile>(&json.to_string()) else {
            return qs(&json!({"ok": false, "error": "The model's details couldn't be read."}).to_string());
        };
        if p.engine == "builtin" {
            if let Err(e) = builtin_model_ok(&p.model) {
                return qs(&json!({"ok": false, "error": e}).to_string());
            }
            p.endpoint = String::new();
        } else {
            match ai::normalize_endpoint(&p.endpoint) {
                Ok(b) => p.endpoint = b,
                Err(e) => return qs(&json!({"ok": false, "error": e}).to_string()),
            }
        }
        if p.model.trim().is_empty() {
            return qs(&json!({"ok": false, "error": "Choose a model first."}).to_string());
        }
        if ai::parse_object(&p.off_switch).is_none() {
            return qs(&json!({"ok": false, "error": "The thinking off switch isn't valid JSON. Fix it, or press Reset."}).to_string());
        }
        if p.id.is_empty() {
            p.id = new_id();
        }
        p.sanitize();
        let existing = ai_run::config().profile(&p.id).cloned();
        p.has_key = existing.as_ref().is_some_and(|e| e.has_key);
        let mut key_error = String::new();
        if key_changed {
            let k = key.to_string();
            if k.trim().is_empty() {
                ai_run::remove_key(&p.id);
                p.has_key = false;
            } else {
                match ai_run::write_key(&p.id, k.trim()) {
                    Ok(()) => p.has_key = true,
                    Err(e) => key_error = format!("The model was saved, but its API key wasn't: {e}"),
                }
            }
        }
        let id = p.id.clone();
        ai_run::update_config(|c| match c.profiles.iter_mut().find(|q| q.id == p.id) {
            Some(q) => *q = p,
            None => c.profiles.push(p),
        });
        self.as_mut().refresh();
        qs(&json!({"ok": key_error.is_empty(), "id": id, "error": key_error}).to_string())
    }

    pub fn remove_profile(self: Pin<&mut Self>, id: &QString) {
        let id = id.to_string();
        if ai_run::config().profile(&id).is_some_and(|p| p.has_key) {
            ai_run::remove_key(&id);
        }
        ai_run::update_config(|c| {
            c.profiles.retain(|p| p.id != id);
            if c.last_profile == id {
                c.last_profile.clear();
            }
        });
        self.refresh();
    }

    pub fn move_profile(self: Pin<&mut Self>, id: &QString, delta: i32) {
        let id = id.to_string();
        ai_run::update_config(|c| move_in(&mut c.profiles, |p| p.id == id, delta));
        self.refresh();
    }

    pub fn set_last_profile(self: Pin<&mut Self>, id: &QString) {
        let id = id.to_string();
        ai_run::update_config(|c| c.last_profile = id);
        self.refresh();
    }

    pub fn save_action(self: Pin<&mut Self>, json: &QString) -> QString {
        let Ok(mut a) = serde_json::from_str::<Action>(&json.to_string()) else { return QString::default() };
        a.name = a.name.trim().to_string();
        a.prompt = a.prompt.trim().to_string();
        a.temperature = ai::clamp_temperature(a.temperature);
        if a.prompt.is_empty() {
            return QString::default();
        }
        if a.name.is_empty() {
            a.name = a.prompt.chars().take(40).collect();
        }
        if a.id.is_empty() {
            a.id = new_id();
        }
        let id = a.id.clone();
        ai_run::update_config(|c| match c.actions.iter_mut().find(|q| q.id == a.id) {
            Some(q) => *q = a,
            None => c.actions.push(a),
        });
        self.refresh();
        qs(&id)
    }

    pub fn remove_action(self: Pin<&mut Self>, id: &QString) {
        let id = id.to_string();
        ai_run::update_config(|c| c.actions.retain(|a| a.id != id));
        self.refresh();
    }

    pub fn move_action(self: Pin<&mut Self>, id: &QString, delta: i32) {
        let id = id.to_string();
        ai_run::update_config(|c| move_in(&mut c.actions, |a| a.id == id, delta));
        self.refresh();
    }

    pub fn normalize(&self, url: &QString) -> QString {
        let v = match ai::normalize_endpoint(&url.to_string()) {
            Ok(b) => json!({"ok": true, "base": b, "error": ""}),
            Err(e) => json!({"ok": false, "base": "", "error": e}),
        };
        qs(&v.to_string())
    }

    pub fn default_switch(&self, engine: &QString) -> QString {
        qs(&ai::default_off_switch(&engine.to_string()))
    }

    pub fn hint(&self, model: &QString, engine: &QString) -> QString {
        match ai::family_hint(&model.to_string(), &engine.to_string()) {
            Some(h) => qs(&serde_json::to_string(&h).unwrap_or_default()),
            None => QString::default(),
        }
    }

    pub fn valid_switch(&self, text: &QString) -> bool {
        ai::parse_object(&text.to_string()).is_some()
    }

    pub fn detect(self: Pin<&mut Self>, url: &QString, key: &QString, profile_id: &QString) -> i32 {
        let job = ai_run::reserve_job();
        let thread = self.qt_thread();
        let base = match ai::normalize_endpoint(&url.to_string()) {
            Ok(b) => b,
            Err(e) => {
                let r = json!({"ok": false, "message": e, "models": [], "engine": "", "engineTitle": ""}).to_string();
                let _ = thread.queue(move |o| o.detected(job, qs(&r)));
                return job;
            }
        };
        let mut k = key.to_string();
        if k.trim().is_empty() {
            let id = profile_id.to_string();
            if ai_run::config().profile(&id).is_some_and(|p| p.has_key) {
                k = ai_run::read_key(&id).unwrap_or_default();
            }
        }
        let sink: Sink = Rc::new(move |ev| {
            if let Event::Detected(r) = ev {
                let _ = thread.queue(move |o| o.detected(job, qs(&r)));
            }
        });
        ai_run::detect(job, &base, k.trim(), sink);
        job
    }

    pub fn test(self: Pin<&mut Self>, json: &QString, key: &QString, key_changed: bool) -> i32 {
        let job = ai_run::reserve_job();
        let thread = self.qt_thread();
        let mut p = match serde_json::from_str::<Profile>(&json.to_string()) {
            Ok(p) => p,
            Err(_) => Profile::default(),
        };
        let fail = |m: String| {
            let _ = thread.queue(move |o| o.tested(job, false, qs(&m)));
        };
        if p.engine == "builtin" {
            if let Err(e) = builtin_model_ok(&p.model) {
                fail(e);
                return job;
            }
            if !crate::builtin::is_downloaded(&p.model) {
                fail("Download the model first.".into());
                return job;
            }
        } else {
            match ai::normalize_endpoint(&p.endpoint) {
                Ok(b) => p.endpoint = b,
                Err(e) => {
                    fail(e);
                    return job;
                }
            }
        }
        if p.model.trim().is_empty() {
            fail("Choose a model first.".into());
            return job;
        }
        if ai::parse_object(&p.off_switch).is_none() {
            fail("The thinking off switch isn't valid JSON. Fix it, or press Reset.".into());
            return job;
        }
        let saved_id = p.id.clone();
        p.sanitize();
        // The test runs under its own id, with the typed key or the saved one.
        let test_id = format!("test-{job}");
        let k = if key_changed {
            key.to_string().trim().to_string()
        } else if ai_run::config().profile(&saved_id).is_some_and(|q| q.has_key) {
            match ai_run::read_key(&saved_id) {
                Ok(k) => k,
                Err(e) => {
                    fail(format!("The saved API key couldn't be read: {e}"));
                    return job;
                }
            }
        } else {
            String::new()
        };
        ai_run::set_key_override(&test_id, Some(k));
        p.id = test_id.clone();
        let sink: Sink = Rc::new(move |ev| match ev {
            Event::Progress { .. } | Event::Detected(_) | Event::Calls { .. } => {}
            Event::Done { ok, message, .. } => {
                ai_run::set_key_override(&test_id, None);
                let _ = thread.queue(move |o| o.tested(job, ok, qs(&message)));
            }
        });
        ai_run::chat(job, vec![p], Ask::Test, sink);
        job
    }

    pub fn run(self: Pin<&mut Self>, profile_id: &QString, item_id: &QString, instruction: &QString, temperature: f64) -> i32 {
        let temperature = if temperature < 0.0 { ai::BALANCED } else { ai::clamp_temperature(temperature) };
        let job = ai_run::reserve_job();
        let thread = self.qt_thread();
        let instruction = instruction.to_string().trim().to_string();
        let cfg = ai_run::config();
        let chain = cfg.chain(&profile_id.to_string());
        let fail = |m: &str| {
            let m = m.to_string();
            let _ = thread.queue(move |o| o.finished(job, false, qs(&m), QString::default(), QString::default()));
        };
        if chain.is_empty() {
            fail("There's no model to use yet. Add one in Settings > AI.");
            return job;
        }
        if instruction.is_empty() {
            fail("Type what it should do first.");
            return job;
        }
        let item = uuid::Uuid::parse_str(&item_id.to_string()).ok().and_then(|id| state::with_store(|s| s.item(id).cloned()));
        let Some(item) = item.filter(|it| it.kind != ClipKind::Files) else {
            fail("Select a text or picture tile to work on.");
            return job;
        };
        let work = Work { instruction, temperature, ..Default::default() };
        if item.kind != ClipKind::Image {
            match state::with_store(|s| s.plain_text(&item)).filter(|t| !t.trim().is_empty()) {
                Some(text) => start(thread, job, chain, item, Work { text, ..work }, None),
                None => fail("Select a text or picture tile to work on."),
            }
            return job;
        }
        let Some(png) = state::with_store(|s| s.snapshot(&item).data(PNG).map(<[u8]>::to_vec)) else {
            fail("This picture can't be read any more.");
            return job;
        };
        // The text in the picture is read first, on another thread.
        ai_run::wait(job);
        let _ = thread.queue(move |o| o.progress(job, qs("reading"), QString::default(), QString::default()));
        let o = crate::snipper::OcrOptions::current();
        let (thread, chain) = (self.qt_thread(), chain);
        std::thread::spawn(move || {
            let text = crate::snipper::text_in(&png, &o);
            let t = thread.clone();
            let _ = thread.queue(move |_| {
                if ai_run::still_wanted(job) {
                    start(t, job, chain, item, Work { text, ..work }, Some(png));
                }
            });
        });
        job
    }

    pub fn save_pictures(self: Pin<&mut Self>, url: &QString, model: &QString, key: &QString) -> QString {
        let key = key.to_string();
        let saved = ai_run::config().pictures;
        let result = typed_pictures(url, model).and_then(|mut s| {
            if !key.trim().is_empty() {
                ai_run::write_key(pictures::KEY_ID, key.trim()).map_err(|e| format!("The API key couldn't be saved: {e}"))?;
                s.has_key = true;
            } else if saved.is_some_and(|o| o.has_key) && !s.has_key {
                ai_run::remove_key(pictures::KEY_ID);
            }
            Ok(s)
        });
        let error = match result {
            Ok(s) => {
                ai_run::update_config(|c| c.pictures = Some(s));
                self.refresh();
                String::new()
            }
            Err(e) => e,
        };
        qs(&json!({"ok": error.is_empty(), "error": error}).to_string())
    }

    pub fn remove_pictures(self: Pin<&mut Self>) {
        if ai_run::config().pictures.is_some_and(|s| s.has_key) {
            ai_run::remove_key(pictures::KEY_ID);
        }
        ai_run::update_config(|c| c.pictures = None);
        self.refresh();
    }

    pub fn test_pictures(self: Pin<&mut Self>, url: &QString, model: &QString, key: &QString) -> i32 {
        let job = ai_run::reserve_job();
        let thread = self.qt_thread();
        let done = move |r: Result<crate::format::Picture, String>| {
            let _ = thread.queue(move |o| match &r {
                Ok(p) => o.pictures_tested(job, true, qs("It works."), qs(&format!("data:image/png;base64,{}", crate::format::base64(&p.png)))),
                Err(e) => o.pictures_tested(job, false, qs(e), QString::default()),
            });
        };
        let typed = key.to_string().trim().to_string();
        let ready = typed_pictures(url, model).and_then(|s| {
            let k = if typed.is_empty() { ai_run::picture_key(&s).map_err(|e| format!("The saved API key couldn't be read: {e}"))? } else { typed };
            Ok((s, k))
        });
        match ready {
            Ok((s, k)) => pictures::draw(job, &s, &k, "a lighthouse", Box::new(done)),
            Err(e) => done(Err(e)),
        }
        job
    }

    pub fn is_open(&self, url: &QString) -> bool {
        ai::normalize_endpoint(&url.to_string()).is_ok_and(|b| b.starts_with("http://") && !ai::is_local(&b))
    }

    pub fn cancel(self: Pin<&mut Self>, request: i32) {
        ai_run::cancel(request);
    }

    pub fn help_url(&self) -> QString {
        // Installed with the package; next to the program when run from the build folder.
        let installed = std::path::Path::new("/usr/share/snipboard/ai-help.html");
        let dev = std::env::current_exe().ok().and_then(|e| {
            e.ancestors().nth(3).map(|root| root.join("packaging/ai-help.html")).filter(|p| p.exists())
        });
        let path = if installed.exists() { installed.to_path_buf() } else { dev.unwrap_or_else(|| installed.to_path_buf()) };
        qs(&format!("file://{}", path.display()))
    }

    pub fn limit_title(&self, secs: i32) -> QString {
        qs(&ai::limit_title(secs.max(0) as u32))
    }

    pub fn download(self: Pin<&mut Self>, model: &QString, folder: &QString) -> i32 {
        let job = ai_run::reserve_job();
        let folder = folder.to_string();
        let folder = if folder.trim().is_empty() { Ok(None) } else { crate::builtin::folder_from_input(&folder).map(Some) };
        let thread = self.qt_thread();
        let sink: Sink = Rc::new(move |ev| match ev {
            Event::Progress { preview, .. } => {
                let n: Vec<f64> = preview.split(' ').filter_map(|v| v.parse().ok()).collect();
                if let [done, total] = n[..] {
                    let _ = thread.queue(move |o| o.download_progress(job, done, total));
                }
            }
            Event::Detected(_) | Event::Calls { .. } => {}
            Event::Done { ok, message, .. } => {
                let _ = thread.queue(move |mut o| {
                    o.as_mut().refresh();
                    o.download_finished(job, ok, qs(&message));
                });
            }
        });
        match folder {
            Ok(f) => ai_run::download(job, &model.to_string(), f, sink),
            Err(e) => sink(Event::Done { ok: false, text: String::new(), message: e, model: model.to_string() }),
        }
        job
    }

    pub fn prepare_models_folder(&self) -> QString {
        let d = crate::builtin::models_dir();
        let _ = std::fs::create_dir_all(&d);
        qs(&d.display().to_string())
    }

    pub fn pick_folder(self: Pin<&mut Self>, title: &QString, start: &QString) -> i32 {
        let job = ai_run::reserve_job();
        let thread = self.qt_thread();
        PICKS.with(|p| {
            p.borrow_mut().insert(job as u32, Box::new(move |folder| {
                let _ = thread.queue(move |o| o.folder_picked(job, qs(&folder)));
            }))
        });
        crate::qt_clipboard::ffi::pick_folder(job as u32, &title.to_string(), &crate::snipper::url_path(&start.to_string()));
        job
    }

    pub fn move_model(self: Pin<&mut Self>, model: &QString, folder: &QString) -> i32 {
        let job = ai_run::reserve_job();
        let thread = self.qt_thread();
        let model = model.to_string();
        let folder = folder.to_string();
        std::thread::spawn(move || {
            let result = crate::builtin::folder_from_input(&folder).and_then(|to| {
                let t = thread.clone();
                crate::builtin::move_model(job, &model, &to, move |done, total| {
                    let _ = t.queue(move |o| o.download_progress(job, done as f64, total as f64));
                })
                .map(|msg| (to, msg))
            });
            let _ = thread.queue(move |mut o| {
                let (ok, message) = match result {
                    Ok((to, msg)) => {
                        ai_run::record_model_folder(&model, &to);
                        (true, msg)
                    }
                    Err(e) => (false, e),
                };
                o.as_mut().refresh();
                o.download_finished(job, ok, qs(&message));
            });
        });
        job
    }

    pub fn remove_download(self: Pin<&mut Self>, model: &QString) {
        crate::builtin::delete_download(&model.to_string());
        self.refresh();
    }

    pub fn check_model_file(&self, url: &QString) -> QString {
        let path = crate::snipper::url_path(&url.to_string());
        let v = match crate::builtin::check_model_file(&path) {
            Ok(()) => json!({"ok": true, "path": path, "title": crate::builtin::model_title(&path), "error": ""}),
            Err(e) => json!({"ok": false, "path": path, "title": "", "error": e}),
        };
        qs(&v.to_string())
    }
}

/// Starts a request on `item`, whose words are `work.text` (for a picture: what was read from it, and `picture`).
fn start(thread: cxx_qt::CxxQtThread<qobject::Ai>, job: i32, chain: Vec<Profile>, item: ClipItem, work: Work, picture: Option<Vec<u8>>) {
    let html = item.has_rich_text.then(|| state::with_store(|s| s.snapshot(&item).data(HTML).map(|d| String::from_utf8_lossy(d).into_owned()))).flatten();
    let own = item.source_app.as_deref() == Some(crate::SOURCE_AI);
    // "The last picture I copied": the newest picture, or the tile's own.
    let last = move || {
        let png = state::with_store(|s| {
            let it = if item.kind == ClipKind::Image { Some(item.clone()) } else { s.items().iter().filter(|i| i.kind == ClipKind::Image).max_by_key(|i| i.created).cloned() };
            it.and_then(|it| s.snapshot(&it).data(PNG).map(<[u8]>::to_vec))
        })?;
        crate::restyle::copied_picture(&png)
    };
    let editor = crate::restyle::editor(&work.text, html.as_deref(), own, &work.instruction).with_picture(last);
    let tile = Rc::new(std::cell::RefCell::new(Tile { editor, calls: None }));
    let result = tile.clone();
    let sink: Sink = Rc::new(move |ev| match ev {
        Event::Progress { phase, preview, model } => {
            let _ = thread.queue(move |o| o.progress(job, qs(&phase), qs(&preview), qs(&model)));
        }
        Event::Detected(_) | Event::Calls { .. } => {}
        Event::Done { ok, message, model, .. } => {
            let mut item = String::new();
            if ok {
                // A new tile at the top of history; the clipboard itself isn't changed (as on the Mac).
                let snap = result.borrow().editor.snapshot();
                let added = state::with_store(|s| s.add(&snap, Some(crate::SOURCE_AI.into()), None, Utc::now(), &qt_image_info));
                if let Some(a) = added {
                    item = a.id.to_string();
                    state::notify();
                }
            }
            let _ = thread.queue(move |o| o.finished(job, ok, qs(&message), qs(&item), qs(&model)));
        }
    });
    ai_format::run(job, chain, tile, work, picture, sink);
}

/// A built-in model is a catalog id, or a GGUF file of the person's own.
fn builtin_model_ok(model: &str) -> Result<(), String> {
    if crate::builtin::catalog(model).is_some() {
        return Ok(());
    }
    if model.trim().is_empty() {
        return Err("Choose a model first.".into());
    }
    crate::builtin::check_model_file(model)
}

/// The picture server as typed. A saved key is never sent to another server than it was saved for.
fn typed_pictures(url: &QString, model: &QString) -> Result<PictureServer, String> {
    let endpoint = ai::normalize_endpoint(&url.to_string())?;
    let has_key = ai_run::config().pictures.is_some_and(|s| s.has_key && ai::host_of(&s.endpoint) == ai::host_of(&endpoint));
    Ok(PictureServer { endpoint, model: model.to_string().trim().to_string(), has_key })
}

fn move_in<T>(list: &mut [T], is: impl Fn(&T) -> bool, delta: i32) {
    let Some(i) = list.iter().position(is) else { return };
    let j = (i as i64 + delta as i64).clamp(0, list.len() as i64 - 1) as usize;
    if i == j {
        return;
    }
    if j < i {
        list[j..=i].rotate_right(1);
    } else {
        list[i..=j].rotate_left(1);
    }
}
