//! The clipboard as seen from QML: the history rows (JSON, applied to a ListModel item by item), search, and every
//! action the clipboard panel offers.

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[qproperty(QString, items)]
        #[qproperty(i32, count)]
        #[qproperty(i32, pinned_count, cxx_name = "pinnedCount")]
        #[qproperty(QString, top_history_id, cxx_name = "topHistoryId")]
        #[qproperty(QString, location)]
        #[qproperty(QString, screenshot)]
        #[qproperty(QString, state)]
        #[qproperty(bool, background)]
        #[qproperty(QString, start_action, cxx_name = "startAction")]
        #[qproperty(QString, notice)]
        #[qproperty(QString, theme)]
        #[qproperty(bool, clipboard_enabled, cxx_name = "clipboardEnabled")]
        #[qproperty(QString, shortcut_text, cxx_name = "shortcutText")]
        #[qproperty(QString, version)]
        type Clipboard = super::ClipboardRust;
    }

    unsafe extern "RustQt" {
        #[qsignal]
        #[cxx_name = "showRequested"]
        fn show_requested(self: Pin<&mut Clipboard>);
        #[qsignal]
        #[cxx_name = "settingsRequested"]
        fn settings_requested(self: Pin<&mut Clipboard>, section: QString);
        /// The snip shortcut (or "New snip" in the tray menu, or `snipboard --snip`).
        #[qsignal]
        #[cxx_name = "snipRequested"]
        fn snip_requested(self: Pin<&mut Clipboard>);
        /// Open the Snipper Interface (a click on the tray icon, or starting SnipBoard from the menu).
        #[qsignal]
        #[cxx_name = "mainRequested"]
        fn main_requested(self: Pin<&mut Clipboard>);
        /// The text extractor shortcut (or "Text extractor" in the tray menu, or `snipboard --text-extractor`).
        #[qsignal]
        #[cxx_name = "extractorRequested"]
        fn extractor_requested(self: Pin<&mut Clipboard>);

        #[qinvokable]
        fn refresh(self: Pin<&mut Clipboard>);
        #[qinvokable]
        fn search(self: Pin<&mut Clipboard>, query: &QString);
        #[qinvokable]
        #[cxx_name = "togglePin"]
        fn toggle_pin(self: Pin<&mut Clipboard>, id: &QString);
        #[qinvokable]
        #[cxx_name = "sendToTop"]
        fn send_to_top(self: Pin<&mut Clipboard>, id: &QString);
        #[qinvokable]
        #[cxx_name = "moveItem"]
        fn move_item(self: Pin<&mut Clipboard>, id: &QString, section_index: i32);
        #[qinvokable]
        #[cxx_name = "deleteItems"]
        fn delete_items(self: Pin<&mut Clipboard>, ids_json: &QString);
        #[qinvokable]
        #[cxx_name = "clearAll"]
        fn clear_all(self: Pin<&mut Clipboard>);
        #[qinvokable]
        #[cxx_name = "copyItem"]
        fn copy_item(self: Pin<&mut Clipboard>, id: &QString, plain_text_only: bool) -> bool;
        #[qinvokable]
        #[cxx_name = "fullText"]
        fn full_text(self: &Clipboard, id: &QString, most: i32) -> QString;
        #[qinvokable]
        fn paste(self: Pin<&mut Clipboard>, ids_json: &QString, plain_text_only: bool);
        /// "Open in SnipBoard Editor": a picture tile as an editor document ("" if it isn't a picture).
        #[qinvokable]
        #[cxx_name = "imageDoc"]
        fn image_doc(self: &Clipboard, id: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "preferredHeight"]
        fn preferred_height(self: &Clipboard) -> f64;
        #[qinvokable]
        #[cxx_name = "heightForTiles"]
        fn height_for_tiles(self: &Clipboard, n: i32) -> f64;
        #[qinvokable]
        fn placement(self: &Clipboard, height: f64) -> QString;
        #[qinvokable]
        #[cxx_name = "rememberStretch"]
        fn remember_stretch(self: Pin<&mut Clipboard>, height: f64);
        #[qinvokable]
        #[cxx_name = "confirmClear"]
        fn confirm_clear(self: &Clipboard) -> bool;
        #[qinvokable]
        #[cxx_name = "setConfirmClear"]
        fn set_confirm_clear(self: Pin<&mut Clipboard>, on: bool);
        #[qinvokable]
        #[cxx_name = "panelShown"]
        fn panel_shown(self: Pin<&mut Clipboard>, title: &QString, width: i32, height: i32, activate: bool);
        #[qinvokable]
        #[cxx_name = "dismissNotice"]
        fn dismiss_notice(self: Pin<&mut Clipboard>);
        /// "Quit SnipBoard" in the tray menu: asks first (QuitDialog.qml). Nothing else that quits asks.
        #[qsignal]
        #[cxx_name = "quitAsked"]
        fn quit_asked(self: Pin<&mut Clipboard>);
        #[qinvokable]
        fn quit(self: Pin<&mut Clipboard>);

        // Settings window.
        #[qinvokable]
        #[cxx_name = "settingsJson"]
        fn settings_json(self: &Clipboard) -> QString;
        #[qinvokable]
        #[cxx_name = "setOpenAtLogin"]
        fn set_open_at_login(self: Pin<&mut Clipboard>, on: bool) -> QString;
        #[qinvokable]
        #[cxx_name = "setHistoryOn"]
        fn set_history_on(self: Pin<&mut Clipboard>, on: bool);
        #[qinvokable]
        #[cxx_name = "setTilesShown"]
        fn set_tiles_shown(self: Pin<&mut Clipboard>, n: i32);
        #[qinvokable]
        #[cxx_name = "chooseTheme"]
        fn choose_theme(self: Pin<&mut Clipboard>, theme: &QString);
        #[qinvokable]
        #[cxx_name = "excludeApp"]
        fn exclude_app(self: Pin<&mut Clipboard>, app: &QString);
        #[qinvokable]
        #[cxx_name = "includeApp"]
        fn include_app(self: Pin<&mut Clipboard>, app: &QString);
        #[qinvokable]
        #[cxx_name = "recordShortcut"]
        fn record_shortcut(self: Pin<&mut Clipboard>, id: &QString, key: i32, modifiers: i32) -> QString;
        #[qinvokable]
        #[cxx_name = "shortcutHolder"]
        fn shortcut_holder(self: &Clipboard, id: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "takeShortcut"]
        fn take_shortcut(self: Pin<&mut Clipboard>, id: &QString, shortcut: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "removeShortcut"]
        fn remove_shortcut(self: Pin<&mut Clipboard>, id: &QString);
        #[qinvokable]
        #[cxx_name = "giveBackShortcut"]
        fn give_back_shortcut(self: Pin<&mut Clipboard>, shortcut: &QString, yes: bool) -> bool;
        #[qinvokable]
        #[cxx_name = "copyDiagnostics"]
        fn copy_diagnostics(self: &Clipboard);
        #[qinvokable]
        #[cxx_name = "activateWindow"]
        fn activate_window(self: &Clipboard, title: &QString);
    }

    impl cxx_qt::Threading for Clipboard {}
    impl cxx_qt::Initialize for Clipboard {}
}

use core::pin::Pin;
use std::collections::HashMap;
use std::path::PathBuf;

use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::QString;
use serde_json::json;
use uuid::Uuid;

use crate::clip::model::{ClipItem, ClipKind};
use crate::placement::{self, Rect, Screen};
use crate::qt_clipboard::{ffi, take_png};
use crate::{paste, settings, state, x11};

#[derive(Default)]
pub struct ClipboardRust {
    items: QString,
    count: i32,
    pinned_count: i32,
    top_history_id: QString,
    location: QString,
    screenshot: QString,
    state: QString,
    background: bool,
    start_action: QString,
    notice: QString,
    theme: QString,
    clipboard_enabled: bool,
    shortcut_text: QString,
    version: QString,
    query: String,
}

thread_local! {
    static ICONS: std::cell::RefCell<HashMap<Uuid, String>> = std::cell::RefCell::new(HashMap::new());
    /// The looks of tiles the AI box formatted (light and dark), which never change once made.
    static LOOKS: std::cell::RefCell<HashMap<Uuid, (String, String)>> = std::cell::RefCell::new(HashMap::new());
}

fn parse_id(id: &QString) -> Option<Uuid> {
    Uuid::parse_str(&id.to_string()).ok()
}

fn parse_ids(json: &QString) -> Vec<Uuid> {
    serde_json::from_str::<Vec<String>>(&json.to_string())
        .unwrap_or_default()
        .iter()
        .filter_map(|s| Uuid::parse_str(s).ok())
        .collect()
}

fn icon_dir(root: &std::path::Path) -> PathBuf {
    if state::options().store.is_some() || state::options().screenshot.is_some() {
        return root.join(".icons");
    }
    let cache = std::env::var_os("XDG_CACHE_HOME")
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .unwrap_or_else(|| PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".cache"));
    cache.join("SnipBoard").join("icons")
}

/// A file tile's icon (the desktop theme's icon for the file type, or a folder for several files), cached as PNG.
fn file_icon(s: &crate::clip::store::ClipStore, it: &ClipItem) -> String {
    if let Some(p) = ICONS.with(|c| c.borrow().get(&it.id).cloned()) {
        return p;
    }
    let paths = s.snapshot(it).file_paths();
    let dir = icon_dir(&s.root);
    let file = dir.join(format!("{}.png", it.id));
    let url = take_png(|buf| ffi::file_icon_png(paths.first().map(String::as_str).unwrap_or(""), paths.len() > 1, 64, buf))
        .and_then(|png| {
            std::fs::create_dir_all(&dir).ok()?;
            std::fs::write(&file, png).ok()?;
            Some(format!("file://{}", file.display()))
        })
        .unwrap_or_default();
    ICONS.with(|c| c.borrow_mut().insert(it.id, url.clone()));
    url
}

/// The text in its look, for a tile the AI box formatted: (light theme, dark theme). Other apps' formatted copies
/// show as plain text, as before.
fn looks(s: &crate::clip::store::ClipStore, it: &ClipItem) -> (String, String) {
    if !it.has_rich_text || it.source_app.as_deref() != Some(crate::SOURCE_AI) {
        return Default::default();
    }
    if let Some(l) = LOOKS.with(|c| c.borrow().get(&it.id).cloned()) {
        return l;
    }
    let snap = s.snapshot(it);
    let html = snap.data(crate::clip::model::HTML).map(String::from_utf8_lossy).unwrap_or_default();
    let e = crate::restyle::editor(&snap.plain_text().unwrap_or_default(), Some(&html), true, "");
    let l = if e.is_formatted() { (e.tile_html(false), e.tile_html(true)) } else { Default::default() };
    LOOKS.with(|c| c.borrow_mut().insert(it.id, l.clone()));
    l
}

/// Preview text as shown: blank space trimmed, tabs as spaces, at most 400 characters.
fn display_text(it: &ClipItem) -> String {
    let t = it.preview.replace('\t', "    ");
    let t = t.trim();
    if t.is_empty() {
        "(blank text)".into()
    } else {
        t.chars().take(400).collect()
    }
}

fn row(s: &crate::clip::store::ClipStore, it: &ClipItem) -> serde_json::Value {
    let thumb = s.thumbnail_path(it).map(|p| format!("file://{}", p.display())).unwrap_or_default();
    let names = &it.file_names;
    let mut file_text = names.iter().take(2).cloned().collect::<Vec<_>>().join("\n");
    if names.len() > 2 {
        file_text.push_str(&format!("\n+{} more", names.len() - 2));
    }
    let icon = if it.kind == ClipKind::Files { file_icon(s, it) } else { String::new() };
    let aspect = match (it.pixel_width, it.pixel_height) {
        (Some(w), Some(h)) if h > 0 => w as f64 / h as f64,
        _ => 1.5,
    };
    let (light, dark) = looks(s, it);
    json!({
        "lookLight": light,
        "lookDark": dark,
        "itemId": it.id.to_string(),
        "kind": it.kind.key(),
        "pinned": it.pinned,
        "display": display_text(it),
        "label": match it.kind {
            ClipKind::Image => it.preview.clone(),
            ClipKind::Files => format!("File: {}", names.join(", ")),
            _ => it.preview.chars().take(120).collect(),
        },
        "thumb": thumb,
        "aspect": aspect,
        "fileText": file_text,
        "fileCount": names.len() as i32,
        "fileIcon": icon,
        "canPlain": it.can_paste_as_plain_text(),
        "offersPlain": it.offers_plain_text_paste(),
    })
}

impl cxx_qt::Initialize for qobject::Clipboard {
    fn initialize(mut self: Pin<&mut Self>) {
        state::add_view(self.qt_thread());
        let o = state::options();
        let root = state::with_store(|s| s.root.display().to_string());
        self.as_mut().set_location(QString::from(root.as_str()));
        self.as_mut().set_screenshot(QString::from(o.screenshot.clone().unwrap_or_default().as_str()));
        self.as_mut().set_state(QString::from(o.state.as_str()));
        self.as_mut().set_background(o.background);
        self.as_mut().set_start_action(QString::from(o.start.as_str()));
        self.as_mut().set_version(QString::from(env!("CARGO_PKG_VERSION")));
        self.as_mut().sync_settings();
        self.as_mut().set_notice(QString::from(state::notice().unwrap_or_default().as_str()));
        self.refresh();
    }
}

/// Tells every open view that the settings changed.
fn settings_changed() {
    state::for_each_view(|obj| obj.sync_settings());
}

impl qobject::Clipboard {
    /// Copies the settings QML binds to (theme, history on/off, shortcut) from the saved settings.
    pub fn sync_settings(mut self: Pin<&mut Self>) {
        let s = state::settings();
        self.as_mut().set_theme(QString::from(s.theme.as_str()));
        self.as_mut().set_clipboard_enabled(s.clipboard_enabled);
        self.as_mut().set_shortcut_text(QString::from(crate::shortcut::display(&s.clipboard_shortcut).as_str()));
    }

    pub fn settings_json(&self) -> QString {
        let s = state::settings();
        let excluded: Vec<serde_json::Value> =
            s.clipboard_excluded_apps.iter().map(|c| json!({"id": c, "name": crate::apps::name(c)})).collect();
        // Apps to offer for "Add App…": open windows first, then apps seen in the history.
        let mut known: Vec<String> = x11::open_window_classes();
        let seen: Vec<String> = state::with_store(|st| st.items().iter().filter_map(|i| i.source_app.clone()).collect());
        for c in seen {
            if !known.iter().any(|k| k.eq_ignore_ascii_case(&c)) {
                known.push(c);
            }
        }
        known.retain(|c| !s.is_excluded(Some(c)) && !c.eq_ignore_ascii_case("snipboard"));
        let mut offer: Vec<serde_json::Value> = known.iter().map(|c| json!({"id": c, "name": crate::apps::name(c)})).collect();
        offer.sort_by_key(|v| v["name"].as_str().unwrap_or_default().to_lowercase());
        QString::from(
            json!({
                "openAtLogin": crate::autostart::is_on(),
                "clipboardEnabled": s.clipboard_enabled,
                "tilesShown": s.clipboard_tiles_shown,
                "tileChoices": settings::TILE_CHOICES,
                "automaticTiles": settings::AUTOMATIC_TILES,
                "confirmClear": s.clipboard_confirm_clear,
                "theme": s.theme,
                "excluded": excluded,
                "offerApps": offer,
                "shortcut": crate::shortcut::display(&s.clipboard_shortcut),
                "shortcutProblem": state::shortcut_problem("clipboard").unwrap_or_default(),
                "shortcut2": crate::shortcut::display(&s.clipboard_shortcut2),
                "shortcut2Problem": state::shortcut_problem("clipboard2").unwrap_or_default(),
            })
            .to_string()
            .as_str(),
        )
    }

    pub fn set_open_at_login(self: Pin<&mut Self>, on: bool) -> QString {
        QString::from(crate::autostart::set(on).err().unwrap_or_default().as_str())
    }

    pub fn set_history_on(self: Pin<&mut Self>, on: bool) {
        state::update_settings(|s| s.clipboard_enabled = on);
        settings_changed();
    }

    pub fn set_tiles_shown(self: Pin<&mut Self>, n: i32) {
        let n = n.max(0) as u32;
        if settings::TILE_CHOICES.contains(&n) {
            state::update_settings(|s| {
                s.clipboard_tiles_shown = n;
                s.clipboard_stretch_height = None;
                s.clipboard_stretched_at = None;
            });
        }
    }

    pub fn choose_theme(self: Pin<&mut Self>, theme: &QString) {
        let t = theme.to_string();
        if ["system", "light", "dark"].contains(&t.as_str()) {
            state::update_settings(|s| s.theme = t);
            settings_changed();
        }
    }

    pub fn exclude_app(self: Pin<&mut Self>, app: &QString) {
        let c = app.to_string();
        if !c.is_empty() && !state::settings().is_excluded(Some(&c)) {
            state::update_settings(|s| s.clipboard_excluded_apps.push(c));
        }
    }

    pub fn include_app(self: Pin<&mut Self>, app: &QString) {
        let c = app.to_string();
        state::update_settings(|s| s.clipboard_excluded_apps.retain(|e| !e.eq_ignore_ascii_case(&c)));
    }

    /// A key press while Settings is recording a new shortcut for `id` ("clipboard", "snip" or "textExtractor", with a
    /// "2" for the second one, which is never taken over from KDE: it only says the keys are taken). Returns JSON
    /// {status, message}: status "waiting" (only modifiers so far), "rejected" (try again), "done" (saved and
    /// working), "kde" (a KDE shortcut: ask, then takeShortcut) or "taken".
    pub fn record_shortcut(self: Pin<&mut Self>, id: &QString, key: i32, modifiers: i32) -> QString {
        use crate::shortcut::{Combo, Recorded};
        let id = id.to_string();
        if !crate::shortcut::known(&id) {
            return QString::from(json!({"status": "rejected", "message": ""}).to_string().as_str());
        }
        let (status, message) = match Combo::from_qt(key, modifiers) {
            Recorded::Waiting => ("waiting", String::new()),
            Recorded::NeedsModifier => ("rejected", "Include the Windows key (Meta), Ctrl or Alt.".to_string()),
            Recorded::Unsupported => ("rejected", "SnipBoard can't use that key. Try a letter, number or function key.".to_string()),
            Recorded::Done(c) => match x11::grab(&id, &c) {
                Ok(()) => return self.shortcut_set(&id, &c),
                // KDE has it: Settings asks whether to take it over.
                Err(_) if !crate::shortcut::is_second(&id) && crate::kde::holder(&c).is_some() => return ask_to_take(&c),
                Err(e) => ("taken", format!("{} can't be used. {e}", c.display())),
            },
        };
        QString::from(json!({"status": status, "message": message}).to_string().as_str())
    }

    /// The shortcut `id` is grabbed: saves it and updates everything that shows it. If its old one came from KDE, the
    /// answer's "giveBack" says so.
    fn shortcut_set(self: Pin<&mut Self>, id: &str, c: &crate::shortcut::Combo) -> QString {
        let text = c.text();
        let mut old = String::new();
        state::update_settings(|s| {
            old = std::mem::replace(s.shortcut_mut(id), text.clone());
        });
        state::set_shortcut_problem(id, None);
        if !crate::shortcut::IDS.iter().any(|i| state::shortcut_problem(i).is_some()) {
            state::set_notice(None);
        }
        ffi::tray_set_shortcut(id, &text);
        settings_changed();
        state::notify();
        let back = state::settings().kde_shortcuts_taken.into_iter().find(|t| t.shortcut == old && old != text);
        let back = back.map(|t| json!({"shortcut": t.shortcut, "display": crate::shortcut::display(&t.shortcut), "owner": t.owner()}));
        QString::from(json!({"status": "done", "message": format!("{} is ready to use.", c.display()), "giveBack": back}).to_string().as_str())
    }

    /// Why shortcut `id` isn't working, when it's because KDE has it: the same answer as recordShortcut's "kde".
    pub fn shortcut_holder(&self, id: &QString) -> QString {
        let s = state::settings();
        match crate::shortcut::Combo::parse(s.shortcut(&id.to_string())) {
            Some(c) => ask_to_take(&c),
            None => QString::from("{}"),
        }
    }

    /// The person said yes: KDE lets go of `shortcut` ("Meta+V") and SnipBoard uses it for `id`.
    pub fn take_shortcut(self: Pin<&mut Self>, id: &QString, shortcut: &QString) -> QString {
        let id = id.to_string();
        let Some(c) = crate::shortcut::Combo::parse(&shortcut.to_string()) else { return QString::from("{}") };
        let failed = |why: &str| {
            let message = format!("{} couldn't be taken over. {why}", c.display());
            QString::from(json!({"status": "taken", "message": message}).to_string().as_str())
        };
        let held = crate::kde::holder(&c);
        if let Some(t) = &held {
            if !crate::kde::release(t) {
                return failed("KDE didn't let go of it. You can change it in KDE's System Settings, under Shortcuts.");
            }
        }
        // KDE's service lets go a moment later.
        let mut res = x11::grab(&id, &c);
        for _ in 0..20 {
            if res.is_ok() {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(50));
            res = x11::grab(&id, &c);
        }
        if let Err(e) = res {
            if let Some(t) = &held {
                crate::kde::give_back(t);
            }
            return failed(&e);
        }
        if let Some(t) = held {
            state::update_settings(|s| {
                s.kde_shortcuts_taken.retain(|o| o.shortcut != t.shortcut);
                s.kde_shortcuts_taken.push(t);
            });
        }
        self.shortcut_set(&id, &c)
    }

    /// Removes a feature's second shortcut ("snip2"); its keys are free at once.
    pub fn remove_shortcut(self: Pin<&mut Self>, id: &QString) {
        let id = id.to_string();
        if crate::shortcut::known(&id) && crate::shortcut::is_second(&id) {
            x11::ungrab(&id);
            state::set_shortcut_problem(&id, None);
            state::update_settings(|s| s.shortcut_mut(&id).clear());
            settings_changed();
        }
    }

    /// `shortcut` goes back to KDE (`yes`), or stays free; either way it isn't asked about again.
    pub fn give_back_shortcut(self: Pin<&mut Self>, shortcut: &QString, yes: bool) -> bool {
        let shortcut = shortcut.to_string();
        let taken = state::settings().kde_shortcuts_taken.into_iter().find(|t| t.shortcut == shortcut);
        state::update_settings(|s| s.kde_shortcuts_taken.retain(|t| t.shortcut != shortcut));
        match taken {
            Some(t) if yes => crate::kde::give_back(&t),
            _ => !yes,
        }
    }

    /// Brings one of SnipBoard's windows to the front with the keyboard (KWin honours this over plain Qt calls).
    pub fn activate_window(&self, title: &QString) {
        let id = ffi::window_id(&title.to_string()) as u32;
        if id != 0 {
            x11::activate(id);
        }
    }

    pub fn copy_diagnostics(&self) {
        let s = state::settings();
        let (count, root) = state::with_store(|st| (st.items().len(), st.root.display().to_string()));
        let languages = crate::ocr::languages_for(&s.ocr_language);
        let seconds: Vec<String> = crate::shortcut::IDS
            .iter()
            .map(|i| format!("{i}2"))
            .filter(|i| !s.shortcut(i).is_empty())
            .map(|i| format!("{} for {} ({})", s.shortcut(&i), crate::shortcut::base(&i), state::shortcut_problem(&i).unwrap_or_else(|| "working".into())))
            .collect();
        let seconds = if seconds.is_empty() { "none".to_string() } else { seconds.join(", ") };
        let text = format!(
            "SnipBoard {} for Linux\nQt {}, {} session, desktop {}\nClipboard shortcut: {} ({})\nSnip shortcut: {} ({})\n\
             Text extractor shortcut: {} ({})\nSecond shortcuts: {seconds}\nText recognition: {}, languages {}\n\
             Starts at login: {}\nTray icon: {}\nClipboard history: {}, {count} items in {root}\nApps not recorded: {}\n\
             Screenshots folder: {}\nSettings file: {}\n",
            env!("CARGO_PKG_VERSION"),
            ffi::qt_version(),
            std::env::var("XDG_SESSION_TYPE").unwrap_or_else(|_| "unknown".into()),
            std::env::var("XDG_CURRENT_DESKTOP").unwrap_or_else(|_| "unknown".into()),
            s.clipboard_shortcut,
            state::shortcut_problem("clipboard").unwrap_or_else(|| "working".into()),
            s.snip_shortcut,
            state::shortcut_problem("snip").unwrap_or_else(|| "working".into()),
            s.text_extractor_shortcut,
            state::shortcut_problem("textExtractor").unwrap_or_else(|| "working".into()),
            match (crate::ppocr::reads(&languages), crate::ppocr::installed()) {
                (true, true) => "PP-OCRv6, then Tesseract",
                (true, false) => "files missing (reinstall SnipBoard)",
                (false, _) => "Tesseract",
            },
            if languages.is_empty() { "none installed" } else { &languages },
            if crate::autostart::is_on() { "yes" } else { "no" },
            if state::tray_shown() { "shown" } else { "not available" },
            if s.clipboard_enabled { "on" } else { "off" },
            if s.clipboard_excluded_apps.is_empty() { "none".to_string() } else { s.clipboard_excluded_apps.join(", ") },
            s.screenshots_dir().display(),
            state::settings_path().display(),
        );
        ffi::copy_text(&text);
    }

    pub fn refresh(mut self: Pin<&mut Self>) {
        let query = self.rust().query.clone();
        let (json, count, pinned, top) = state::with_store(|s| {
            let list: Vec<serde_json::Value> = s.search(&query).into_iter().map(|it| row(s, it)).collect();
            let top = s.items().iter().find(|i| !i.pinned).map(|i| i.id.to_string()).unwrap_or_default();
            (
                serde_json::to_string(&list).unwrap_or_else(|_| "[]".into()),
                s.items().len() as i32,
                s.pinned_count() as i32,
                top,
            )
        });
        self.as_mut().set_count(count);
        self.as_mut().set_pinned_count(pinned);
        self.as_mut().set_top_history_id(QString::from(top.as_str()));
        self.as_mut().set_items(QString::from(json.as_str()));
        self.as_mut().set_notice(QString::from(state::notice().unwrap_or_default().as_str()));
    }

    pub fn search(mut self: Pin<&mut Self>, query: &QString) {
        self.as_mut().rust_mut().query = query.to_string();
        self.refresh();
    }

    pub fn toggle_pin(self: Pin<&mut Self>, id: &QString) {
        if let Some(id) = parse_id(id) {
            state::with_store(|s| s.toggle_pin(id));
            state::notify();
        }
    }

    pub fn send_to_top(self: Pin<&mut Self>, id: &QString) {
        if let Some(id) = parse_id(id) {
            state::with_store(|s| s.send_to_top(id));
            state::notify();
        }
    }

    pub fn move_item(self: Pin<&mut Self>, id: &QString, section_index: i32) {
        if let Some(id) = parse_id(id) {
            state::with_store(|s| s.move_within_section(id, section_index.max(0) as usize));
            state::notify();
        }
    }

    pub fn delete_items(self: Pin<&mut Self>, ids_json: &QString) {
        let ids = parse_ids(ids_json);
        if !ids.is_empty() {
            state::with_store(|s| s.delete(&ids));
            state::notify();
        }
    }

    pub fn clear_all(self: Pin<&mut Self>) {
        state::with_store(|s| s.clear_all());
        state::notify();
    }

    pub fn copy_item(self: Pin<&mut Self>, id: &QString, plain_text_only: bool) -> bool {
        parse_id(id).and_then(|id| paste::restore_item(id, plain_text_only)).is_some()
    }

    /// An entry's whole text, for reading beside the panel: JSON {text, characters, cut}, at most `most` characters.
    pub fn full_text(&self, id: &QString, most: i32) -> QString {
        let text = parse_id(id)
            .and_then(|id| state::with_store(|s| s.items().iter().find(|i| i.id == id).and_then(|i| s.plain_text(i))))
            .unwrap_or_default();
        let text = text.replace("\r\n", "\n").replace('\t', "    ");
        let text = text.trim_matches('\n').trim_end();
        let characters = text.chars().count();
        let most = most.max(0) as usize;
        let shown: String = text.chars().take(most).collect();
        QString::from(json!({"text": shown, "characters": characters, "cut": characters > most}).to_string().as_str())
    }

    pub fn paste(self: Pin<&mut Self>, ids_json: &QString, plain_text_only: bool) {
        paste::paste(parse_ids(ids_json), plain_text_only);
    }

    pub fn image_doc(&self, id: &QString) -> QString {
        let Some(id) = parse_id(id) else { return QString::default() };
        let png = state::with_store(|s| {
            let it = s.item(id)?.clone();
            s.snapshot(&it).data(crate::clip::model::PNG).map(|d| d.to_vec())
        });
        match png {
            Some(png) => QString::from(ffi::snip_load_png(&png).as_str()),
            None => QString::default(),
        }
    }

    pub fn preferred_height(&self) -> f64 {
        state::settings().preferred_height(chrono::Utc::now())
    }

    pub fn height_for_tiles(&self, n: i32) -> f64 {
        settings::height_for_tiles(n.max(1) as u32)
    }

    /// Where the panel opens, as JSON {x, y, h, placement}.
    pub fn placement(&self, height: f64) -> QString {
        let dpr = ffi::device_pixel_ratio().max(0.1);
        let screens: Vec<Screen> = ffi::screens()
            .iter()
            .map(|g| Screen {
                full: Rect { x: g.x as f64, y: g.y as f64, w: g.w as f64, h: g.h as f64 },
                available: Rect { x: g.ax as f64, y: g.ay as f64, w: g.aw as f64, h: g.ah as f64 },
            })
            .collect();
        let target = x11::last_external_window();
        let window = (target != 0)
            .then(|| x11::frame_rect(target))
            .flatten()
            .map(|(x, y, w, h)| Rect { x: x as f64 / dpr, y: y as f64 / dpr, w: w as f64 / dpr, h: h as f64 / dpr });
        let m = ffi::cursor_pos();
        let (r, p) = placement::frame(settings::PANEL_WIDTH, height, window, (m.x as f64, m.y as f64), &screens);
        QString::from(json!({"x": r.x.round(), "y": r.y.round(), "h": r.h.round(), "placement": p.name()}).to_string().as_str())
    }

    pub fn remember_stretch(self: Pin<&mut Self>, height: f64) {
        if state::settings().clipboard_tiles_shown == 0 {
            state::update_settings(|s| {
                s.clipboard_stretch_height = Some(height);
                s.clipboard_stretched_at = Some(chrono::Utc::now());
            });
        }
    }

    pub fn confirm_clear(&self) -> bool {
        state::settings().clipboard_confirm_clear
    }

    pub fn set_confirm_clear(self: Pin<&mut Self>, on: bool) {
        state::update_settings(|s| s.clipboard_confirm_clear = on);
    }

    /// The panel is on screen (or was resized): blur behind it, and give it the keyboard.
    pub fn panel_shown(self: Pin<&mut Self>, title: &QString, width: i32, height: i32, activate: bool) {
        let id = ffi::window_id(&title.to_string()) as u32;
        if std::env::var_os("SNIPBOARD_DEBUG").is_some() {
            eprintln!("panel shown: window {id:#x}, {width}x{height}, activate {activate}");
        }
        if id == 0 {
            return;
        }
        x11::stand_alone(id);
        let dpr = ffi::device_pixel_ratio();
        x11::set_blur(id, (width as f64 * dpr).round() as u32, (height as f64 * dpr).round() as u32, (10.0 * dpr).round() as u32);
        if activate {
            x11::activate(id);
        }
    }

    pub fn dismiss_notice(mut self: Pin<&mut Self>) {
        state::set_notice(None);
        self.as_mut().set_notice(QString::from(""));
    }

    pub fn quit(self: Pin<&mut Self>) {
        ffi::app_quit();
    }
}

/// Settings' question before a KDE shortcut is taken over ("kde"), or "free" if KDE doesn't have it.
fn ask_to_take(c: &crate::shortcut::Combo) -> QString {
    let answer = match crate::kde::holder(c) {
        Some(t) => json!({"status": "kde", "message": "", "shortcut": c.text(), "display": c.display(), "owner": t.owner()}),
        None => json!({"status": "free", "message": "", "shortcut": c.text(), "display": c.display()}),
    };
    QString::from(answer.to_string().as_str())
}
