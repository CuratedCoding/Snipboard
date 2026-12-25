//! The bridge to the Qt side of the clipboard engine (`cpp/clipboard_helper.cpp`).

use crate::clip::model::Entry;

/// Collects bytes handed over from C++ (clipboard formats, or a thumbnail).
#[derive(Default)]
pub struct ReadBuf {
    pub entries: Vec<Entry>,
}

impl ReadBuf {
    fn add(&mut self, format: &str, data: &[u8]) {
        self.entries.push(Entry { format: format.to_owned(), data: data.to_vec() });
    }
}

use crate::ai_run::ai_http_event;
use crate::aibridge::folder_picked;
use crate::clip::monitor::clipboard_changed;
use crate::tray_action;

#[cxx::bridge(namespace = "snipboard")]
pub mod ffi {
    pub struct MimeEntry {
        pub format: String,
        pub data: Vec<u8>,
    }

    pub struct ScreenGeom {
        pub x: i32,
        pub y: i32,
        pub w: i32,
        pub h: i32,
        pub ax: i32,
        pub ay: i32,
        pub aw: i32,
        pub ah: i32,
    }

    pub struct Point2 {
        pub x: i32,
        pub y: i32,
    }

    pub struct ImageSize {
        pub ok: bool,
        pub width: u32,
        pub height: u32,
    }

    /// One screen grabbed for a snip: its place in Qt's logical coordinates and its picture's pixel size.
    pub struct SnipScreen {
        pub index: i32,
        pub x: i32,
        pub y: i32,
        pub w: i32,
        pub h: i32,
        pub pw: i32,
        pub ph: i32,
        pub name: String,
    }

    /// One of KDE's global shortcuts (cpp/kde_shortcuts.cpp): the program ("component") and what it does ("action"),
    /// each by its id and as people see it.
    pub struct KdeShortcut {
        pub found: bool,
        pub component: String,
        pub action: String,
        pub component_name: String,
        pub action_name: String,
    }

    /// What KDE Wallet said (cpp/ai_helper.cpp).
    pub struct WalletResult {
        pub ok: bool,
        pub value: String,
        pub error: String,
    }

    extern "Rust" {
        type ReadBuf;
        fn add(self: &mut ReadBuf, format: &str, data: &[u8]);
        fn clipboard_changed();
        fn tray_action(action: &str);
        /// A streaming AI request: kind 0 = body data, 1 = finished (code = QNetworkReply error, status = HTTP
        /// status), 2 = no first sign of life in time, 3 = went quiet too long.
        fn ai_http_event(id: u32, kind: u8, code: i32, status: i32, data: &[u8]);
        /// The folder chosen in pick_folder's dialog ("" when cancelled).
        fn folder_picked(id: u32, path: &str);
    }

    unsafe extern "C++" {
        include!("snipboard/cpp/clipboard_helper.h");
        fn app_create();
        fn app_exec() -> i32;
        fn tray_icon_add(png: &[u8]);
        fn tray_start(clipboard_shortcut: &str, snip_shortcut: &str, text_shortcut: &str) -> bool;
        fn tray_set_shortcut(id: &str, shortcut: &str);
        fn copy_text(text: &str);
        fn qt_version() -> String;
        fn app_setup();
        fn start_clipboard_watch();
        fn clipboard_owned() -> bool;
        fn clipboard_formats() -> Vec<String>;
        fn read_clipboard(buf: &mut ReadBuf, max_bytes: usize) -> bool;
        fn write_clipboard(entries: &[MimeEntry]) -> bool;
        fn image_info(data: &[u8], max_pixels: u32, thumb: &mut ReadBuf) -> ImageSize;
        fn screens() -> Vec<ScreenGeom>;
        fn cursor_pos() -> Point2;
        fn device_pixel_ratio() -> f64;
        fn window_id(title: &str) -> u64;
        fn app_quit();
        fn file_icon_png(path: &str, multiple: bool, size: u32, out: &mut ReadBuf) -> bool;
        fn sample_image_png(out: &mut ReadBuf);
    }

    #[namespace = ""]
    unsafe extern "C++" {
        include!("cxx-qt-lib/qqmlapplicationengine.h");
        type QQmlApplicationEngine = cxx_qt_lib::QQmlApplicationEngine;
    }

    // Snipping (cpp/snip_helper.cpp).
    unsafe extern "C++" {
        include!("snipboard/cpp/snip_helper.h");
        fn snip_register(engine: Pin<&mut QQmlApplicationEngine>);
        fn snip_grab() -> Vec<SnipScreen>;
        fn snip_pixel(screen: i32, x: f64, y: f64) -> String;
        fn snip_region(screen: i32, x: f64, y: f64, w: f64, h: f64, mask: &str, ink: &str) -> String;
        fn snip_full() -> String;
        fn snip_drop_screens();
        fn snip_drop(id: &str);
        fn snip_border(id: &str, px: u32, color: &str) -> bool;
        fn snip_png(id: &str, out: &mut ReadBuf) -> bool;
        fn snip_save(id: &str, path: &str) -> bool;
        fn snip_load_file(path: &str) -> String;
        fn snip_load_png(png: &[u8]) -> String;
        fn snip_put_png(name: &str, png: &[u8]) -> bool;
        fn snip_size(id: &str) -> ImageSize;
        fn snip_bgr(id: &str, out: &mut ReadBuf) -> ImageSize;
        fn snip_ocr_prepare(bgr: &[u8], width: u32, height: u32, scale: f64, path: &str) -> bool;
        fn grab_keyboard(title: &str) -> bool;
        fn release_keyboard(title: &str);
        fn open_url(url: &str);
        fn pick_folder(id: u32, title: &str, start: &str);
    }

    // Reading text (cpp/ocr_engine.cpp).
    unsafe extern "C++" {
        include!("snipboard/cpp/ocr_engine.h");
        fn ocr_open(library: &str, det_path: &str, rec_path: &str) -> Result<()>;
        fn ocr_detect(data: &[f32], h: i32, w: i32) -> Result<Vec<f32>>;
        fn ocr_read(data: &[f32], n: i32, w: i32, plain: &[i32], ids: &mut Vec<i32>, probs: &mut Vec<f32>, plains: &mut Vec<f32>) -> Result<i32>;
    }

    // KDE's global shortcuts (cpp/kde_shortcuts.cpp).
    unsafe extern "C++" {
        include!("snipboard/cpp/kde_shortcuts.h");
        fn kde_shortcut_holder(key: i32) -> KdeShortcut;
        fn kde_action_keys(action: &KdeShortcut) -> Vec<i32>;
        fn kde_set_keys(action: &KdeShortcut, keys: &[i32]) -> bool;
    }

    // The AI box's formatted text and pictures (cpp/format_helper.cpp).
    unsafe extern "C++" {
        include!("snipboard/cpp/format_helper.h");
        fn font_families() -> Vec<String>;
        /// The text and look of a web page piece, as JSON (read by format::Rich::from_json).
        fn html_runs(html: &str) -> String;
        /// A picture as PNG, at most `max_pixels` a side, on white when `flat`.
        fn picture_png(data: &[u8], max_pixels: u32, flat: bool, out: &mut ReadBuf) -> ImageSize;
        /// An SVG drawing on white, `side` pixels square; false when it can't be drawn or is empty.
        fn draw_svg(svg: &str, side: u32, out: &mut ReadBuf) -> bool;
    }

    // AI requests and keys (cpp/ai_helper.cpp).
    unsafe extern "C++" {
        include!("snipboard/cpp/ai_helper.h");
        fn ai_http_start(id: u32, method: &str, url: &str, headers: &[String], body: &[u8], first_ms: u32, silence_ms: u32);
        fn ai_http_activity(id: u32);
        fn ai_http_cancel(id: u32);
        fn ai_timer(id: u32, ms: u32);
        fn wallet_call(op: &str, key: &str, value: &str) -> WalletResult;
    }
}

/// Pixel size and a small PNG preview of an image, made with Qt.
pub fn qt_image_info(data: &[u8], max_pixels: u32) -> Option<crate::clip::model::ImageInfo> {
    let mut buf = ReadBuf::default();
    let s = ffi::image_info(data, max_pixels, &mut buf);
    if !s.ok {
        return None;
    }
    Some(crate::clip::model::ImageInfo {
        width: s.width,
        height: s.height,
        thumb_png: buf.entries.pop().map(|e| e.data),
    })
}

/// Bytes Qt wrote into a ReadBuf (thumbnails, icons, the sample image).
pub fn take_png(f: impl FnOnce(&mut ReadBuf) -> bool) -> Option<Vec<u8>> {
    let mut buf = ReadBuf::default();
    if !f(&mut buf) {
        return None;
    }
    buf.entries.pop().map(|e| e.data)
}

/// A picture as PNG, at most `max_pixels` a side: its bytes and size.
pub fn png_of(data: &[u8], max_pixels: u32, flat: bool) -> Option<(Vec<u8>, u32, u32)> {
    let mut buf = ReadBuf::default();
    let s = ffi::picture_png(data, max_pixels, flat, &mut buf);
    let png = buf.entries.pop()?.data;
    s.ok.then_some((png, s.width, s.height))
}
