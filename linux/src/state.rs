//! Things the whole app shares: the history store and settings (Qt main thread only), the open QML views to
//! notify (any thread), and the command-line options.

use std::cell::RefCell;
use std::path::PathBuf;
use std::sync::{Mutex, OnceLock};

use cxx_qt::CxxQtThread;

use crate::clip::store::ClipStore;
use crate::engine::qobject::Clipboard;
use crate::settings::Settings;

#[derive(Default, Debug)]
pub struct Options {
    /// `--clipboard-store <dir>`: keep the history (and settings) in another folder (tests).
    pub store: Option<PathBuf>,
    /// `--screenshot <file.png>`: save a picture of the clipboard panel with sample entries, then quit.
    pub screenshot: Option<String>,
    /// `--state <name>` for screenshots: clipboard, clipboard-dark, clipboard-select, clipboard-search.
    pub state: String,
    /// `--background`: start without opening the panel.
    pub background: bool,
    /// What a fresh start opens: "main" (the Snipper Interface), "clipboard", "snip", "settings" or "" (nothing).
    pub start: String,
}

static OPTIONS: OnceLock<Options> = OnceLock::new();
static VIEWS: Mutex<Vec<CxxQtThread<Clipboard>>> = Mutex::new(Vec::new());
static NOTICE: Mutex<Option<String>> = Mutex::new(None);
static SHORTCUT_PROBLEMS: Mutex<Vec<(String, String)>> = Mutex::new(Vec::new());
static TRAY_SHOWN: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

thread_local! {
    static STORE: RefCell<Option<ClipStore>> = const { RefCell::new(None) };
    static SETTINGS: RefCell<Option<(Settings, PathBuf)>> = const { RefCell::new(None) };
}

pub fn set_options(o: Options) {
    let _ = OPTIONS.set(o);
}
pub fn options() -> &'static Options {
    OPTIONS.get_or_init(Options::default)
}

pub fn set_store(s: ClipStore) {
    STORE.with(|c| *c.borrow_mut() = Some(s));
}

/// Runs `f` with the history store. Don't call Qt from inside `f`: Qt may call back into the store.
pub fn with_store<R>(f: impl FnOnce(&mut ClipStore) -> R) -> R {
    STORE.with(|c| f(c.borrow_mut().as_mut().expect("clipboard store not opened")))
}

pub fn set_settings(s: Settings, path: PathBuf) {
    SETTINGS.with(|c| *c.borrow_mut() = Some((s, path)));
}

pub fn settings() -> Settings {
    SETTINGS.with(|c| c.borrow().as_ref().map(|s| s.0.clone()).unwrap_or_default())
}

/// Changes the settings and saves them.
pub fn update_settings(f: impl FnOnce(&mut Settings)) {
    SETTINGS.with(|c| {
        if let Some((s, path)) = c.borrow_mut().as_mut() {
            f(s);
            s.save(path);
        }
    });
}

pub fn settings_path() -> PathBuf {
    SETTINGS.with(|c| c.borrow().as_ref().map(|s| s.1.clone()).unwrap_or_default())
}

pub fn add_view(t: CxxQtThread<Clipboard>) {
    VIEWS.lock().unwrap().push(t);
}

/// Runs `f` on the Qt main thread for every open view (callable from any thread).
pub fn for_each_view(f: impl Fn(core::pin::Pin<&mut Clipboard>) + Send + Sync + Clone + 'static) {
    VIEWS.lock().unwrap().retain(|t| {
        let f = f.clone();
        t.queue(move |obj| f(obj)).is_ok()
    });
}

/// Tells every open view that the history changed.
pub fn notify() {
    for_each_view(|obj| obj.refresh());
}

pub fn set_notice(n: Option<String>) {
    *NOTICE.lock().unwrap() = n;
}
pub fn notice() -> Option<String> {
    NOTICE.lock().unwrap().clone()
}

/// Why a global shortcut isn't working (another app holds it), for Settings to show. None = working.
pub fn set_shortcut_problem(id: &str, problem: Option<String>) {
    let mut v = SHORTCUT_PROBLEMS.lock().unwrap();
    v.retain(|(i, _)| i != id);
    if let Some(p) = problem {
        v.push((id.to_string(), p));
    }
}
pub fn shortcut_problem(id: &str) -> Option<String> {
    SHORTCUT_PROBLEMS.lock().unwrap().iter().find(|(i, _)| i == id).map(|(_, p)| p.clone())
}

pub fn set_tray_shown(on: bool) {
    TRAY_SHOWN.store(on, std::sync::atomic::Ordering::Relaxed);
}
pub fn tray_shown() -> bool {
    TRAY_SHOWN.load(std::sync::atomic::Ordering::Relaxed)
}
