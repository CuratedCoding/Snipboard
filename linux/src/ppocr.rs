//! SnipBoard's main text reader: PP-OCRv6 small (PaddleOCR, Apache 2.0), two models run on this computer by ONNX
//! Runtime. The first finds where the text is, the second reads each piece. The steps before and after the models
//! follow PaddleOCR and RapidOCR (both Apache 2.0), checked against RapidOCR's results picture by picture.
//! Tesseract (ocr.rs) reads the languages these models don't know, and steps in when they find nothing;
//! it doesn't replace them when they can't run.

//!
//! The models run in a helper process (`snipboard --read-text`), started when a reading is wanted and ended when none
//! has been for a while: their memory goes back completely, and a fault in the library can't take the clipboard
//! down with it. (ONNX Runtime comes with SnipBoard: see library().)

use std::io::{BufRead, BufReader, Read as _, Write as _};
use std::path::PathBuf;
use std::os::unix::process::CommandExt;
use std::process::{Child, Command, Stdio};
use std::sync::{mpsc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use serde_json::{json, Value};

use crate::ocr::{is_cjk, Line, Rect, Word};
use crate::qt_clipboard::ffi;

/// A picture as rows of blue, green, red bytes.
pub struct Picture {
    pub w: usize,
    pub h: usize,
    pub px: Vec<u8>,
}

impl Picture {
    /// A picture kept by the snip store ("doc3").
    pub fn from_doc(id: &str) -> Option<Picture> {
        let mut buf = crate::qt_clipboard::ReadBuf::default();
        let s = ffi::snip_bgr(id, &mut buf);
        let px = buf.entries.pop()?.data;
        (s.ok && s.width > 0 && s.height > 0).then_some(Picture { w: s.width as usize, h: s.height as usize, px })
    }

    fn at(&self, x: i64, y: i64) -> [f32; 3] {
        let x = x.clamp(0, self.w as i64 - 1) as usize;
        let y = y.clamp(0, self.h as i64 - 1) as usize;
        let i = (y * self.w + x) * 3;
        [self.px[i] as f32, self.px[i + 1] as f32, self.px[i + 2] as f32]
    }

    /// Resized with straight-line blending (OpenCV's INTER_LINEAR).
    fn resized(&self, w: usize, h: usize) -> Picture {
        if (w, h) == (self.w, self.h) {
            return Picture { w, h, px: self.px.clone() };
        }
        let axis = |n: usize, from: usize| -> Vec<(usize, usize, f32)> {
            let s = from as f64 / n as f64;
            (0..n)
                .map(|i| {
                    let f = ((i as f64 + 0.5) * s - 0.5).clamp(0.0, from as f64 - 1.0);
                    let a = f.floor() as usize;
                    (a, (a + 1).min(from - 1), (f - a as f64) as f32)
                })
                .collect()
        };
        let xs = axis(w, self.w);
        let mut px = Vec::with_capacity(w * h * 3);
        for (y0, y1, fy) in axis(h, self.h) {
            let r0 = &self.px[y0 * self.w * 3..][..self.w * 3];
            let r1 = &self.px[y1 * self.w * 3..][..self.w * 3];
            for &(x0, x1, fx) in &xs {
                for c in 0..3 {
                    let a = r0[x0 * 3 + c] as f32 * (1.0 - fx) + r0[x1 * 3 + c] as f32 * fx;
                    let b = r1[x0 * 3 + c] as f32 * (1.0 - fx) + r1[x1 * 3 + c] as f32 * fx;
                    px.push((a * (1.0 - fy) + b * fy + 0.5) as u8);
                }
            }
        }
        Picture { w, h, px }
    }

    /// More rows above and below.
    fn padded(&self, rows: usize, colour: [u8; 3]) -> Picture {
        let band: Vec<u8> = colour.iter().copied().cycle().take(rows * self.w * 3).collect();
        let mut px = band.clone();
        px.extend_from_slice(&self.px);
        px.extend_from_slice(&band);
        Picture { w: self.w, h: self.h + 2 * rows, px }
    }

    /// A quarter turn anticlockwise.
    fn turned(&self) -> Picture {
        let (w, h) = (self.h, self.w);
        let mut px = Vec::with_capacity(self.px.len());
        for y in 0..h {
            for x in 0..w {
                let i = (x * self.w + (self.w - 1 - y)) * 3;
                px.extend_from_slice(&self.px[i..i + 3]);
            }
        }
        Picture { w, h, px }
    }
}

// ---- The models ----

/// Where the models are: next to the app's other files, or SNIPBOARD_OCR_MODELS (for tests).
fn models_dir() -> PathBuf {
    std::env::var_os("SNIPBOARD_OCR_MODELS").map(PathBuf::from).unwrap_or_else(|| PathBuf::from("/usr/share/snipboard/ocr"))
}

/// SnipBoard's own ONNX Runtime: SNIPBOARD_ORT_DIR's (for tests), the installed one, or the one in vendor/. Never the
/// computer's: its version changes from one Linux to the next.
fn library() -> PathBuf {
    let name = "libonnxruntime.so.1";
    if let Some(d) = std::env::var_os("SNIPBOARD_ORT_DIR") {
        return PathBuf::from(d).join(name);
    }
    let installed = PathBuf::from("/usr/lib/snipboard/onnxruntime").join(name);
    let dev = std::env::current_exe().ok().and_then(|e| Some(e.ancestors().nth(3)?.join("vendor/onnxruntime/lib").join(name)));
    match dev {
        Some(d) if !installed.is_file() && d.is_file() => d,
        _ => installed,
    }
}

pub fn installed() -> bool {
    models_dir().join("PP-OCRv6_small_rec.onnx").is_file() && library().is_file()
}

/// Why a picture wasn't read.
pub enum Fault {
    /// The reader can't run at all: part of SnipBoard is missing or damaged.
    Broken(String),
    /// It gave up on this picture.
    Picture(String),
}

/// The helper is ended when nothing has been read for this long.
const KEEP: Duration = Duration::from_secs(120);
/// A reading that takes longer than this has gone wrong (a whole 4K screen full of text takes about ten seconds).
const TOO_LONG: Duration = Duration::from_secs(90);

struct Helper {
    child: Child,
    out: BufReader<std::process::ChildStdout>,
    last: Instant,
}

/// Held for the whole of a reading: one picture at a time.
static HELPER: Mutex<Option<Helper>> = Mutex::new(None);

fn lock() -> std::sync::MutexGuard<'static, Option<Helper>> {
    HELPER.lock().unwrap_or_else(|e| e.into_inner())
}

impl Helper {
    fn start() -> Result<Helper, String> {
        let noisy = std::env::var_os("SNIPBOARD_OCR_LOG").is_some();
        // /proc/self/exe is this very program, also after an update has replaced the file.
        let mut child = Command::new("/proc/self/exe")
            .arg0("snipboard")
            .arg("--read-text")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(if noisy { Stdio::inherit() } else { Stdio::null() })
            .spawn()
            .map_err(|e| format!("the reader couldn't start: {e}"))?;
        let out = BufReader::new(child.stdout.take().ok_or("no output")?);
        let mut h = Helper { child, out, last: Instant::now() };
        // It says how it got on as soon as the models are loaded.
        h.answer()?;
        Ok(h)
    }

    /// One line of JSON from the helper.
    fn answer(&mut self) -> Result<Value, String> {
        let pid = self.child.id() as libc::pid_t;
        let (done, waiting) = mpsc::channel::<()>();
        std::thread::spawn(move || {
            if waiting.recv_timeout(TOO_LONG) == Err(mpsc::RecvTimeoutError::Timeout) {
                unsafe { libc::kill(pid, libc::SIGKILL) };
            }
        });
        let mut line = String::new();
        let n = self.out.read_line(&mut line).map_err(|e| e.to_string());
        let _ = done.send(());
        if n? == 0 {
            return Err("the reader stopped".into());
        }
        let v: Value = serde_json::from_str(&line).map_err(|e| e.to_string())?;
        match v["error"].as_str() {
            Some(e) => Err(e.to_string()),
            None => Ok(v),
        }
    }

    fn read(&mut self, pic: &Picture) -> Result<Vec<Line>, String> {
        let pipe = self.child.stdin.as_mut().ok_or("no input")?;
        let mut head = Vec::with_capacity(8);
        head.extend((pic.w as u32).to_le_bytes());
        head.extend((pic.h as u32).to_le_bytes());
        pipe.write_all(&head).and_then(|_| pipe.write_all(&pic.px)).and_then(|_| pipe.flush()).map_err(|e| e.to_string())?;
        let v = self.answer()?;
        self.last = Instant::now();
        let rect = |v: &Value| {
            let n = |i: usize| v[i].as_f64().unwrap_or(0.0);
            Rect { x: n(0), y: n(1), w: n(2), h: n(3) }
        };
        let lines = v["lines"].as_array().ok_or("unexpected answer")?;
        Ok(lines
            .iter()
            .map(|l| Line {
                rect: rect(&l["rect"]),
                words: l["words"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(|w| Word { text: w["text"].as_str().unwrap_or("").into(), rect: rect(&w["rect"]) })
                    .collect(),
            })
            .filter(|l| !l.words.is_empty())
            .collect())
    }
}

impl Drop for Helper {
    fn drop(&mut self) {
        // Closing its input ends it; it has nothing to save, so it isn't waited for politely.
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

fn started(slot: &mut Option<Helper>) -> Result<&mut Helper, String> {
    if slot.is_none() {
        *slot = Some(Helper::start()?);
        std::thread::spawn(|| loop {
            std::thread::sleep(Duration::from_secs(20));
            let mut slot = lock();
            if slot.as_ref().is_none_or(|h| h.last.elapsed() >= KEEP) {
                *slot = None;
                return;
            }
        });
    }
    slot.as_mut().ok_or_else(String::new)
}

/// Starts the helper ahead of time (Text Extractor has been opened, so a reading is about to be wanted).
pub fn warm_up(language: String) {
    std::thread::spawn(move || {
        if !reads(&crate::ocr::languages_for(&language)) {
            return;
        }
        if let Ok(h) = started(&mut lock()) {
            h.last = Instant::now();
        }
    });
}

fn read_with(slot: &mut Option<Helper>, pic: &Picture) -> Result<Vec<Line>, Fault> {
    started(slot).map_err(Fault::Broken)?.read(pic).map_err(Fault::Picture)
}

/// Reads the picture: every piece of text found, as a line of words with their places in the picture's pixels.
pub fn read(pic: &Picture) -> Result<Vec<Line>, Fault> {
    let mut slot = lock();
    let (was_running, began) = (slot.is_some(), Instant::now());
    let mut res = read_with(&mut slot, pic);
    if res.is_err() {
        *slot = None;
        // One that had been waiting may have been ended by something else meanwhile: once more with a new one.
        if was_running && began.elapsed() < Duration::from_secs(5) {
            res = read_with(&mut slot, pic);
            if res.is_err() {
                *slot = None;
            }
        }
    }
    res
}

/// `snipboard --read-text`: the helper. Pictures come in (width, height, pixels), lines of JSON go out.
pub fn helper() -> ! {
    let mut input = std::io::stdin().lock();
    let say = |v: Value| {
        let mut out = std::io::stdout().lock();
        let _ = writeln!(out, "{v}").and_then(|_| out.flush());
    };
    let d = models_dir();
    let p = |n: &str| d.join(n).to_string_lossy().to_string();
    match ffi::ocr_open(&library().to_string_lossy(), &p("PP-OCRv6_small_det.onnx"), &p("PP-OCRv6_small_rec.onnx")) {
        Ok(()) => say(json!({"ready": true})),
        Err(e) => say(json!({"error": e.to_string()})),
    }
    let mut head = [0u8; 8];
    while input.read_exact(&mut head).is_ok() {
        let n = |i: usize| u32::from_le_bytes([head[i], head[i + 1], head[i + 2], head[i + 3]]) as usize;
        let (w, h) = (n(0), n(4));
        if w == 0 || h == 0 || w > 100_000 || h > 100_000 {
            break;
        }
        let mut px = vec![0; w * h * 3];
        if input.read_exact(&mut px).is_err() {
            break;
        }
        let r = |r: &Rect| json!([r.x, r.y, r.w, r.h]);
        say(match read_here(&Picture { w, h, px }) {
            Ok(lines) => json!({"lines": lines.iter().map(|l| json!({
                "rect": r(&l.rect),
                "words": l.words.iter().map(|w| json!({"text": w.text, "rect": r(&w.rect)})).collect::<Vec<_>>(),
            })).collect::<Vec<_>>()}),
            Err(e) => json!({"error": e}),
        });
    }
    // Straight out: there's nothing to save, and some builds of ONNX Runtime crash while tidying up.
    unsafe { libc::_exit(0) }
}

/// The characters the reader knows: number 0 is "nothing here", then the list, then a space.
fn chars() -> &'static [String] {
    static CHARS: OnceLock<Vec<String>> = OnceLock::new();
    CHARS.get_or_init(|| {
        let list = std::fs::read_to_string(models_dir().join("characters.txt")).unwrap_or_default();
        let mut v = vec![String::new()];
        v.extend(list.lines().map(str::to_string));
        v.push(" ".into());
        v
    })
}

/// For each character's number, the number of its plain letter if it's a letter with an accent, else 0.
fn plain() -> &'static [i32] {
    static PLAIN: OnceLock<Vec<i32>> = OnceLock::new();
    PLAIN.get_or_init(|| {
        const ACCENTED: &[(&str, &str)] = &[
            ("a", "áàâäãåāăą"), ("c", "çćčĉċ"), ("d", "ďđ"), ("e", "éèêëēĕėęě"), ("g", "ĝğġģ"), ("h", "ĥħ"), ("i", "íìîïĩīĭį"),
            ("j", "ĵ"), ("k", "ķ"), ("l", "ĺļľŀł"), ("n", "ñńņň"), ("o", "óòôöõøōŏő"), ("r", "ŕŗř"), ("s", "śŝşšș"), ("t", "ţťŧț"),
            ("u", "úùûüũūŭůűų"), ("w", "ŵ"), ("y", "ýÿŷ"), ("z", "źżž"),
        ];
        let number = |c: &str| chars().iter().position(|x| x == c).unwrap_or(0) as i32;
        let mut v = vec![0; chars().len()];
        for (base, list) in ACCENTED {
            for c in list.chars() {
                for (c, b) in [(c.to_string(), base.to_string()), (c.to_uppercase().to_string(), base.to_uppercase())] {
                    let n = number(&c) as usize;
                    if n > 0 {
                        v[n] = number(&b);
                    }
                }
            }
        }
        v
    })
}

/// Whether these models can read the first of `languages` (Tesseract codes, "deu+eng"): Chinese, Japanese and the
/// languages in Latin letters, but not Vietnamese.
pub fn reads(languages: &str) -> bool {
    const KNOWN: &[&str] = &[
        "", "eng", "deu", "fra", "spa", "ita", "por", "nld", "swe", "dan", "nor", "fin", "pol", "ces", "hun", "ron", "tur", "jpn",
        "jpn_vert", "chi_sim", "chi_tra", "chi_sim_vert", "chi_tra_vert", "est", "lav", "lit", "slk", "slv", "hrv", "bos", "srp_latn", "isl",
        "gle", "cym", "cat", "eus", "glg", "afr", "ind", "msa", "swa", "sqi", "mlt", "lat", "oci", "uzb", "fil", "tgl", "que", "ltz", "enm",
    ];
    KNOWN.contains(&languages.split('+').next().unwrap_or(""))
}

// ---- Finding the text ----

type P = (f64, f64);
/// Corners of a piece of text: top left, top right, bottom right, bottom left.
type Quad = [P; 4];

const TEXT: f32 = 0.3; // a pixel is text
const BOX: f32 = 0.5; // a whole box is text
const UNCLIP: f64 = 1.6; // how far a box grows (the model marks the core of each line)

fn dist(a: P, b: P) -> f64 {
    (a.0 - b.0).hypot(a.1 - b.1)
}

fn round32(v: f64) -> usize {
    (((v as i64) as f64 / 32.0).round() as usize).max(1) * 32
}

fn detect(pic: &Picture) -> Result<Vec<Quad>, String> {
    // Very large pictures are made smaller and very small ones larger; long thin ones get a border above and below.
    let longest = pic.w.max(pic.h) as f64;
    let shortest = pic.w.min(pic.h) as f64;
    let mut sized = None;
    if longest > MAX_SIDE {
        let r = MAX_SIDE / longest;
        sized = Some(pic.resized(round32(pic.w as f64 * r), round32(pic.h as f64 * r)));
    } else if shortest < 30.0 {
        let r = 30.0 / shortest;
        sized = Some(pic.resized(round32(pic.w as f64 * r), round32(pic.h as f64 * r)));
    }
    let base = sized.as_ref().unwrap_or(pic);
    let (kx, ky) = (pic.w as f64 / base.w as f64, pic.h as f64 / base.h as f64);
    let mut pad = 0;
    let padded;
    let src = if base.h <= 30 || base.w as f64 / base.h as f64 > 8.0 {
        pad = (((base.w / 8).max(30) * 2) as i64 - base.h as i64).unsigned_abs() as usize / 2;
        padded = base.padded(pad, border(base));
        &padded
    } else {
        base
    };
    // PaddleOCR enlarges small pictures to 736 pixels; at their own size, screen pictures read just as well (script
    // fonts much better: 98% of words against 88%), five times as fast.
    let (w, h) = (round32(src.w as f64), round32(src.h as f64));
    let small = src.resized(w, h);
    let mut data = vec![0f32; w * h * 3];
    for (i, p) in small.px.chunks_exact(3).enumerate() {
        for c in 0..3 {
            data[c * w * h + i] = p[c] as f32 / 127.5 - 1.0;
        }
    }
    drop(small);
    let map = ffi::ocr_detect(&data, h as i32, w as i32).map_err(|e| e.to_string())?;
    let (sx, sy) = (src.w as f64 / w as f64, src.h as f64 / h as f64);
    Ok(boxes(&map, w, h)
        .into_iter()
        .filter_map(|q| {
            let q = q.map(|(x, y)| {
                let x = (x * sx).round().clamp(0.0, src.w as f64 - 1.0);
                let y = (y * sy).round().clamp(0.0, src.h as f64 - 1.0) - pad as f64;
                (x * kx, y * ky)
            });
            (dist(q[0], q[1]) > 3.0 && dist(q[0], q[3]) > 3.0).then_some(q)
        })
        .collect())
}

/// Bigger pictures are made this size before looking for text (a 4K screen's letters are still big enough).
const MAX_SIDE: f64 = 2560.0;

/// The commonest colour along the picture's top and bottom edges.
fn border(pic: &Picture) -> [u8; 3] {
    let mut count = std::collections::HashMap::new();
    for x in 0..pic.w {
        for y in [0, pic.h - 1] {
            let i = (y * pic.w + x) * 3;
            *count.entry([pic.px[i], pic.px[i + 1], pic.px[i + 2]]).or_insert(0u32) += 1;
        }
    }
    count.into_iter().max_by_key(|(c, n)| (*n, *c)).map(|(c, _)| c).unwrap_or([255; 3])
}

/// The boxes in the model's map (PaddleOCR's DBPostProcess): each joined-up patch of text pixels becomes the
/// smallest rectangle round it, kept if the map is sure enough, and grown to take in the whole letters.
fn boxes(map: &[f32], w: usize, h: usize) -> Vec<Quad> {
    let on = |x: i64, y: i64| x >= 0 && y >= 0 && map[y as usize * w + x as usize] > TEXT;
    // Thickened by a pixel, as PaddleOCR does, so hairline breaks close up.
    let mut mask = vec![false; w * h];
    for y in 0..h as i64 {
        for x in 0..w as i64 {
            mask[y as usize * w + x as usize] = on(x, y) || on(x - 1, y) || on(x, y - 1) || on(x - 1, y - 1);
        }
    }
    let mut out = Vec::new();
    let mut stack = Vec::new();
    for start in 0..w * h {
        if !mask[start] {
            continue;
        }
        mask[start] = false;
        stack.push(start);
        // Leftmost and rightmost pixel of each row are enough for the outline.
        let mut rows: std::collections::BTreeMap<usize, (usize, usize)> = Default::default();
        while let Some(i) = stack.pop() {
            let (x, y) = (i % w, i / w);
            let r = rows.entry(y).or_insert((x, x));
            *r = (r.0.min(x), r.1.max(x));
            for ny in y.saturating_sub(1)..=(y + 1).min(h - 1) {
                for nx in x.saturating_sub(1)..=(x + 1).min(w - 1) {
                    let n = ny * w + nx;
                    if mask[n] {
                        mask[n] = false;
                        stack.push(n);
                    }
                }
            }
        }
        let pts: Vec<P> = rows.iter().flat_map(|(y, (a, b))| [(*a as f64, *y as f64), (*b as f64, *y as f64)]).collect();
        let Some((q, short)) = min_rect(&pts, 0.0) else { continue };
        if short < 3.0 || score(map, w, h, &q) < BOX {
            continue;
        }
        let (a, b) = (dist(q[0], q[1]), dist(q[0], q[3]));
        let grow = a * b * UNCLIP / (2.0 * (a + b));
        if let Some((q, _)) = min_rect(&pts, grow) {
            out.push(q);
        }
    }
    out
}

/// The smallest rectangle round the points, at any angle, grown by `grow` on every side; and its shorter side.
fn min_rect(pts: &[P], grow: f64) -> Option<(Quad, f64)> {
    let hull = hull(pts);
    if hull.len() < 2 {
        return None;
    }
    let mut best: Option<(f64, [f64; 4], P)> = None;
    for i in 0..hull.len() {
        let (a, b) = (hull[i], hull[(i + 1) % hull.len()]);
        let d = dist(a, b);
        if d == 0.0 {
            continue;
        }
        let u = ((b.0 - a.0) / d, (b.1 - a.1) / d);
        let mut e = [f64::INFINITY, f64::NEG_INFINITY, f64::INFINITY, f64::NEG_INFINITY];
        for p in &hull {
            let (s, t) = (p.0 * u.0 + p.1 * u.1, -p.0 * u.1 + p.1 * u.0);
            e = [e[0].min(s), e[1].max(s), e[2].min(t), e[3].max(t)];
        }
        let area = (e[1] - e[0]) * (e[3] - e[2]);
        // Straight wins a tie: text on a screen nearly always is.
        let straight = u.0 == 0.0 || u.1 == 0.0;
        if best.as_ref().is_none_or(|b| area < b.0 - 1e-9 || (straight && area <= b.0 + 1e-9)) {
            best = Some((area, e, u));
        }
    }
    let (_, e, u) = best?;
    let short = (e[1] - e[0]).min(e[3] - e[2]);
    let c = |s: f64, t: f64| (s * u.0 - t * u.1, s * u.1 + t * u.0);
    let mut q = [c(e[0] - grow, e[2] - grow), c(e[1] + grow, e[2] - grow), c(e[1] + grow, e[3] + grow), c(e[0] - grow, e[3] + grow)];
    // Two leftmost corners first; the upper of each pair is the top.
    q.sort_by(|a, b| a.0.total_cmp(&b.0));
    let (tl, bl) = if q[0].1 <= q[1].1 { (q[0], q[1]) } else { (q[1], q[0]) };
    let (tr, br) = if q[2].1 <= q[3].1 { (q[2], q[3]) } else { (q[3], q[2]) };
    Some(([tl, tr, br, bl], short))
}

/// The outline of the points with every dent filled (Andrew's monotone chain).
fn hull(pts: &[P]) -> Vec<P> {
    let mut p = pts.to_vec();
    p.sort_by(|a, b| a.0.total_cmp(&b.0).then(a.1.total_cmp(&b.1)));
    p.dedup();
    if p.len() < 3 {
        return p;
    }
    let cross = |o: P, a: P, b: P| (a.0 - o.0) * (b.1 - o.1) - (a.1 - o.1) * (b.0 - o.0);
    let mut out: Vec<P> = Vec::new();
    for pass in 0..2 {
        let base = out.len();
        for q in &p {
            while out.len() >= base + 2 && cross(out[out.len() - 2], out[out.len() - 1], *q) <= 0.0 {
                out.pop();
            }
            out.push(*q);
        }
        out.pop();
        if pass == 0 {
            p.reverse();
        }
    }
    out
}

/// How sure the map is of a box: its mean inside the box.
fn score(map: &[f32], w: usize, h: usize, q: &Quad) -> f32 {
    let xs = q.map(|p| p.0);
    let ys = q.map(|p| p.1);
    let lo = |v: &[f64; 4]| v.iter().copied().fold(f64::INFINITY, f64::min).floor().max(0.0) as usize;
    let hi = |v: &[f64; 4], n: usize| (v.iter().copied().fold(0.0, f64::max).ceil() as usize).min(n - 1);
    let (mut sum, mut n) = (0f64, 0u32);
    for y in lo(&ys)..=hi(&ys, h) {
        for x in lo(&xs)..=hi(&xs, w) {
            let inside = (0..4).all(|i| {
                let (a, b) = (q[i], q[(i + 1) % 4]);
                (b.0 - a.0) * (y as f64 - a.1) - (b.1 - a.1) * (x as f64 - a.0) >= -0.71 * dist(a, b)
            });
            if inside {
                sum += map[y * w + x] as f64;
                n += 1;
            }
        }
    }
    if n == 0 {
        0.0
    } else {
        (sum / n as f64) as f32
    }
}

// ---- Reading it ----

/// A line longer than this many times its height is read in parts.
const LONG: f64 = 20.0;

/// One piece of text cut out and straightened.
struct Cut {
    quad: Quad,
    pic: Picture,
    /// It was taller than wide, so it was turned to read along it.
    turned: bool,
}

impl Cut {
    fn new(src: &Picture, quad: Quad, turn: bool) -> Cut {
        let w = (dist(quad[0], quad[1]).max(dist(quad[2], quad[3])) as usize).max(1);
        let h = (dist(quad[0], quad[3]).max(dist(quad[1], quad[2])) as usize).max(1);
        let mut px = Vec::with_capacity(w * h * 3);
        for y in 0..h {
            for x in 0..w {
                let p = blend(&quad, x as f64 / w as f64, y as f64 / h as f64);
                px.extend(cubic(src, p));
            }
        }
        let pic = Picture { w, h, px };
        if turn {
            Cut { quad, pic: pic.turned(), turned: true }
        } else {
            Cut { quad, pic, turned: false }
        }
    }

    /// A long line cut into shorter ones at its clearest gaps: the reader's time and memory grow with the square of
    /// the length.
    fn parts(self, src: &Picture) -> Vec<Cut> {
        let ink = Ink::of(&self.pic);
        let (w, h) = (self.pic.w as f64, self.pic.h as f64);
        let most = h * LONG;
        let mut at = vec![0.0];
        loop {
            let from = at[at.len() - 1];
            if w - from <= most * 1.25 {
                break;
            }
            let (a, b) = ink.gap(from + most * 0.6, from + most);
            at.push(((a + b) / 2.0).round());
        }
        at.push(w);
        let q = self.quad;
        at.windows(2)
            .map(|p| {
                let (a, b) = (p[0] / w, p[1] / w);
                Cut::new(src, [blend(&q, a, 0.0), blend(&q, b, 0.0), blend(&q, b, 1.0), blend(&q, a, 1.0)], false)
            })
            .collect()
    }

    /// A rectangle in the cut picture, in the original picture's pixels.
    fn back(&self, x0: f64, y0: f64, x1: f64, y1: f64) -> Rect {
        let (w, h) = (self.pic.w as f64, self.pic.h as f64);
        let pts = [(x0, y0), (x1, y0), (x1, y1), (x0, y1)].map(|(x, y)| {
            if self.turned {
                blend(&self.quad, 1.0 - y / h, x / w)
            } else {
                blend(&self.quad, x / w, y / h)
            }
        });
        let min = |f: fn(&P) -> f64| pts.iter().map(f).fold(f64::INFINITY, f64::min);
        let max = |f: fn(&P) -> f64| pts.iter().map(f).fold(f64::NEG_INFINITY, f64::max);
        let (x, y) = (min(|p| p.0), min(|p| p.1));
        Rect { x, y, w: max(|p| p.0) - x, h: max(|p| p.1) - y }
    }
}

/// The point a fraction of the way across and down a box.
fn blend(q: &Quad, u: f64, v: f64) -> P {
    let f = |g: fn(&P) -> f64| (g(&q[0]) * (1.0 - u) + g(&q[1]) * u) * (1.0 - v) + (g(&q[3]) * (1.0 - u) + g(&q[2]) * u) * v;
    (f(|p| p.0), f(|p| p.1))
}

/// The colour between pixels (OpenCV's INTER_CUBIC).
fn cubic(src: &Picture, (x, y): P) -> [u8; 3] {
    let (x0, y0) = (x.floor(), y.floor());
    let (fx, fy) = ((x - x0) as f32, (y - y0) as f32);
    let (x0, y0) = (x0 as i64, y0 as i64);
    if fx < 0.02 && fy < 0.02 {
        return src.at(x0, y0).map(|v| v as u8);
    }
    let weights = |t: f32| {
        const A: f32 = -0.75;
        let a = ((A * (t + 1.0) - 5.0 * A) * (t + 1.0) + 8.0 * A) * (t + 1.0) - 4.0 * A;
        let b = ((A + 2.0) * t - (A + 3.0)) * t * t + 1.0;
        let s = 1.0 - t;
        let c = ((A + 2.0) * s - (A + 3.0)) * s * s + 1.0;
        [a, b, c, 1.0 - a - b - c]
    };
    let (wx, wy) = (weights(fx), weights(fy));
    let mut sum = [0f32; 3];
    for (j, wy) in wy.iter().enumerate() {
        for (i, wx) in wx.iter().enumerate() {
            let p = src.at(x0 + i as i64 - 1, y0 + j as i64 - 1);
            for c in 0..3 {
                sum[c] += p[c] * wx * wy;
            }
        }
    }
    sum.map(|v| v.round().clamp(0.0, 255.0) as u8)
}

/// What was read in one cut: each character, how sure, and where its middle is across the cut.
#[derive(Clone, Default)]
struct Read {
    chars: Vec<(&'static str, f32, f64)>,
}

impl Read {
    fn sure(&self) -> f32 {
        if self.chars.is_empty() {
            return 0.0;
        }
        self.chars.iter().map(|c| c.1).sum::<f32>() / self.chars.len() as f32
    }
}

/// Reads every cut: as many at once as there are processor cores, the longest first.
fn read_cuts(cuts: &[&Cut]) -> Result<Vec<Read>, String> {
    let ratio = |i: &usize| cuts[*i].pic.w as f64 / cuts[*i].pic.h as f64;
    let mut order: Vec<usize> = (0..cuts.len()).collect();
    order.sort_by(|a, b| ratio(b).total_cmp(&ratio(a)));
    let next = std::sync::atomic::AtomicUsize::new(0);
    let out = Mutex::new(vec![Read::default(); cuts.len()]);
    let work = || -> Result<(), String> {
        while let Some(i) = order.get(next.fetch_add(1, std::sync::atomic::Ordering::Relaxed)) {
            let r = read_cut(cuts[*i])?;
            out.lock().map_err(|e| e.to_string())?[*i] = r;
        }
        Ok(())
    };
    let n = std::thread::available_parallelism().map_or(2, |n| n.get()).min(8).min(cuts.len());
    std::thread::scope(|s| {
        let all: Vec<_> = (0..n).map(|_| s.spawn(work)).collect();
        all.into_iter().try_for_each(|t| t.join().unwrap_or_else(|_| Err("the reader failed".into())))
    })?;
    out.into_inner().map_err(|e| e.to_string())
}

fn read_cut(cut: &Cut) -> Result<Read, String> {
    // 48 pixels high and as wide as that makes it, with a blank margin after it (it reads the last letters better
    // with one), and at least 320.
    let cw = ((48.0 * cut.pic.w as f64 / cut.pic.h as f64).ceil() as usize).max(1);
    let w = (cw + 64).max(320);
    let mut data = vec![0f32; 3 * w * 48];
    for (j, p) in cut.pic.resized(cw, 48).px.chunks_exact(3).enumerate() {
        for c in 0..3 {
            data[(c * 48 + j / cw) * w + j % cw] = p[c] as f32 / 127.5 - 1.0;
        }
    }
    let (mut ids, mut probs, mut plains) = (Vec::new(), Vec::new(), Vec::new());
    let known = ffi::ocr_read(&data, 1, w as i32, plain(), &mut ids, &mut probs, &mut plains).map_err(|e| e.to_string())?;
    if known as usize != chars().len() {
        return Err("the list of characters doesn't belong to the model".into());
    }
    let mut read = Read::default();
    let mut last = 0;
    for (s, id) in ids.iter().enumerate() {
        if *id != 0 && *id != last {
            let mut c = chars()[*id as usize].as_str();
            // Slanted and script letters often look accented ("untíl"). Where the model saw the plain letter as at
            // all likely, it is one: real accents leave it at 0.1% or less (í), or well behind (others).
            if plains[s] > if "íì".contains(c) { 0.01 } else { 0.3 * probs[s] } {
                c = chars()[plain()[*id as usize] as usize].as_str();
            }
            // Steps are evenly spaced over the padded width.
            let x = (s as f64 + 0.5) * w as f64 / ids.len() as f64 * cut.pic.w as f64 / cw as f64;
            read.chars.push((c, probs[s], x));
        }
        last = *id;
    }
    Ok(read)
}

fn read_here(pic: &Picture) -> Result<Vec<Line>, String> {
    let t0 = Instant::now();
    let quads = detect(pic)?;
    let t1 = Instant::now();
    // Each piece of text, cut out; very long lines in several parts.
    let cuts: Vec<Vec<Cut>> = quads
        .iter()
        .map(|q| {
            let (w, h) = (dist(q[0], q[1]), dist(q[0], q[3]));
            let cut = Cut::new(pic, *q, h / w >= 1.5);
            if w / h > LONG * 1.25 { cut.parts(pic) } else { vec![cut] }
        })
        .collect();
    let mut reads = read_cuts(&cuts.iter().flatten().collect::<Vec<_>>())?.into_iter();
    eprintln!("SnipBoard: {} pieces, found in {} ms, read in {} ms", cuts.len(), (t1 - t0).as_millis(), t1.elapsed().as_millis());
    Ok(cuts
        .iter()
        .filter_map(|parts| {
            let mut line: Option<Line> = None;
            for cut in parts {
                let r = reads.next()?;
                let Some(l) = words(cut, &r).filter(|_| r.sure() >= 0.5) else { continue };
                line = Some(match line {
                    None => l,
                    Some(mut a) => {
                        a.rect = a.rect.union(&l.rect);
                        let mut more = l.words.into_iter();
                        // Chinese and Japanese have no spaces, so a join there is in the middle of the text.
                        if let (Some(last), Some(first)) = (a.words.last_mut(), more.as_slice().first()) {
                            if last.text.chars().last().is_some_and(is_cjk) && first.text.chars().next().is_some_and(is_cjk) {
                                last.text.push_str(&first.text);
                                last.rect = last.rect.union(&first.rect);
                                more.next();
                            }
                        }
                        a.words.extend(more);
                        a
                    }
                });
            }
            line
        })
        .collect())
}

/// Splits what was read into words at its spaces, each with a box round its ink.
fn words(cut: &Cut, read: &Read) -> Option<Line> {
    let mut groups: Vec<(String, f64, f64)> = Vec::new();
    let mut fresh = true;
    for (ch, _, x) in &read.chars {
        if ch.trim().is_empty() {
            fresh = true;
            continue;
        }
        match groups.last_mut().filter(|_| !fresh) {
            Some(g) => {
                g.0.push_str(ch);
                g.2 = *x;
            }
            None => groups.push((ch.to_string(), *x, *x)),
        }
        fresh = false;
    }
    if groups.is_empty() {
        return None;
    }
    for g in &mut groups {
        tidy(&mut g.0);
    }
    let ink = Ink::of(&cut.pic);
    let last = groups.len() - 1;
    let mut edges = vec![(0.0, 0.0); groups.len()];
    edges[0].0 = ink.first_from(0, groups[0].1);
    edges[last].1 = ink.last_before(groups[last].2);
    for i in 0..last {
        let (a, b) = ink.gap(groups[i].2, groups[i + 1].1);
        edges[i].1 = a;
        edges[i + 1].0 = b;
    }
    let mut words: Vec<Word> = Vec::new();
    let mut prev: Option<f64> = None;
    for (g, (a, b)) in groups.into_iter().zip(edges) {
        let rect = cut.back(a, ink.top, b.max(a + 1.0), ink.bottom);
        // "main( )": in code lettering the model takes the room between empty brackets for a space.
        let tight = prev.is_some_and(|p| a - p < 0.6 * (ink.bottom - ink.top));
        prev = Some(b);
        match words.last_mut().filter(|w| tight && w.text.ends_with('(') && g.0.starts_with(')')) {
            Some(w) => {
                w.text.push_str(&g.0);
                w.rect = w.rect.union(&rect);
            }
            None => words.push(Word { text: g.0, rect }),
        }
    }
    let rect = words.iter().skip(1).fold(words[0].rect.clone(), |r, w| r.union(&w.rect));
    Some(Line { words, rect })
}

/// Misreadings that can't be right: a letter O straight after a digit in a number ("1O"), and the Romanian ș straight
/// before one ("ș24.50": a dollar sign in some lettering).
fn tidy(word: &mut String) {
    let digit = |c: Option<&char>| c.is_some_and(char::is_ascii_digit);
    let c: Vec<char> = word.chars().collect();
    let number = c.iter().all(|c| c.is_ascii_digit() || "O.,:%$€£".contains(*c));
    *word = (0..c.len())
        .map(|i| match c[i] {
            'O' if number && i > 0 && digit(c.get(i - 1)) => '0',
            'ș' | 'ş' if i == 0 && digit(c.get(1)) => '$',
            x => x,
        })
        .collect();
}

/// Where a cut has ink (pixels unlike its background): which columns, and the top and bottom of the line.
struct Ink {
    cols: Vec<bool>,
    top: f64,
    bottom: f64,
}

impl Ink {
    fn of(pic: &Picture) -> Ink {
        // The background is the commonest colour (to the nearest 16th).
        let mut count = std::collections::HashMap::new();
        for p in pic.px.chunks_exact(3) {
            *count.entry([p[0] >> 4, p[1] >> 4, p[2] >> 4]).or_insert(0u32) += 1;
        }
        let bg = count.into_iter().max_by_key(|(k, n)| (*n, *k)).map(|(k, _)| k.map(|v| v as i32 * 16 + 8)).unwrap_or([255; 3]);
        let diff: Vec<i32> = pic.px.chunks_exact(3).map(|p| (0..3).map(|c| (p[c] as i32 - bg[c]).abs()).max().unwrap()).collect();
        let strongest = diff.iter().copied().max().unwrap_or(0);
        let limit = (strongest / 3).max(24);
        let on = |x: usize, y: usize| diff[y * pic.w + x] > limit;
        let row: Vec<usize> = (0..pic.h).map(|y| (0..pic.w).filter(|x| on(*x, y)).count()).collect();
        // A row that's ink nearly all the way across is an underline or a box's edge.
        let text = |y: usize| row[y] > 0 && row[y] * 10 < pic.w * 9;
        // The line is the band of rows through the middle; bits of the lines above and below, cut off from it by a
        // clear row near the edge, don't count.
        let mid = (pic.h / 4..=pic.h * 3 / 4).filter(|y| *y < pic.h).max_by_key(|y| if text(*y) { row[*y] } else { 0 }).unwrap_or(pic.h / 2);
        let (mut top, mut bottom) = (mid, mid);
        for y in (0..mid).rev() {
            if text(y) {
                top = y;
            } else if y * 4 < pic.h {
                break;
            }
        }
        for y in mid + 1..pic.h {
            if text(y) {
                bottom = y;
            } else if y * 4 > pic.h * 3 {
                break;
            }
        }
        let cols = (0..pic.w).map(|x| (top..=bottom).any(|y| text(y) && on(x, y))).collect();
        Ink { cols, top: top as f64, bottom: bottom as f64 + 1.0 }
    }

    fn first_from(&self, from: usize, to: f64) -> f64 {
        (from..(to as usize).min(self.cols.len())).find(|x| self.cols[*x]).map(|x| x as f64).unwrap_or(to.max(0.0))
    }

    fn last_before(&self, from: f64) -> f64 {
        (from as usize..self.cols.len()).rev().find(|x| self.cols[*x]).map(|x| x as f64 + 1.0).unwrap_or(from + 1.0)
    }

    /// The widest clear stretch between two characters' middles: where one word ends and the next begins.
    fn gap(&self, a: f64, b: f64) -> (f64, f64) {
        let (from, to) = (a as usize, (b as usize).min(self.cols.len()));
        let mut best = (0, 0);
        let mut start = None;
        for x in from..to {
            match (self.cols[x], start) {
                (false, None) => start = Some(x),
                (true, Some(s)) => {
                    if x - s > best.1 - best.0 {
                        best = (s, x);
                    }
                    start = None;
                }
                _ => {}
            }
        }
        if let Some(s) = start {
            if to - s > best.1 - best.0 {
                best = (s, to);
            }
        }
        if best.1 > best.0 {
            (best.0 as f64, best.1 as f64)
        } else {
            let m = (a + b) / 2.0;
            (m, m)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn impossible_characters_are_put_right() {
        let t = |s: &str| {
            let mut w = s.to_string();
            tidy(&mut w);
            w
        };
        assert_eq!(t("1O"), "10");
        assert_eq!(t("2O26"), "2026");
        assert_eq!(t("ș24.50"), "$24.50");
        assert_eq!(t("O2"), "O2");
        assert_eq!(t("5GO"), "5GO");
        assert_eq!(t("școală"), "școală");
    }

    #[test]
    fn a_patch_of_text_becomes_a_box_that_takes_in_the_letters() {
        // A 40 × 6 patch in a 100 × 40 map.
        let mut map = vec![0.0; 4000];
        for y in 10..16 {
            for x in 20..60 {
                map[y * 100 + x] = 0.9;
            }
        }
        let b = boxes(&map, 100, 40);
        assert_eq!(b.len(), 1);
        let [tl, tr, br, _] = b[0];
        assert!(tl.0 < 17.0 && tl.0 > 12.0 && tl.1 < 8.0 && tr.0 > 62.0 && br.1 > 18.0, "{b:?}");
        // A faint patch isn't text.
        assert!(boxes(&map.iter().map(|v| v * 0.5).collect::<Vec<_>>(), 100, 40).is_empty());
    }

    #[test]
    fn slanted_text_gets_a_slanted_box() {
        let pts: Vec<P> = (0..50).flat_map(|i| [(i as f64, i as f64 * 0.2), (i as f64 - 1.0, i as f64 * 0.2 + 5.0)]).collect();
        let (q, short) = min_rect(&pts, 0.0).unwrap();
        assert!((short - 5.1).abs() < 0.3, "{short}");
        assert!(((q[1].1 - q[0].1) / (q[1].0 - q[0].0) - 0.2).abs() < 0.02, "{q:?}");
    }

    #[test]
    fn words_get_the_boxes_of_their_ink() {
        // Two black blocks (x 4–14 and 24–40, y 5–15) on white, read as "ab cd".
        let (w, h) = (48, 20);
        let mut px = vec![255; w * h * 3];
        for y in 5..15 {
            for x in (4..14).chain(24..40) {
                px[(y * w + x) * 3..][..3].fill(0);
            }
        }
        let pic = Picture { w, h, px };
        let cut = Cut::new(&pic, [(0.0, 0.0), (48.0, 0.0), (48.0, 20.0), (0.0, 20.0)], false);
        let read = Read { chars: vec![("a", 1.0, 7.0), ("b", 1.0, 12.0), (" ", 1.0, 19.0), ("c", 1.0, 28.0), ("d", 1.0, 36.0)] };
        let line = words(&cut, &read).unwrap();
        assert_eq!(line.words.iter().map(|w| w.text.as_str()).collect::<Vec<_>>(), ["ab", "cd"]);
        assert_eq!(line.words[0].rect, Rect { x: 4.0, y: 5.0, w: 10.0, h: 10.0 });
        assert_eq!(line.words[1].rect, Rect { x: 24.0, y: 5.0, w: 16.0, h: 10.0 });
    }

    #[test]
    fn languages_the_models_know() {
        assert!(reads("eng") && reads("deu+eng") && reads("jpn") && reads(""));
        assert!(!reads("rus+eng") && !reads("kor") && !reads("ell") && !reads("vie"));
    }
}
