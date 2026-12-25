//! Snipping as seen from QML (Mac: CaptureCoordinator, OutputService, the snipping half of AppSettings): freezing
//! the screens, cutting out the chosen area, and what happens right after a snip (clipboard, clipboard history,
//! auto-save). The editor draws in QML and hands its finished picture back here to copy.

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[qproperty(QString, config)]
        #[qproperty(QString, snip_shortcut, cxx_name = "snipShortcut")]
        type Snipper = super::SnipperRust;
    }

    unsafe extern "RustQt" {
        /// Text recognition finished (from `recognize`): `result` is JSON {ok, text, error, lines}.
        #[qsignal]
        #[cxx_name = "ocrFinished"]
        fn ocr_finished(self: Pin<&mut Snipper>, request: i32, result: QString);

        #[qinvokable]
        fn recognize(self: Pin<&mut Snipper>, doc: &QString, mode: &QString, px: f64, py: f64, pixel_ratio: f64, request: i32);
        #[qinvokable]
        #[cxx_name = "scanRendered"]
        fn scan_rendered(self: Pin<&mut Snipper>, path: &QString, pixel_ratio: f64, request: i32);
        #[qinvokable]
        #[cxx_name = "shortcutFor"]
        fn shortcut_for(self: &Snipper, key: i32, modifiers: i32) -> QString;
        #[qinvokable]
        #[cxx_name = "ocrLanguages"]
        fn ocr_languages(self: &Snipper) -> QString;
        #[qinvokable]
        fn refresh(self: Pin<&mut Snipper>);
        #[qinvokable]
        #[cxx_name = "beginCapture"]
        fn begin_capture(self: Pin<&mut Snipper>) -> QString;
        #[qinvokable]
        #[cxx_name = "pixelColor"]
        fn pixel_color(self: &Snipper, screen: i32, x: f64, y: f64) -> QString;
        #[qinvokable]
        #[cxx_name = "captureRegion"]
        fn capture_region(self: Pin<&mut Snipper>, screen: i32, x: f64, y: f64, w: f64, h: f64, mask: &QString, ink: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "captureFull"]
        fn capture_full(self: Pin<&mut Snipper>) -> QString;
        #[qinvokable]
        #[cxx_name = "endCapture"]
        fn end_capture(self: Pin<&mut Snipper>);
        #[qinvokable]
        fn deliver(self: Pin<&mut Snipper>, doc: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "docInfo"]
        fn doc_info(self: &Snipper, doc: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "dropDoc"]
        fn drop_doc(self: Pin<&mut Snipper>, doc: &QString);
        #[qinvokable]
        #[cxx_name = "openImage"]
        fn open_image(self: Pin<&mut Snipper>, url: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "copyRendered"]
        fn copy_rendered(self: Pin<&mut Snipper>, path: &QString, tag: &QString) -> bool;
        #[qinvokable]
        #[cxx_name = "savePicture"]
        fn save_picture(self: &Snipper, path: &QString, data_url: &QString) -> bool;
        #[qinvokable]
        #[cxx_name = "tempPath"]
        fn temp_path(self: &Snipper, name: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "saveName"]
        fn save_name(self: &Snipper) -> QString;
        #[qinvokable]
        #[cxx_name = "folderUrl"]
        fn folder_url(self: &Snipper) -> QString;
        #[qinvokable]
        #[cxx_name = "urlToPath"]
        fn url_to_path(self: &Snipper, url: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "openFolder"]
        fn open_folder(self: &Snipper);
        #[qinvokable]
        #[cxx_name = "warmUpReader"]
        fn warm_up_reader(self: &Snipper);
        #[qinvokable]
        #[cxx_name = "copyText"]
        fn copy_text(self: &Snipper, text: &QString);
        #[qinvokable]
        #[cxx_name = "setOption"]
        fn set_option(self: Pin<&mut Snipper>, name: &QString, value: &QString);
        #[qinvokable]
        #[cxx_name = "chooseFolder"]
        fn choose_folder(self: Pin<&mut Snipper>, url: &QString);
        #[qinvokable]
        #[cxx_name = "grabKeyboard"]
        fn grab_keyboard(self: &Snipper, title: &QString) -> bool;
        #[qinvokable]
        #[cxx_name = "releaseKeyboard"]
        fn release_keyboard(self: &Snipper, title: &QString);
        #[qinvokable]
        #[cxx_name = "sampleDoc"]
        fn sample_doc(self: Pin<&mut Snipper>) -> QString;
        #[qinvokable]
        #[cxx_name = "screenAt"]
        fn screen_at(self: &Snipper) -> QString;
    }

    impl cxx_qt::Initialize for Snipper {}
    impl cxx_qt::Threading for Snipper {}
}

use core::pin::Pin;
use std::path::{Path, PathBuf};

use chrono::{Local, Utc};
use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::QString;
use serde_json::{json, Value};

use crate::clip::model::{Entry, Snapshot, PNG};
use crate::ppocr::Picture;
use crate::ocr;
use crate::qt_clipboard::{ffi, qt_image_info, take_png};
use crate::{settings, state, x11};

#[derive(Default)]
pub struct SnipperRust {
    config: QString,
    snip_shortcut: QString,
    /// Counts captures, so each frozen picture gets a fresh URL (QML caches images by URL).
    generation: u32,
}

impl cxx_qt::Initialize for qobject::Snipper {
    fn initialize(self: Pin<&mut Self>) {
        self.refresh();
    }
}

fn qs(s: &str) -> QString {
    QString::from(s)
}

/// "~/Pictures/Screenshots" for showing a path.
fn tilde(p: &Path) -> String {
    let home = std::env::var("HOME").unwrap_or_default();
    let s = p.display().to_string();
    if !home.is_empty() && s.starts_with(&home) {
        format!("~{}", &s[home.len()..])
    } else {
        s
    }
}

/// "Screenshot 2026-12-07 101530.png" (Mac: OutputService.timestampedName).
pub fn timestamped_name(prefix: &str, ext: &str, t: chrono::DateTime<Local>) -> String {
    format!("{prefix} {}.{ext}", t.format("%Y-%m-%d %H%M%S"))
}

/// The name itself if it's free in `folder`, else "name (1).png", "name (2).png", …
pub fn unique_path(folder: &Path, name: &str) -> PathBuf {
    let first = folder.join(name);
    if !first.exists() {
        return first;
    }
    let (stem, ext) = match name.rsplit_once('.') {
        Some((s, e)) => (s.to_string(), format!(".{e}")),
        None => (name.to_string(), String::new()),
    };
    (1..).map(|i| folder.join(format!("{stem} ({i}){ext}"))).find(|p| !p.exists()).unwrap()
}

/// Puts a PNG on the clipboard and, while clipboard history is on, into the history (Mac: adoptOwnWrite). A tag
/// makes copies from one editing session replace each other.
fn copy_png(png: Vec<u8>, tag: Option<String>) -> bool {
    let ok = ffi::write_clipboard(&[ffi::MimeEntry { format: PNG.into(), data: png.clone() }]);
    if ok && state::settings().clipboard_enabled {
        let snap = Snapshot { entries: vec![Entry { format: PNG.into(), data: png.clone() }] };
        let added = state::with_store(|s| s.add(&snap, Some("snipboard".into()), tag, Utc::now(), &qt_image_info));
        if let Some(item) = added {
            state::notify();
            ocr::index_image_later(&item, png);
        }
    }
    ok
}

/// Puts text on the clipboard and into the history, like copy_png (Mac: OutputService.copy(text:)).
pub fn copy_text_adopting(text: &str) {
    ffi::copy_text(text);
    if state::settings().clipboard_enabled && !text.is_empty() {
        let added = state::with_store(|s| s.add(&Snapshot::text(text), Some("snipboard".into()), None, Utc::now(), &qt_image_info)).is_some();
        if added {
            state::notify();
        }
    }
}

/// The recognition settings, read on the Qt thread (settings live there) and handed to the worker.
#[derive(Clone)]
pub struct OcrOptions {
    pub language: String,
    pub technical: bool,
    pub correction: bool,
}

impl OcrOptions {
    pub fn current() -> Self {
        let s = state::settings();
        OcrOptions { language: s.ocr_language, technical: s.ocr_technical_text, correction: s.ocr_language_correction }
    }
}

/// The text in a picture (PNG), for the AI box (runs on a worker thread). "" when there is none.
pub fn text_in(png: &[u8], o: &OcrOptions) -> String {
    let doc = ffi::snip_load_png(png);
    let pic = Picture::from_doc(&doc);
    ffi::snip_drop(&doc);
    let Some(pic) = pic else { return String::new() };
    let o = OcrOptions { technical: false, ..o.clone() };
    match ocr::read(&pic, 1.0, false, true, false, &o) {
        Ok((lines, _)) => ocr::format(&lines, ocr::Mode::Region, false).trim().to_string(),
        Err(_) => String::new(),
    }
}

/// Reads a picture and lays its text out for `mode` (runs on a worker thread). JSON for QML.
fn recognize_picture(pic: &Picture, pixel_ratio: f64, mode: ocr::Mode, scan: bool, o: &OcrOptions) -> Value {
    let table = !scan && mode == ocr::Mode::Table;
    match ocr::read(pic, pixel_ratio, table, !scan && !table, false, o) {
        Err(e) => json!({"ok": false, "text": "", "error": e, "lines": []}),
        Ok((lines, langs)) => {
            // Text Extractor lays the text out like PowerToys; the editor's Scan text keeps the Mac's layout.
            let text = if scan { ocr::format(&lines, mode, o.technical) } else { ocr::format_extractor(&lines, mode, o.technical, &langs) };
            let r = |r: &ocr::Rect| json!({"x": r.x, "y": r.y, "w": r.w, "h": r.h});
            let list: Vec<Value> = lines
                .iter()
                .map(|l| {
                    let words: Vec<Value> = l.words.iter().map(|w| json!({"text": w.text, "rect": r(&w.rect)})).collect();
                    json!({"text": l.words.iter().map(|w| w.text.as_str()).collect::<Vec<_>>().join(" "), "rect": r(&l.rect), "words": words})
                })
                .collect();
            json!({"ok": true, "text": text, "error": "", "lines": list})
        }
    }
}

pub fn runtime_dir() -> PathBuf {
    let base = std::env::var_os("XDG_RUNTIME_DIR").map(PathBuf::from).filter(|p| p.is_dir()).unwrap_or_else(std::env::temp_dir);
    let d = base.join(format!("snipboard-{}", std::process::id()));
    let _ = std::fs::create_dir_all(&d);
    d
}

/// A file:// URL (from a file dialog) as a path.
pub fn url_path(url: &str) -> String {
    let Some(rest) = url.strip_prefix("file://") else { return url.to_string() };
    let bytes = rest.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(b) = u8::from_str_radix(&rest[i + 1..i + 3], 16) {
                out.push(b);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn file_url(p: &Path) -> String {
    let mut s = String::from("file://");
    for b in p.display().to_string().bytes() {
        if b.is_ascii_alphanumeric() || b"/-_.~".contains(&b) {
            s.push(b as char);
        } else {
            s.push_str(&format!("%{b:02X}"));
        }
    }
    s
}

impl qobject::Snipper {
    /// Re-reads the snipping settings into `config` (JSON) and `snipShortcut`.
    pub fn refresh(mut self: Pin<&mut Self>) {
        let s = state::settings();
        let dir = s.screenshots_dir();
        let cfg = json!({
            "mode": s.snip_mode,
            "delay": s.snip_delay,
            "autoCopy": s.auto_copy_screenshots,
            "autoSave": s.auto_save_screenshots,
            "folder": tilde(&dir),
            "folderUrl": file_url(&dir),
            "askToSave": s.ask_to_save_screenshots,
            "multipleWindows": s.multiple_windows,
            "addBorder": s.add_border,
            "borderThickness": s.border_thickness,
            "borderColor": s.border_color,
            "toolbarOnMouse": s.toolbar_on_mouse_display,
            "snipThenClose": s.snip_then_close,
            "snipShortcut": crate::shortcut::display(&s.snip_shortcut),
            "snipShortcutProblem": state::shortcut_problem("snip").unwrap_or_default(),
            "clipboardShortcut": crate::shortcut::display(&s.clipboard_shortcut),
            "snipShortcut2": crate::shortcut::display(&s.snip_shortcut2),
            "snipShortcut2Problem": state::shortcut_problem("snip2").unwrap_or_default(),
            "textExtractorShortcut2": crate::shortcut::display(&s.text_extractor_shortcut2),
            "textExtractorShortcut2Problem": state::shortcut_problem("textExtractor2").unwrap_or_default(),
            "clipboardEnabled": s.clipboard_enabled,
            "textExtractorShortcut": crate::shortcut::display(&s.text_extractor_shortcut),
            "textExtractorShortcutProblem": state::shortcut_problem("textExtractor").unwrap_or_default(),
            "ocrLanguageCorrection": s.ocr_language_correction,
            "ocrTechnicalText": s.ocr_technical_text,
            "ocrLanguage": s.ocr_language,
            "ocrLanguageTitle": ocr::language_title(&s.ocr_language),
            "extractorSingleLine": s.extractor_single_line,
            "extractorTable": s.extractor_table,
        });
        self.as_mut().set_snip_shortcut(qs(&crate::shortcut::display(&s.snip_shortcut)));
        self.as_mut().set_config(qs(&cfg.to_string()));
    }

    /// Freezes every screen and lists what the overlay needs: the screens (with their pictures), the windows that
    /// Window mode can pick (logical coordinates, front to back), and where the mouse is.
    pub fn begin_capture(mut self: Pin<&mut Self>) -> QString {
        self.as_mut().rust_mut().generation += 1;
        let g = self.rust().generation;
        let dpr = ffi::device_pixel_ratio().max(0.1);
        let screens: Vec<Value> = ffi::snip_grab()
            .iter()
            .map(|s| {
                json!({"index": s.index, "x": s.x, "y": s.y, "w": s.w, "h": s.h, "pw": s.pw, "ph": s.ph, "name": s.name,
                       "url": format!("image://snip/screen{}?g={g}", s.index)})
            })
            .collect();
        let windows: Vec<Value> = x11::pickable_windows()
            .iter()
            .map(|w| {
                json!({"x": w.x as f64 / dpr, "y": w.y as f64 / dpr, "w": w.w as f64 / dpr, "h": w.h as f64 / dpr, "title": w.title})
            })
            .collect();
        let m = ffi::cursor_pos();
        let s = state::settings();
        QString::from(
            json!({"screens": screens, "windows": windows, "mouse": {"x": m.x, "y": m.y},
                   "mode": s.snip_mode, "toolbarOnMouse": s.toolbar_on_mouse_display})
            .to_string()
            .as_str(),
        )
    }

    pub fn pixel_color(&self, screen: i32, x: f64, y: f64) -> QString {
        qs(&ffi::snip_pixel(screen, x, y))
    }

    /// Cuts out a rectangle of one frozen screen (in that screen's own coordinates), with an optional freeform
    /// outline and quick-markup ink (both JSON). Returns the new picture's id, or "" if the area was empty.
    #[allow(clippy::too_many_arguments)]
    pub fn capture_region(self: Pin<&mut Self>, screen: i32, x: f64, y: f64, w: f64, h: f64, mask: &QString, ink: &QString) -> QString {
        qs(&ffi::snip_region(screen, x, y, w, h, &mask.to_string(), &ink.to_string()))
    }

    pub fn capture_full(self: Pin<&mut Self>) -> QString {
        qs(&ffi::snip_full())
    }

    pub fn end_capture(self: Pin<&mut Self>) {
        ffi::snip_drop_screens();
    }

    /// What happens right after a snip (Mac: CaptureCoordinator.deliver): the border if it's on, then the
    /// clipboard (and clipboard history), then auto-save. Returns JSON {url, w, h, outcome: saved|failed|off,
    /// snipThenClose}.
    pub fn deliver(self: Pin<&mut Self>, doc: &QString) -> QString {
        let id = doc.to_string();
        let s = state::settings();
        if s.add_border {
            ffi::snip_border(&id, s.border_thickness, &s.border_color);
        }
        let png = take_png(|b| ffi::snip_png(&id, b));
        if let Some(png) = png.clone() {
            copy_png(png, None);
        }
        let mut outcome = "off";
        let mut saved = String::new();
        if s.auto_save_screenshots {
            outcome = "failed";
            let dir = s.screenshots_dir();
            if std::fs::create_dir_all(&dir).is_ok() {
                let path = unique_path(&dir, &timestamped_name(&s.image_file_prefix, "png", Local::now()));
                if let Some(png) = &png {
                    if std::fs::write(&path, png).is_ok() {
                        outcome = "saved";
                        saved = path.display().to_string();
                    }
                }
            }
            if outcome == "failed" {
                eprintln!("SnipBoard: couldn't save the screenshot in {}", dir.display());
            }
        }
        let size = ffi::snip_size(&id);
        QString::from(
            json!({"url": format!("image://snip/{id}"), "doc": id, "w": size.width, "h": size.height,
                   "outcome": outcome, "saved": saved, "snipThenClose": s.snip_then_close})
            .to_string()
            .as_str(),
        )
    }

    pub fn doc_info(&self, doc: &QString) -> QString {
        let id = doc.to_string();
        let size = ffi::snip_size(&id);
        QString::from(
            json!({"ok": size.ok, "doc": id, "url": format!("image://snip/{id}"), "w": size.width, "h": size.height}).to_string().as_str(),
        )
    }

    pub fn drop_doc(self: Pin<&mut Self>, doc: &QString) {
        ffi::snip_drop(&doc.to_string());
    }

    /// "Open file": a picture from disk, for the editor. Returns its id, or "" if it couldn't be read.
    pub fn open_image(self: Pin<&mut Self>, url: &QString) -> QString {
        qs(&ffi::snip_load_file(&url_path(&url.to_string())))
    }

    /// The editor's finished picture (saved by QML at `path`) goes to the clipboard and clipboard history.
    pub fn copy_rendered(self: Pin<&mut Self>, path: &QString, tag: &QString) -> bool {
        let p = path.to_string();
        let Ok(png) = std::fs::read(&p) else { return false };
        let _ = std::fs::remove_file(&p);
        let tag = tag.to_string();
        copy_png(png, (!tag.is_empty()).then_some(tag))
    }

    /// Writes the editor's finished picture (a "data:image/…;base64," address) to a file.
    pub fn save_picture(&self, path: &QString, data_url: &QString) -> bool {
        let url = data_url.to_string();
        let picture = url.split_once(";base64,").and_then(|(_, d)| crate::format::from_base64(d)).filter(|p| !p.is_empty());
        picture.is_some_and(|p| std::fs::write(path.to_string(), p).is_ok())
    }

    /// A private scratch file for the editor (in the runtime folder, removed with the session).
    pub fn temp_path(&self, name: &QString) -> QString {
        let n = name.to_string().replace('/', "_");
        qs(&runtime_dir().join(n).display().to_string())
    }

    pub fn save_name(&self) -> QString {
        qs(&timestamped_name(&state::settings().image_file_prefix, "png", Local::now()))
    }

    pub fn folder_url(&self) -> QString {
        let dir = state::settings().screenshots_dir();
        let _ = std::fs::create_dir_all(&dir);
        qs(&file_url(&dir))
    }

    pub fn url_to_path(&self, url: &QString) -> QString {
        qs(&url_path(&url.to_string()))
    }

    pub fn open_folder(&self) {
        let dir = state::settings().screenshots_dir();
        let _ = std::fs::create_dir_all(&dir);
        ffi::open_url(&file_url(&dir));
    }

    /// Text Extractor has opened: the reading models load now, so the first reading is as quick as the next.
    pub fn warm_up_reader(&self) {
        crate::ppocr::warm_up(state::settings().ocr_language);
    }

    pub fn copy_text(&self, text: &QString) {
        copy_text_adopting(&text.to_string());
    }

    /// Reads the text in picture `doc` on a worker thread; `ocrFinished(request, …)` follows. `mode` is region,
    /// singleLine, table or word (the word under px, py, in the picture's pixels). `pixel_ratio` is the picture's
    /// pixels per screen point (2 on HiDPI screens).
    pub fn recognize(self: Pin<&mut Self>, doc: &QString, mode: &QString, px: f64, py: f64, pixel_ratio: f64, request: i32) {
        let thread = self.qt_thread();
        let finish = move |v: Value| {
            let text = v.to_string();
            let _ = thread.queue(move |obj| obj.ocr_finished(request, QString::from(text.as_str())));
        };
        let Some(pic) = Picture::from_doc(&doc.to_string()) else {
            finish(json!({"ok": false, "text": "", "error": "There's no picture to read.", "lines": []}));
            return;
        };
        let scan = mode.to_string() == "scan";
        let m = match mode.to_string().as_str() {
            "singleLine" => ocr::Mode::SingleLine,
            "table" => ocr::Mode::Table,
            "word" => ocr::Mode::Word(px, py),
            _ => ocr::Mode::Region,
        };
        let o = OcrOptions::current();
        std::thread::spawn(move || finish(recognize_picture(&pic, pixel_ratio, m, scan, &o)));
    }

    /// The editor's Scan text: reads the picture QML saved at `path` (a scratch file, removed here).
    pub fn scan_rendered(mut self: Pin<&mut Self>, path: &QString, pixel_ratio: f64, request: i32) {
        let p = path.to_string();
        let id = ffi::snip_load_file(&p);
        if Path::new(&p).starts_with(runtime_dir()) {
            let _ = std::fs::remove_file(&p);
        }
        self.as_mut().recognize(&qs(&id), &qs("scan"), 0.0, 0.0, pixel_ratio, request);
        if !id.is_empty() {
            ffi::snip_drop(&id);
        }
    }

    /// Which of SnipBoard's shortcuts a key press is ("snip", "textExtractor", "clipboard" or ""). The snip overlay
    /// holds the keyboard, so the global shortcuts don't reach SnipBoard while it is open; it asks here instead.
    pub fn shortcut_for(&self, key: i32, modifiers: i32) -> QString {
        use crate::shortcut::{Combo, Recorded};
        let Recorded::Done(c) = Combo::from_qt(key, modifiers) else { return qs("") };
        let s = state::settings();
        let same = |t: &str| Combo::parse(t).is_some_and(|o| o.text() == c.text());
        let id = crate::shortcut::IDS.into_iter().find(|id| same(s.shortcut(id)) || same(s.shortcut(&format!("{id}2"))));
        qs(id.unwrap_or_default())
    }

    /// The recognition languages for Settings: "Automatic", then each installed Tesseract language. JSON.
    pub fn ocr_languages(&self) -> QString {
        let mut list = vec![json!({"code": "auto", "title": ocr::language_title("auto")})];
        let mut inst: Vec<(String, String)> = ocr::installed_languages().into_iter().map(|c| (ocr::language_title(&c), c)).collect();
        inst.sort();
        list.extend(inst.into_iter().map(|(t, c)| json!({"code": c, "title": t})));
        qs(&Value::Array(list).to_string())
    }

    /// Changes one snipping setting. `value` is JSON (true, 3, "window", …); bad values are ignored.
    pub fn set_option(mut self: Pin<&mut Self>, name: &QString, value: &QString) {
        let Ok(v) = serde_json::from_str::<Value>(&value.to_string()) else { return };
        let name = name.to_string();
        state::update_settings(|s| match (name.as_str(), &v) {
            ("mode", Value::String(m)) if settings::SNIP_MODES.contains(&m.as_str()) => s.snip_mode = m.clone(),
            ("delay", Value::Number(n)) => {
                if let Some(d) = n.as_u64().map(|d| d as u32).filter(|d| settings::SNIP_DELAYS.contains(d)) {
                    s.snip_delay = d;
                }
            }
            ("autoCopy", Value::Bool(b)) => s.auto_copy_screenshots = *b,
            ("autoSave", Value::Bool(b)) => s.auto_save_screenshots = *b,
            ("askToSave", Value::Bool(b)) => s.ask_to_save_screenshots = *b,
            ("multipleWindows", Value::Bool(b)) => s.multiple_windows = *b,
            ("addBorder", Value::Bool(b)) => s.add_border = *b,
            ("borderThickness", Value::Number(n)) => {
                if let Some(t) = n.as_u64().map(|t| t as u32).filter(|t| settings::BORDER_THICKNESSES.contains(t)) {
                    s.border_thickness = t;
                }
            }
            ("borderColor", Value::String(c)) if settings::valid_color(c) => s.border_color = c.to_uppercase(),
            ("toolbarOnMouse", Value::Bool(b)) => s.toolbar_on_mouse_display = *b,
            ("snipThenClose", Value::Bool(b)) => s.snip_then_close = *b,
            // Mac: correction and technical text exclude each other, and so do Single line and Table.
            ("ocrLanguageCorrection", Value::Bool(b)) => {
                s.ocr_language_correction = *b;
                if *b {
                    s.ocr_technical_text = false;
                }
            }
            ("ocrTechnicalText", Value::Bool(b)) => {
                s.ocr_technical_text = *b;
                if *b {
                    s.ocr_language_correction = false;
                }
            }
            ("ocrLanguage", Value::String(l)) if settings::valid_ocr_language(l) => s.ocr_language = l.clone(),
            ("extractorSingleLine", Value::Bool(b)) => {
                s.extractor_single_line = *b;
                if *b {
                    s.extractor_table = false;
                }
            }
            ("extractorTable", Value::Bool(b)) => {
                s.extractor_table = *b;
                if *b {
                    s.extractor_single_line = false;
                }
            }
            _ => {}
        });
        self.as_mut().refresh();
    }

    /// "Change" under "Automatically save original screenshots": the folder picked in the folder dialog.
    pub fn choose_folder(mut self: Pin<&mut Self>, url: &QString) {
        let p = url_path(&url.to_string());
        if Path::new(&p).is_absolute() {
            state::update_settings(|s| s.screenshots_folder = p);
            self.as_mut().refresh();
        }
    }

    pub fn grab_keyboard(&self, title: &QString) -> bool {
        ffi::grab_keyboard(&title.to_string())
    }

    pub fn release_keyboard(&self, title: &QString) {
        ffi::release_keyboard(&title.to_string());
    }

    /// The Mac pictures' sample snip (a code card on a blue gradient), for `--screenshot`.
    pub fn sample_doc(self: Pin<&mut Self>) -> QString {
        let png = take_png(|b| {
            ffi::sample_image_png(b);
            true
        })
        .unwrap_or_default();
        qs(&ffi::snip_load_png(&png))
    }

    /// The screen under the mouse (logical geometry and its usable area), for placing windows.
    pub fn screen_at(&self) -> QString {
        let m = ffi::cursor_pos();
        let all = ffi::screens();
        let s = all.iter().find(|s| m.x >= s.x && m.x < s.x + s.w && m.y >= s.y && m.y < s.y + s.h).or(all.first());
        match s {
            Some(s) => QString::from(
                json!({"x": s.x, "y": s.y, "w": s.w, "h": s.h, "ax": s.ax, "ay": s.ay, "aw": s.aw, "ah": s.ah}).to_string().as_str(),
            ),
            None => qs("{}"),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::TimeZone;

    #[test]
    fn file_names_follow_the_mac() {
        let t = Local.with_ymd_and_hms(2026, 11, 8, 18, 45, 12).unwrap();
        assert_eq!(timestamped_name("Screenshot", "png", t), "Screenshot 2026-11-08 184512.png");
        let dir = std::env::temp_dir().join(format!("snipboard-names-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        assert_eq!(unique_path(&dir, "a.png"), dir.join("a.png"));
        std::fs::write(dir.join("a.png"), b"x").unwrap();
        std::fs::write(dir.join("a (1).png"), b"x").unwrap();
        assert_eq!(unique_path(&dir, "a.png"), dir.join("a (2).png"));
        let _ = std::fs::remove_dir_all(dir);
        assert_eq!(url_path("file:///home/pat/My%20Pictures/a.png"), "/home/pat/My Pictures/a.png");
        assert_eq!(file_url(Path::new("/home/pat/My Pictures")), "file:///home/pat/My%20Pictures");
    }
}
