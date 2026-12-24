//! What the formatting engine (format.rs) needs from Qt: the computer's fonts, formatted text as copied, and pictures.

use crate::format::{self, Picture, Rich, TileEditor};
use crate::qt_clipboard::{ffi, png_of, take_png};

/// Pictures on a tile are at most this many pixels a side, and shown at most this wide where they're pasted.
const MOST_PIXELS: u32 = 1600;
const COPIED_WIDTH: u32 = 600;
const DRAWN_WIDTH: u32 = 400;

/// Reads the list of fonts once (tests name their own in SNIPBOARD_FONTS).
fn know_fonts() {
    if !format::families_known() {
        format::set_families(match std::env::var("SNIPBOARD_FONTS") {
            Ok(v) => v.split(',').map(|f| f.trim().to_string()).collect(),
            Err(_) => ffi::font_families(),
        });
    }
}

/// The look of copied web-page text.
fn rich_of(html: &str) -> Rich {
    let (html, pictures) = format::take_pictures(html);
    Rich::from_json(&ffi::html_runs(&html), &pictures, &|p| png_of(p, MOST_PIXELS, false).map(|(_, w, h)| (w, h)))
}

/// A tile to work on: its words, and its look when it has one. `own`: SnipBoard formatted it.
pub fn editor(text: &str, html: Option<&str>, own: bool, request: &str) -> TileEditor {
    know_fonts();
    let e = TileEditor::new(text, request);
    match html {
        Some(h) => e.with_rich(rich_of(h), own),
        None => e,
    }
}

/// A picture copied earlier, ready to go on a tile.
pub fn copied_picture(png: &[u8]) -> Option<Picture> {
    let (png, w, h) = png_of(png, MOST_PIXELS, false)?;
    Some(Picture::new(png, w, h, COPIED_WIDTH))
}

/// A picture a server made.
pub fn made_picture(data: &[u8]) -> Option<Picture> {
    let (png, w, h) = png_of(data, MOST_PIXELS, false)?;
    Some(Picture::new(png, w, h, DRAWN_WIDTH))
}

/// A model's drawing (an SVG in its answer).
pub fn drawn_picture(answer: &str) -> Option<Picture> {
    let svg = format::drawing(answer)?;
    let png = take_png(|b| ffi::draw_svg(&svg, DRAWN_WIDTH * 2, b))?;
    Some(Picture::new(png, DRAWN_WIDTH * 2, DRAWN_WIDTH * 2, DRAWN_WIDTH))
}

/// `snipboard --format <request> [--html] < text` (for tests): what's done without any model, as one line of JSON,
/// or the finished web-page text.
pub fn command(args: Vec<String>) -> i32 {
    if std::env::var_os("DISPLAY").is_none() && std::env::var_os("QT_QPA_PLATFORM").is_none() {
        // SAFETY: called at start, before any thread exists.
        unsafe { std::env::set_var("QT_QPA_PLATFORM", "offscreen") };
    }
    ffi::app_create();
    let Some(request) = args.first() else {
        eprintln!("Usage: snipboard --format <request> [--html] < text");
        return 2;
    };
    let mut text = String::new();
    let _ = std::io::Read::read_to_string(&mut std::io::stdin(), &mut text);
    let mut e = editor(&text, None, false, request);
    let calls = e.apply_plainly(None);
    if args.iter().any(|a| a == "--html") {
        println!("{}", e.html());
    } else {
        let note = if calls.is_none() { "needs a model".to_string() } else { e.notes.join(" ") };
        println!("{}", e.result_json(calls.as_deref(), &note, 0.0));
    }
    0
}
