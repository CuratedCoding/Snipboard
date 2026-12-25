//! Text recognition (the Mac app uses Apple Vision: OCR/OCREngine.swift). PP-OCRv6 (ppocr.rs) reads the picture; the
//! `tesseract` program reads the languages it doesn't know, and anything it found nothing in. The word boxes are
//! turned back into text the way the Mac app (and PowerToys Text Extractor) lays it out: rows top to bottom, columns
//! joined by spaces or tabs, and in technical mode the original spacing and indentation.

use std::path::Path;
use std::process::Command;

use crate::ppocr::{self, Fault, Picture};
use crate::snipper::OcrOptions;

/// What the text is wanted for (PowerToys: OcrCaptureMode).
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Mode {
    Region,
    SingleLine,
    Table,
    /// The word under this point (image pixels), for a click in Text Extractor.
    Word(f64, f64),
}

#[derive(Clone, Debug, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl Rect {
    pub fn max_x(&self) -> f64 {
        self.x + self.w
    }
    pub fn max_y(&self) -> f64 {
        self.y + self.h
    }
    pub fn union(&self, o: &Rect) -> Rect {
        let x = self.x.min(o.x);
        let y = self.y.min(o.y);
        Rect { x, y, w: self.max_x().max(o.max_x()) - x, h: self.max_y().max(o.max_y()) - y }
    }
    fn contains(&self, px: f64, py: f64, slack: f64) -> bool {
        px >= self.x - slack && px <= self.max_x() + slack && py >= self.y - slack && py <= self.max_y() + slack
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Word {
    pub text: String,
    pub rect: Rect,
}

/// One line, or piece of a line, as the reader found it, in the original picture's pixels.
#[derive(Clone, Debug, PartialEq)]
pub struct Line {
    pub words: Vec<Word>,
    pub rect: Rect,
}

/// The white border snip_ocr_prepare puts round the enlarged picture.
pub const MARGIN: f64 = 20.0;

/// TSV from a prepared picture: takes off the margin, then the enlargement.
pub fn parse_tsv_margin(tsv: &str, scale: f64, margin: f64) -> Vec<Line> {
    let s = if scale > 0.0 { scale } else { 1.0 };
    let mut lines = parse_tsv(tsv, s);
    let m = margin / s;
    for l in &mut lines {
        l.rect.x -= m;
        l.rect.y -= m;
        for w in &mut l.words {
            w.rect.x -= m;
            w.rect.y -= m;
        }
    }
    lines
}

/// Reads Tesseract's TSV output. Boxes are divided by `scale` (the enlargement) so they match the original.
pub fn parse_tsv(tsv: &str, scale: f64) -> Vec<Line> {
    let scale = if scale > 0.0 { scale } else { 1.0 };
    let mut lines: Vec<(String, Line)> = Vec::new();
    for row in tsv.lines().skip(1) {
        let f: Vec<&str> = row.splitn(12, '\t').collect();
        if f.len() < 12 || f[0] != "5" {
            continue;
        }
        let text = f[11].trim();
        let conf: f64 = f[10].trim().parse().unwrap_or(-1.0);
        if text.is_empty() || conf < 0.0 {
            continue;
        }
        let n = |i: usize| f[i].trim().parse::<f64>().unwrap_or(0.0) / scale;
        let rect = Rect { x: n(6), y: n(7), w: n(8), h: n(9) };
        let key = format!("{}/{}/{}/{}", f[1], f[2], f[3], f[4]);
        let word = Word { text: text.to_string(), rect: rect.clone() };
        match lines.iter_mut().find(|(k, _)| *k == key) {
            Some((_, l)) => {
                l.rect = l.rect.union(&rect);
                l.words.push(word);
            }
            None => lines.push((key, Line { words: vec![word], rect })),
        }
    }
    lines.into_iter().map(|(_, l)| l).collect()
}

/// The typical width of one character: the median over words of three or more characters.
fn char_width(lines: &[Line]) -> f64 {
    let mut w: Vec<f64> = lines
        .iter()
        .flat_map(|l| &l.words)
        .filter_map(|wd| {
            let n = wd.text.chars().count();
            (n >= 3).then(|| wd.rect.w / n as f64)
        })
        .collect();
    if w.is_empty() {
        return 8.0;
    }
    w.sort_by(|a, b| a.partial_cmp(b).unwrap());
    w[w.len() / 2].max(1.0)
}

/// Lines that sit side by side (columns, or one line split in two) share a row; rows go top to bottom, and each
/// row left to right (Mac: OCREngine.rows).
fn rows(lines: &[Line]) -> Vec<Vec<&Line>> {
    let mut sorted: Vec<&Line> = lines.iter().collect();
    sorted.sort_by(|a, b| (a.rect.y + a.rect.h / 2.0).partial_cmp(&(b.rect.y + b.rect.h / 2.0)).unwrap());
    let mut out: Vec<Vec<&Line>> = Vec::new();
    for l in sorted {
        if let Some(row) = out.last_mut() {
            let r = &row[0].rect;
            let overlap = r.max_y().min(l.rect.max_y()) - r.y.max(l.rect.y);
            if overlap > 0.5 * r.h.min(l.rect.h) {
                row.push(l);
                continue;
            }
        }
        out.push(vec![l]);
    }
    for row in &mut out {
        row.sort_by(|a, b| a.rect.x.partial_cmp(&b.rect.x).unwrap());
    }
    out
}

/// How many spaces a gap between two words stands for. Letters are narrower than their character cells, so a gap
/// is a little wider than the spaces in it (Tesseract's boxes hug the ink; Vision's are looser, so the Mac rounds).
fn spaces(gap: f64, cw: f64) -> usize {
    (((gap - 0.3 * cw) / cw).round() as i64).max(1) as usize
}

/// A line's words, one space apart, or in technical mode as many spaces as the gap is wide.
fn line_text(l: &Line, technical: bool, cw: f64) -> String {
    let mut s = String::new();
    let mut last: Option<f64> = None;
    for w in &l.words {
        if let Some(lm) = last {
            let n = if technical { spaces(w.rect.x - lm, cw) } else { 1 };
            s.push_str(&" ".repeat(n));
        }
        s.push_str(&w.text);
        last = Some(w.rect.max_x());
    }
    s
}

/// The text for the clipboard (Mac: OCREngine.format): rows become lines; a clearly larger gap between rows keeps
/// a blank line; Table separates columns with tabs; Single line joins everything; Word picks the word under a point.
pub fn format(lines: &[Line], mode: Mode, technical: bool) -> String {
    if let Mode::Word(px, py) = mode {
        for l in lines {
            if let Some(w) = l.words.iter().find(|w| w.rect.contains(px, py, 2.0)) {
                return w.text.clone();
            }
        }
        return lines.iter().find(|l| l.rect.contains(px, py, 0.0)).map(|l| line_text(l, false, 8.0)).unwrap_or_default();
    }
    let rws = rows(lines);
    if rws.is_empty() {
        return String::new();
    }
    let cw = char_width(lines);
    let mut heights: Vec<f64> = lines.iter().map(|l| l.rect.h).collect();
    heights.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let line_h = heights[heights.len() / 2];
    let left = lines.iter().map(|l| l.rect.x).fold(f64::INFINITY, f64::min);

    let mut out: Vec<String> = Vec::new();
    let mut prev_bottom: Option<f64> = None;
    for row in &rws {
        let top = row.iter().map(|l| l.rect.y).fold(f64::INFINITY, f64::min);
        if let Some(pb) = prev_bottom {
            if top - pb > line_h * 1.2 && mode == Mode::Region {
                out.push(String::new());
            }
        }
        let text = if mode == Mode::Table {
            row.iter().map(|l| line_text(l, false, cw)).collect::<Vec<_>>().join("\t")
        } else {
            let mut t = String::new();
            if technical {
                let indent = ((row[0].rect.x - left) / cw).round().max(0.0) as usize;
                t.push_str(&" ".repeat(indent));
            }
            let mut last: Option<f64> = None;
            for seg in row {
                if let Some(lm) = last {
                    let n = if technical { spaces(seg.rect.x - lm, cw) } else { 1 };
                    t.push_str(&" ".repeat(n));
                }
                t.push_str(&line_text(seg, technical, cw));
                last = Some(seg.rect.max_x());
            }
            t
        };
        out.push(text);
        prev_bottom = Some(row.iter().map(|l| l.rect.max_y()).fold(f64::NEG_INFINITY, f64::max));
    }
    let mut result = out.join("\n");
    if mode == Mode::SingleLine {
        result = result.replace('\n', " ");
        while result.contains("  ") {
            result = result.replace("  ", " ");
        }
    }
    if technical {
        result.trim_matches('\n').to_string()
    } else {
        result.trim().to_string()
    }
}

// ---- Text Extractor's layout ----
// Adapted from Microsoft PowerToys (PowerOCR.Core: OcrTextFormatter, TableTextFormatter).
// Copyright (c) Microsoft Corporation. Licensed under the MIT License; see THIRD-PARTY-NOTICES.md.

/// Chinese and Japanese are written without spaces between words (PowerToys `UsesSpaces`: not zh, not ja).
/// `languages` is Tesseract's list, the main one first ("chi_sim+eng").
pub fn uses_spaces(languages: &str) -> bool {
    let first = languages.split('+').next().unwrap_or("");
    !(first.starts_with("chi") || first.starts_with("jpn"))
}

/// Han, kana and CJK punctuation: no spaces round them. (Hangul isn't here: Korean uses spaces.)
pub fn is_cjk(c: char) -> bool {
    matches!(c as u32, 0x3000..=0x30FF | 0x3400..=0x4DBF | 0x4E00..=0x9FFF | 0xF900..=0xFAFF | 0xFF00..=0xFFEF | 0x31F0..=0x31FF)
}

/// PowerToys `ShouldInsertSpace`: no space after opening punctuation, before closing or trailing punctuation,
/// round CJK punctuation or before a combining mark; otherwise a space only when one side is a spaced script
/// (Latin letters, digits).
fn space_between(left: &str, right: &str) -> bool {
    let (Some(l), Some(r)) = (left.chars().last(), right.chars().next()) else { return false };
    if "([{“‘«「『（【《〈".contains(l) || ")]}”’»」』）】》〉".contains(r) {
        return false;
    }
    if right.chars().all(|c| ",.:;!?%\u{2025}\u{2026}".contains(c)) {
        return false;
    }
    if "、。・！？，．：；".contains(l) || "、。・！？，．：；".contains(r) {
        return false;
    }
    if matches!(r as u32, 0x0300..=0x036F) {
        return false;
    }
    let spaced = |w: &str| w.chars().any(|c| c.is_alphanumeric() && !is_cjk(c));
    spaced(left) || spaced(right)
}

/// Words joined the way their language is written.
fn join_words<'a>(words: impl IntoIterator<Item = &'a str>, spaced: bool) -> String {
    let mut out = String::new();
    let mut prev: Option<&str> = None;
    for w in words {
        if let Some(p) = prev {
            if spaced || space_between(p, w) {
                out.push(' ');
            }
        }
        out.push_str(w);
        prev = Some(w);
    }
    out
}

fn line_words(l: &Line, spaced: bool) -> String {
    join_words(l.words.iter().map(|w| w.text.as_str()), spaced)
}

/// Text Extractor's result (PowerToys `TextExtractorService`): Word is the word under the pointer; Region is each
/// line in reading order, one per line; Single line joins them with single spaces; Table puts lines that share a
/// row and column into a grid, columns separated by tabs. Technical text keeps SnipBoard's own layout (indents
/// and spacing kept), which PowerToys doesn't have.
pub fn format_extractor(lines: &[Line], mode: Mode, technical: bool, languages: &str) -> String {
    let spaced = uses_spaces(languages);
    match mode {
        Mode::Word(..) => format(lines, mode, false),
        _ if technical => format(lines, mode, true),
        Mode::Region => lines.iter().map(|l| line_words(l, spaced)).collect::<Vec<_>>().join("\n").trim().to_string(),
        Mode::SingleLine => {
            if spaced {
                let all = lines.iter().map(|l| line_words(l, true)).collect::<Vec<_>>().join(" ");
                all.split_whitespace().collect::<Vec<_>>().join(" ")
            } else {
                join_words(lines.iter().flat_map(|l| l.words.iter().map(|w| w.text.as_str())), false).trim().to_string()
            }
        }
        Mode::Table => table(&cells(lines), spaced),
    }
}

/// Table cells: Windows OCR ends a line at a wide gap (a new column); Tesseract often keeps a table row as one line,
/// so a line is split where the gap between words is wider than its height.
fn cells(lines: &[Line]) -> Vec<Line> {
    let mut out = Vec::new();
    for l in lines {
        let mut cur: Vec<Word> = Vec::new();
        for w in &l.words {
            if let Some(last) = cur.last() {
                if w.rect.x - last.rect.max_x() > l.rect.h.max(1.0) {
                    out.push(line_of(std::mem::take(&mut cur)));
                }
            }
            cur.push(w.clone());
        }
        if !cur.is_empty() {
            out.push(line_of(cur));
        }
    }
    out
}

fn line_of(words: Vec<Word>) -> Line {
    let rect = words.iter().skip(1).fold(words[0].rect.clone(), |r, w| r.union(&w.rect));
    Line { words, rect }
}

/// PowerToys `TableTextFormatter`: rows are the merged vertical spans of the cells, columns the merged horizontal
/// spans (each span shrunk by 3 px at both ends when it's over 10 px, so touching cells don't merge); each cell goes
/// to the row and column it overlaps most; cells in one slot are joined; tabs between columns, trailing empty cells
/// dropped.
fn table(cells: &[Line], spaced: bool) -> String {
    fn spans(iv: impl Iterator<Item = (f64, f64)>) -> Vec<(f64, f64)> {
        let mut v: Vec<(f64, f64)> = iv
            .map(|(a, b)| if b - a > 10.0 { (a + 3.0, b - 3.0) } else { (a, b) })
            .collect();
        v.sort_by(|x, y| x.0.partial_cmp(&y.0).unwrap());
        let mut out: Vec<(f64, f64)> = Vec::new();
        for (a, b) in v {
            match out.last_mut() {
                Some(last) if a < last.1 => last.1 = last.1.max(b),
                _ => out.push((a, b)),
            }
        }
        out
    }
    fn best(spans: &[(f64, f64)], a: f64, b: f64) -> usize {
        let overlap = |s: &(f64, f64)| (s.1.min(b) - s.0.max(a)).max(0.0);
        (0..spans.len()).max_by(|i, j| overlap(&spans[*i]).partial_cmp(&overlap(&spans[*j])).unwrap()).unwrap_or(0)
    }
    if cells.is_empty() {
        return String::new();
    }
    let rows = spans(cells.iter().map(|c| (c.rect.y, c.rect.max_y())));
    let cols = spans(cells.iter().map(|c| (c.rect.x, c.rect.max_x())));
    let mut grid: Vec<Vec<Vec<&Line>>> = vec![vec![Vec::new(); cols.len()]; rows.len()];
    for c in cells {
        grid[best(&rows, c.rect.y, c.rect.max_y())][best(&cols, c.rect.x, c.rect.max_x())].push(c);
    }
    grid.iter()
        .map(|row| {
            let mut vals: Vec<String> = row
                .iter()
                .map(|slot| {
                    let mut slot = slot.clone();
                    slot.sort_by(|a, b| (a.rect.y, a.rect.x).partial_cmp(&(b.rect.y, b.rect.x)).unwrap());
                    let parts: Vec<String> = slot.iter().map(|c| line_words(c, spaced)).collect();
                    parts.join(if spaced { " " } else { "" })
                })
                .collect();
            while vals.last().is_some_and(|v| v.is_empty()) {
                vals.pop();
            }
            vals.join("\t")
        })
        .collect::<Vec<_>>()
        .join("\n")
}

// ---- Languages ----

/// Tesseract's installed languages (without "osd", which only finds page orientation).
pub fn installed_languages() -> Vec<String> {
    let Ok(out) = Command::new("tesseract").arg("--list-langs").output() else { return Vec::new() };
    let text = String::from_utf8_lossy(&out.stdout).to_string() + &String::from_utf8_lossy(&out.stderr);
    text.lines()
        .skip_while(|l| !l.starts_with("List of available languages"))
        .skip(1)
        .map(|l| l.trim().to_string())
        .filter(|l| !l.is_empty() && l != "osd" && !l.contains(' '))
        .collect()
}

const NAMES: &[(&str, &str, &str)] = &[
    ("eng", "en", "English"),
    ("deu", "de", "German"),
    ("fra", "fr", "French"),
    ("spa", "es", "Spanish"),
    ("ita", "it", "Italian"),
    ("por", "pt", "Portuguese"),
    ("nld", "nl", "Dutch"),
    ("swe", "sv", "Swedish"),
    ("dan", "da", "Danish"),
    ("nor", "nb", "Norwegian"),
    ("fin", "fi", "Finnish"),
    ("pol", "pl", "Polish"),
    ("ces", "cs", "Czech"),
    ("hun", "hu", "Hungarian"),
    ("ron", "ro", "Romanian"),
    ("tur", "tr", "Turkish"),
    ("ell", "el", "Greek"),
    ("rus", "ru", "Russian"),
    ("ukr", "uk", "Ukrainian"),
    ("jpn", "ja", "Japanese"),
    ("chi_sim", "zh", "Chinese (Simplified)"),
    ("chi_tra", "zh_TW", "Chinese (Traditional)"),
    ("kor", "ko", "Korean"),
    ("ara", "ar", "Arabic"),
    ("heb", "he", "Hebrew"),
    ("hin", "hi", "Hindi"),
];

pub fn language_title(code: &str) -> String {
    if code == "auto" {
        return "Automatic".into();
    }
    NAMES.iter().find(|(c, _, _)| *c == code).map(|(_, _, n)| n.to_string()).unwrap_or_else(|| code.to_string())
}

/// "Automatic": the desktop's language if Tesseract has it, then English (Tesseract can't guess the language
/// itself, and the Mac uses the preferred languages for technical text too). `locale` is like "de_DE.UTF-8".
pub fn auto_languages(installed: &[String], locale: &str) -> String {
    let lang = locale.split(['.', '@']).next().unwrap_or("");
    let short = lang.split('_').next().unwrap_or("");
    let mut out: Vec<String> = Vec::new();
    let mine = NAMES
        .iter()
        .find(|(_, iso, _)| *iso == lang)
        .or_else(|| NAMES.iter().find(|(_, iso, _)| *iso == short))
        .map(|(c, _, _)| c.to_string());
    if let Some(m) = mine.filter(|m| installed.contains(m)) {
        out.push(m);
    }
    if installed.iter().any(|l| l == "eng") && !out.iter().any(|l| l == "eng") {
        out.push("eng".into());
    }
    if out.is_empty() {
        if let Some(first) = installed.first() {
            out.push(first.clone());
        }
    }
    out.join("+")
}

pub fn languages_for(setting: &str) -> String {
    let installed = installed_languages();
    if setting != "auto" && installed.iter().any(|l| l == setting) {
        return setting.to_string();
    }
    let locale = std::env::var("LC_ALL")
        .ok()
        .filter(|v| !v.is_empty())
        .or_else(|| std::env::var("LC_MESSAGES").ok().filter(|v| !v.is_empty()))
        .or_else(|| std::env::var("LANG").ok())
        .unwrap_or_default();
    auto_languages(&installed, &locale)
}

// ---- Reading a picture ----

/// Reads `pic`: its lines, and the languages in use (runs on a worker thread; takes a second or so). `joined` puts
/// the pieces of each row together; Table and the editor's Scan text want the pieces as found. `pixel_ratio` is
/// the picture's pixels per screen point. `quick` (reading copied pictures in the background) doesn't try again.
pub fn read(pic: &Picture, pixel_ratio: f64, table: bool, joined: bool, quick: bool, o: &OcrOptions) -> Result<(Vec<Line>, String), String> {
    let langs = languages_for(&o.language);
    let mut sure = false;
    if ppocr::reads(&langs) {
        match ppocr::read(pic) {
            Ok(lines) if !lines.is_empty() => return Ok((if joined { join_rows(lines) } else { lines }, langs)),
            Ok(_) if quick => return Ok((Vec::new(), langs)),
            // Nothing found: Tesseract sees some lone characters PP-OCR misses, but also makes words out of
            // pictures, so only what it's sure of counts.
            Ok(_) => sure = true,
            Err(Fault::Broken(e)) => {
                eprintln!("SnipBoard: the text reader can't start: {e}");
                return Err("SnipBoard's text reader can't start. Reinstall SnipBoard to repair it.".into());
            }
            Err(Fault::Picture(e)) => eprintln!("SnipBoard: PP-OCR couldn't read this picture, so Tesseract does: {e}"),
        }
    }
    let scale = upscale_for(pic.w as u32, pic.h as u32, pixel_ratio);
    static N: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
    let path = crate::snipper::runtime_dir().join(format!("ocr-{}.png", N.fetch_add(1, std::sync::atomic::Ordering::Relaxed)));
    if !crate::qt_clipboard::ffi::snip_ocr_prepare(&pic.px, pic.w as u32, pic.h as u32, scale, &path.to_string_lossy()) {
        return Err("SnipBoard couldn't prepare the picture for reading.".into());
    }
    // Table reads each cell on its own (Tesseract's "sparse text" layout): its usual page layout misread a lone
    // number in a table cell ("4" as "="). The cells are then put in rows and columns by where they are.
    let res = if table && !o.technical {
        run_psm(&path, &langs, "11", false, o.correction)
    } else {
        run(&path, &langs, o.technical, o.correction)
    };
    let _ = std::fs::remove_file(&path);
    match res {
        Ok(tsv) => Ok((parse_tsv_margin(&if sure { only_sure(&tsv) } else { tsv }, scale, MARGIN), langs)),
        // Without Tesseract there's simply nothing more to find.
        Err(_) if sure => Ok((Vec::new(), langs)),
        Err(e) => Err(e),
    }
}

/// Tesseract's TSV without the words it's less than 80% sure of.
fn only_sure(tsv: &str) -> String {
    tsv.lines()
        .enumerate()
        .filter(|(i, l)| *i == 0 || l.split('\t').nth(10).and_then(|c| c.trim().parse::<f64>().ok()).is_some_and(|c| c >= 80.0))
        .map(|(_, l)| format!("{l}\n"))
        .collect()
}

/// PP-OCR finds a line in pieces where it has wide gaps; pieces side by side become one line. Two columns of
/// running text are read one after the other instead.
pub fn join_rows(lines: Vec<Line>) -> Vec<Line> {
    if let Some(x) = gutter(&lines) {
        let (a, b) = lines.into_iter().partition(|l: &Line| l.rect.x < x);
        let mut out = join_rows(a);
        out.extend(join_rows(b));
        return out;
    }
    rows(&lines).into_iter().map(|r| line_of(r.into_iter().flat_map(|l| l.words.iter().cloned()).collect())).collect()
}

/// Where a clear strip separates two columns of running text (several long lines on both sides), if it does.
fn gutter(lines: &[Line]) -> Option<f64> {
    let long = |l: &&Line| l.words.len() >= 4;
    let mut h: Vec<f64> = lines.iter().map(|l| l.rect.h).collect();
    h.sort_by(f64::total_cmp);
    let wide = h.get(h.len() / 2)? * 0.8;
    let mut by_x: Vec<&Line> = lines.iter().collect();
    by_x.sort_by(|a, b| a.rect.x.total_cmp(&b.rect.x));
    let mut edge = f64::NEG_INFINITY;
    for (i, l) in by_x.iter().enumerate() {
        if i > 0 && l.rect.x - edge > wide {
            let (a, b) = by_x.split_at(i);
            let prose = |s: &[&Line]| s.len() >= 3 && s.iter().filter(|l| long(l)).count() * 3 >= s.len() * 2;
            if prose(a) && prose(b) {
                return Some(l.rect.x);
            }
        }
        edge = edge.max(l.rect.max_x());
    }
    None
}

// ---- Running Tesseract ----

/// Reads the prepared picture at `path`. Returns Tesseract's TSV, or a message for the person.
pub fn run(path: &Path, languages: &str, technical: bool, correction: bool) -> Result<String, String> {
    run_psm(path, languages, if technical { "6" } else { "3" }, technical, correction)
}

pub fn run_psm(path: &Path, languages: &str, psm: &str, technical: bool, correction: bool) -> Result<String, String> {
    if languages.is_empty() {
        return Err("Text extraction needs Tesseract's language data (the tesseract-ocr-eng package).".into());
    }
    let mut cmd = Command::new("tesseract");
    cmd.arg(path).arg("stdout").args(["-l", languages]);
    // Technical text (terminals, code) is one uniform block; otherwise let Tesseract find the layout.
    cmd.args(["--psm", psm]);
    cmd.args(["--dpi", "300"]);
    if !correction {
        cmd.args(["-c", "load_system_dawg=0", "-c", "load_freq_dawg=0"]);
    }
    if technical {
        cmd.args(["-c", "preserve_interword_spaces=1"]);
    }
    cmd.arg("tsv");
    let out = cmd.output().map_err(|e| {
        if e.kind() == std::io::ErrorKind::NotFound {
            "Text extraction needs Tesseract (the tesseract-ocr package).".to_string()
        } else {
            format!("Tesseract couldn't start: {e}")
        }
    })?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr);
        return Err(format!("Tesseract couldn't read the picture: {}", err.lines().last().unwrap_or("").trim()));
    }
    Ok(String::from_utf8_lossy(&out.stdout).to_string())
}

/// How much to enlarge a picture before reading it. Tesseract reads best with letters about 30 px tall; screen text
/// is usually 10–16 px. Timed on a 2014 quad-core PC: 3.5× read code and terminal text without mistakes (3× misread "println",
/// 4× split "report_2026") in about 0.2 s; a whole 500×800 window at 2× took 0.4 s. HiDPI screens already have
/// twice the pixels, so half that. Very large areas are enlarged less (at most about 24 million pixels), to stay quick.
pub fn upscale_for(w: u32, h: u32, source_scale: f64) -> f64 {
    let want: f64 = if source_scale >= 1.5 { 1.75 } else { 3.5 };
    let area = (w.max(1) as f64) * (h.max(1) as f64);
    let longest = w.max(h).max(1) as f64;
    want.min(8000.0 / longest).min((24.0e6 / area).sqrt()).max(1.0)
}

/// Copied images: their text is read in the background and added to the entry's searchable text, so the clipboard
/// search finds a picture by the words it shows (Mac: ClipboardOCR.recognizeIfImage). Only new image entries (whose
/// searchable text is still just their description) are read, once.
pub fn index_image_later(item: &crate::clip::model::ClipItem, png: Vec<u8>) {
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;
    if item.kind != crate::clip::model::ClipKind::Image || item.search_text != format!("image picture {}", item.preview) {
        return;
    }
    let id = item.id;
    let o = OcrOptions::current();
    std::thread::spawn(move || {
        let doc = crate::qt_clipboard::ffi::snip_load_png(&png);
        drop(png);
        let pic = Picture::from_doc(&doc);
        crate::qt_clipboard::ffi::snip_drop(&doc);
        let Some(pic) = pic else { return };
        let Ok((lines, _)) = read(&pic, 1.0, false, false, true, &OcrOptions { technical: false, correction: true, ..o }) else { return };
        let text = format(&lines, Mode::Region, false).replace('\n', " ");
        if text.trim().is_empty() {
            return;
        }
        // Back on the Qt thread, where the history lives (once, however many views there are).
        let once = Arc::new(AtomicBool::new(false));
        crate::state::for_each_view(move |_| {
            if !once.swap(true, Ordering::SeqCst) {
                crate::state::with_store(|s| s.append_search_text(&text, id));
            }
        });
    });
}

/// `snipboard --ocr-test <picture or folder> [region|single|table|scan] [technical]`: reads pictures the way Text
/// Extractor does and prints, as JSON, each one's text and how long it took (for checking; not in --help).
pub fn self_test(target: &str, mode: &str, technical: bool) {
    let mut files: Vec<std::path::PathBuf> = match std::fs::read_dir(target) {
        Ok(d) => d.flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|e| e == "png")).collect(),
        Err(_) => vec![target.into()],
    };
    files.sort();
    let o = OcrOptions { language: "auto".into(), technical, correction: !technical };
    let m = match mode {
        "table" => Mode::Table,
        "single" => Mode::SingleLine,
        _ => Mode::Region,
    };
    let scan = mode == "scan";
    let mut out = serde_json::Map::new();
    for f in files {
        let id = crate::qt_clipboard::ffi::snip_load_file(&f.to_string_lossy());
        let Some(pic) = Picture::from_doc(&id) else {
            eprintln!("can't read {}", f.display());
            continue;
        };
        let t0 = std::time::Instant::now();
        let text = match read(&pic, 1.0, m == Mode::Table, !scan && m != Mode::Table, false, &o) {
            Ok((lines, langs)) if !scan => format_extractor(&lines, m, technical, &langs),
            Ok((lines, _)) => format(&lines, m, technical),
            Err(e) => format!("ERROR {e}"),
        };
        let ms = t0.elapsed().as_millis() as u64;
        out.insert(f.file_stem().unwrap_or_default().to_string_lossy().into(), serde_json::json!({"text": text, "ms": ms}));
    }
    println!("{}", serde_json::to_string_pretty(&out).unwrap_or_default());
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tsv(rows: &[(u32, u32, &str, f64, f64, f64, f64)]) -> String {
        let mut s = String::from("level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext\n");
        for (line, word, text, x, y, w, h) in rows {
            s += &format!("5\t1\t1\t1\t{line}\t{word}\t{x}\t{y}\t{w}\t{h}\t95.0\t{text}\n");
        }
        s
    }

    #[test]
    fn tsv_words_group_into_lines_at_original_size() {
        let t = tsv(&[(1, 1, "Hello", 20.0, 10.0, 100.0, 30.0), (1, 2, "Linux", 140.0, 10.0, 100.0, 30.0), (2, 1, "next", 20.0, 60.0, 80.0, 30.0)]);
        let lines = parse_tsv(&t, 2.0);
        assert_eq!(lines.len(), 2);
        assert_eq!(lines[0].words.len(), 2);
        assert_eq!(lines[0].rect, Rect { x: 10.0, y: 5.0, w: 110.0, h: 15.0 });
        assert_eq!(format(&lines, Mode::Region, false), "Hello Linux\nnext");
    }

    #[test]
    fn modes_follow_the_mac() {
        // Two rows, then a wide gap, then a two-column row.
        let t = tsv(&[
            (1, 1, "first", 0.0, 0.0, 50.0, 10.0),
            (2, 1, "second", 0.0, 14.0, 60.0, 10.0),
            (3, 1, "name", 0.0, 50.0, 40.0, 10.0),
        ]) + "5\t1\t2\t1\t1\t1\t200\t50\t50\t10\t90\tvalue\n";
        let lines = parse_tsv(&t, 1.0);
        assert_eq!(format(&lines, Mode::Region, false), "first\nsecond\n\nname value");
        assert_eq!(format(&lines, Mode::Table, false), "first\nsecond\nname\tvalue");
        assert_eq!(format(&lines, Mode::SingleLine, false), "first second name value");
        assert_eq!(format(&lines, Mode::Word(210.0, 55.0), false), "value");
        assert_eq!(format(&lines, Mode::Word(500.0, 500.0), false), "");
    }

    #[test]
    fn text_extractor_follows_powertoys() {
        let t = tsv(&[
            (1, 1, "first", 0.0, 0.0, 50.0, 10.0),
            (2, 1, "second", 0.0, 14.0, 60.0, 10.0),
            (3, 1, "name", 0.0, 50.0, 40.0, 10.0),
        ]) + "5\t1\t2\t1\t1\t1\t200\t50\t50\t10\t90\tvalue\n";
        let lines = parse_tsv(&t, 1.0);
        // Reading order, no blank lines for gaps.
        assert_eq!(format_extractor(&lines, Mode::Region, false, "eng"), "first\nsecond\nname\nvalue");
        assert_eq!(format_extractor(&lines, Mode::SingleLine, false, "eng"), "first second name value");
        assert_eq!(format_extractor(&lines, Mode::Table, false, "eng"), "first\nsecond\nname\tvalue");
        assert_eq!(format_extractor(&lines, Mode::Word(210.0, 55.0), false, "eng"), "value");
    }

    #[test]
    fn table_rows_on_one_tesseract_line_become_columns() {
        // Tesseract read each table row as one line; the wide gaps are columns.
        let t = tsv(&[
            (1, 1, "Item", 0.0, 0.0, 40.0, 12.0),
            (1, 2, "Qty", 200.0, 0.0, 30.0, 12.0),
            (1, 3, "Price", 300.0, 0.0, 50.0, 12.0),
            (2, 1, "Blue", 0.0, 20.0, 40.0, 12.0),
            (2, 2, "pens", 46.0, 20.0, 40.0, 12.0),
            (2, 3, "4", 205.0, 20.0, 10.0, 12.0),
            (2, 4, "2.50", 305.0, 20.0, 40.0, 12.0),
            (3, 1, "Paper", 0.0, 40.0, 50.0, 12.0),
            (3, 2, "9.00", 305.0, 40.0, 40.0, 12.0),
        ]);
        let lines = parse_tsv(&t, 1.0);
        assert_eq!(format_extractor(&lines, Mode::Table, false, "eng"), "Item\tQty\tPrice\nBlue pens\t4\t2.50\nPaper\t\t9.00");
        assert_eq!(format_extractor(&lines, Mode::Region, false, "eng"), "Item Qty Price\nBlue pens 4 2.50\nPaper 9.00");
    }

    #[test]
    fn pieces_of_a_row_join_and_columns_of_prose_stay_apart() {
        let line = |x: f64, y: f64, t: &str| {
            let words: Vec<Word> = t
                .split(' ')
                .scan(x, |at, w| {
                    let r = Rect { x: *at, y, w: w.len() as f64 * 7.0, h: 12.0 };
                    *at += r.w + 5.0;
                    Some(Word { text: w.into(), rect: r })
                })
                .collect();
            line_of(words)
        };
        // A listing: pieces with wide gaps, one row each.
        let l = join_rows(vec![line(200.0, 1.0, "Size"), line(0.0, 0.0, "Name"), line(0.0, 20.0, "notes.txt"), line(200.0, 20.0, "4 KB")]);
        assert_eq!(format_extractor(&l, Mode::Region, false, "eng"), "Name Size\nnotes.txt 4 KB");
        // Two columns of running text.
        let mut v = Vec::new();
        for i in 0..4 {
            v.push(line(0.0, i as f64 * 20.0, &format!("left words in line {i}")));
            v.push(line(250.0, i as f64 * 20.0 + 3.0, &format!("right words in line {i}")));
        }
        let t = format_extractor(&join_rows(v), Mode::Region, false, "eng");
        assert!(t.starts_with("left words in line 0\nleft words in line 1") && t.ends_with("line 2\nright words in line 3"), "{t}");
    }

    #[test]
    fn chinese_and_japanese_words_join_without_spaces() {
        assert!(uses_spaces("eng"));
        assert!(uses_spaces("kor+eng"));
        assert!(!uses_spaces("chi_sim+eng"));
        assert!(!uses_spaces("jpn"));
        assert_eq!(join_words(["今日", "は", "PowerToys", "の", "日", "。"], false), "今日は PowerToys の日。");
        assert_eq!(join_words(["Hello", ",", "world", "!"], true), "Hello , world !");
        assert_eq!(join_words(["Hello", ",", "world", "!"], false), "Hello, world!");
    }

    #[test]
    fn technical_text_keeps_spacing_and_indentation() {
        // 10 px per character: "fn main() {" then "    let x = 1;" indented by four characters.
        let t = tsv(&[
            (1, 1, "fn", 0.0, 0.0, 20.0, 12.0),
            (1, 2, "main()", 30.0, 0.0, 60.0, 12.0),
            (1, 3, "{", 100.0, 0.0, 10.0, 12.0),
            (2, 1, "let", 40.0, 16.0, 30.0, 12.0),
            (2, 2, "x", 80.0, 16.0, 10.0, 12.0),
            (2, 3, "=", 100.0, 16.0, 10.0, 12.0),
            (2, 4, "1;", 120.0, 16.0, 20.0, 12.0),
            (3, 1, "a", 0.0, 32.0, 10.0, 12.0),
            (3, 2, "b", 40.0, 32.0, 10.0, 12.0),
        ]);
        let lines = parse_tsv(&t, 1.0);
        assert_eq!(format(&lines, Mode::Region, true), "fn main() {\n    let x = 1;\na   b");
        assert_eq!(format(&lines, Mode::Region, false), "fn main() {\nlet x = 1;\na b");
    }

    #[test]
    fn automatic_language_is_the_desktops_then_english() {
        let inst = vec!["deu".to_string(), "eng".to_string()];
        assert_eq!(auto_languages(&inst, "de_DE.UTF-8"), "deu+eng");
        assert_eq!(auto_languages(&inst, "en_GB.UTF-8"), "eng");
        assert_eq!(auto_languages(&inst, "fr_FR.UTF-8"), "eng");
        assert_eq!(auto_languages(&["fra".to_string()], "C.UTF-8"), "fra");
        assert_eq!(auto_languages(&[], "en_US.UTF-8"), "");
        assert_eq!(language_title("deu"), "German");
        assert_eq!(upscale_for(400, 100, 1.0), 3.5);
        assert_eq!(upscale_for(400, 100, 2.0), 1.75);
        assert_eq!(upscale_for(4000, 100, 1.0), 2.0);
        assert!((upscale_for(1920, 1080, 1.0) - 3.402).abs() < 0.01);
    }
}
