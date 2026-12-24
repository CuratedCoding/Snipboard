//! The built-in model: a small model that runs on this computer with no server to set up.
//!
//! SnipBoard ships its own build of llama.cpp's server (in /usr/lib/snipboard/llama) and runs it as a hidden helper
//! program only while the built-in model is in use: started on the first request, listening on 127.0.0.1 only with a
//! one-time key, and stopped after IDLE_SECS without requests, which hands all its memory back. A crash in the
//! engine can't take SnipBoard down. Requests then go through the same streaming code as any llama.cpp server.
//!
//! Models are downloaded on first use into ~/.local/share/SnipBoard/Models and checked against their SHA-256.
//! Chosen 2026-12-08 after tests on a 2014 quad-core PC: Qwen3-1.7B scored 8/10 in every run;
//! Qwen3.5-0.8B 6½ (the lighter choice). A GGUF file of the person's own can be used too.

use std::collections::BTreeMap;
use std::io::{Read, Seek, SeekFrom};
use std::net::TcpListener;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Mutex;
use std::time::{Duration, Instant};

/// A model offered for download.
pub struct CatalogModel {
    pub id: &'static str,
    pub title: &'static str,
    pub detail: &'static str,
    pub file: &'static str,
    pub url: &'static str,
    pub size: u64,
    pub sha256: &'static str,
    pub license: &'static str,
    pub recommended: bool,
    /// A second file that lets the model see pictures, for models that can.
    pub eyes: Option<Part>,
    /// Whether it's good enough with the writing tools (tools/format-test.py, 2026-12-18: 1.7B about 9 in 10, 0.8B
    /// 6 in 10).
    pub formats: bool,
}

/// A file to download.
#[derive(Clone, Copy)]
pub struct Part {
    pub file: &'static str,
    pub url: &'static str,
    pub size: u64,
    pub sha256: &'static str,
}

impl CatalogModel {
    fn parts(&self) -> impl Iterator<Item = Part> {
        std::iter::once(Part { file: self.file, url: self.url, size: self.size, sha256: self.sha256 }).chain(self.eyes)
    }
    /// What's still to download into `dir`.
    pub fn missing(&self, dir: &Path) -> Vec<Part> {
        self.parts().filter(|p| !is_model(&dir.join(p.file))).collect()
    }
}

/// A finished model file. Downloads and copies only get their name once their checksum is right, so the name says the
/// file is whole; its size isn't compared, so that a model someone has keeps working when a later version of SnipBoard
/// offers a newer file for it.
fn is_model(path: &Path) -> bool {
    let mut magic = [0u8; 4];
    std::fs::File::open(path).and_then(|mut f| f.read_exact(&mut magic)).is_ok() && &magic == b"GGUF"
}

/// Never change an id or a file name here: people have these models on their computers, and would have to download them
/// again. A different model gets an entry of its own.
pub const CATALOG: &[CatalogModel] = &[
    CatalogModel {
        id: "qwen3-1.7b",
        title: "Qwen3 1.7B",
        detail: "The best small model in SnipBoard's tests. Needs about 2.5 GB of free memory while in use.",
        file: "Qwen3-1.7B-Q4_K_M.gguf",
        url: "https://huggingface.co/ggml-org/Qwen3-1.7B-GGUF/resolve/main/Qwen3-1.7B-Q4_K_M.gguf",
        size: 1_282_439_264,
        sha256: "d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5",
        license: "Apache 2.0",
        recommended: true,
        eyes: None,
        formats: true,
    },
    CatalogModel {
        id: "qwen3.5-0.8b",
        title: "Qwen3.5 0.8B",
        detail: "Lighter and a little faster, but makes more mistakes when it writes, and only does plainly worded changes to fonts and styles. It can look at pictures and answer questions about them. Needs about 1.5 GB of free memory while in use.",
        file: "Qwen3.5-0.8B-Q4_0.gguf",
        url: "https://huggingface.co/ggml-org/Qwen3.5-0.8B-GGUF/resolve/main/Qwen3.5-0.8B-Q4_0.gguf",
        size: 563_036_064,
        sha256: "57d1997790d1744fba5b40a7317df71ea5e2acee28c47e78f0cce39c0703f8cf",
        license: "Apache 2.0",
        recommended: false,
        eyes: Some(Part {
            file: "mmproj-Qwen3.5-0.8B-Q8_0.gguf",
            url: "https://huggingface.co/ggml-org/Qwen3.5-0.8B-GGUF/resolve/main/mmproj-Qwen3.5-0.8B-Q8_0.gguf",
            size: 115_923_616,
            sha256: "6c956be1be0cedf25f0c0452c0ec3d084608a5207ffca064f28ced88ace4d84d",
        }),
        formats: false,
    },
];

/// Longest text the built-in model takes (characters, about a page); a longer one goes to the backups, or is refused
/// with a message. Tested on a 2014 quad-core PC: a long text is slow, because each new word takes longer as the
/// text grows (10 tokens a second on short texts, 6.5 with 3,300 tokens of text), and Qwen3-1.7B copied a 9,500
/// character document line by line instead of summarising it (7 minutes), or answered with part of its instructions.
pub const MAX_CHARS: usize = 4_000;
/// The longest answer (tokens): a few minutes at most.
const MAX_OUTPUT: usize = 2048;
/// The helper program is stopped after this long without a request.
pub const IDLE_SECS: u64 = 300;
/// The context sizes the helper is started with: the smallest that fits the text (memory grows with it).
const CONTEXTS: &[u32] = &[2048, 4096, 8192];

pub fn catalog(id: &str) -> Option<&'static CatalogModel> {
    CATALOG.iter().find(|m| m.id == id)
}

/// SnipBoard's own models folder, ~/.local/share/SnipBoard/Models (next to the clipboard history). A downloaded
/// model is stored here unless the person picked another folder for it.
pub fn models_dir() -> PathBuf {
    let data = std::env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .unwrap_or_else(|| PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".local/share"));
    data.join("SnipBoard").join("Models")
}

/// The folders picked for downloaded models (catalog id -> folder), from ai.json's `modelFolders`. Kept here so
/// any thread can find a model's file; ai_run updates it whenever the settings are loaded or saved.
static FOLDERS: Mutex<BTreeMap<String, PathBuf>> = Mutex::new(BTreeMap::new());

pub fn set_model_folders(folders: &BTreeMap<String, String>) {
    let mut f = FOLDERS.lock().unwrap_or_else(|e| e.into_inner());
    *f = folders.iter().filter(|(_, v)| Path::new(v).is_absolute()).map(|(k, v)| (k.clone(), PathBuf::from(v))).collect();
}

/// The folder a catalog model is (or will be) stored in.
pub fn model_folder(model: &str) -> PathBuf {
    FOLDERS.lock().unwrap_or_else(|e| e.into_inner()).get(model).cloned().unwrap_or_else(models_dir)
}

/// A folder the person picked that isn't there now (for example on a drive that isn't connected).
pub fn missing_folder(model: &str) -> Option<PathBuf> {
    let f = FOLDERS.lock().unwrap_or_else(|e| e.into_inner()).get(model).cloned()?;
    (!f.is_dir()).then_some(f)
}

/// What to record in `modelFolders` for a model stored in `dir`: nothing for SnipBoard's own folder.
pub fn folder_setting(dir: &Path) -> Option<String> {
    let own = models_dir();
    let same = dir == own || (dir.canonicalize().ok().is_some_and(|d| own.canonicalize().ok() == Some(d)));
    (!same).then(|| dir.display().to_string())
}

/// Where a model's file is (or will be): a catalog id, or the path of the person's own file.
pub fn model_file(model: &str) -> Option<PathBuf> {
    if let Some(m) = catalog(model) {
        return Some(model_folder(model).join(m.file));
    }
    let p = Path::new(model);
    p.is_absolute().then(|| p.to_path_buf())
}

pub fn is_downloaded(model: &str) -> bool {
    match catalog(model) {
        Some(m) => is_model(&model_folder(model).join(m.file)),
        None => model_file(model).is_some_and(|p| p.is_file()),
    }
}

/// The file that lets `model` see pictures, when it's been downloaded.
pub fn eyes_file(model: &str) -> Option<PathBuf> {
    let m = catalog(model).filter(|_| is_downloaded(model))?;
    let eyes = m.eyes?;
    let f = model_folder(model).join(eyes.file);
    is_model(&f).then_some(f)
}

/// Deletes a downloaded model's files.
pub fn delete_download(model: &str) {
    let Some(m) = catalog(model) else { return };
    let dir = model_folder(model);
    stop_if_using(&dir.join(m.file));
    for p in m.parts() {
        let _ = std::fs::remove_file(dir.join(p.file));
    }
}

/// Free space for files in `dir`, in bytes.
pub fn free_space(dir: &Path) -> Option<u64> {
    use std::os::unix::ffi::OsStrExt;
    let c = std::ffi::CString::new(dir.as_os_str().as_bytes()).ok()?;
    let mut st: libc::statvfs = unsafe { std::mem::zeroed() };
    // SAFETY: a valid C string and a zeroed struct for the result.
    if unsafe { libc::statvfs(c.as_ptr(), &mut st) } != 0 {
        return None;
    }
    Some(st.f_bavail as u64 * st.f_frsize as u64)
}

/// A folder typed or picked by the person: a file:// address, ~ for the home folder, or a full path.
pub fn folder_from_input(text: &str) -> Result<PathBuf, String> {
    let t = text.trim();
    let t = t.strip_prefix("file://").map(percent_decode).unwrap_or_else(|| t.to_string());
    let p = if t == "~" || t.starts_with("~/") {
        PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(t.trim_start_matches('~').trim_start_matches('/'))
    } else {
        PathBuf::from(&t)
    };
    if t.is_empty() || !p.is_absolute() {
        return Err("Type the folder's full path (starting with / or ~), or use Change… to pick it.".into());
    }
    if !p.is_dir() {
        return Err(format!("There's no folder at {}. Use Change… to pick a folder or make a new one.", p.display()));
    }
    Ok(p.canonicalize().unwrap_or(p))
}

fn percent_decode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%' && i + 2 < b.len() {
            if let Ok(v) = u8::from_str_radix(&s[i + 1..i + 3], 16) {
                out.push(v);
                i += 3;
                continue;
            }
        }
        out.push(b[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Moves for which Cancel was pressed (by job number).
static CANCELLED: Mutex<Vec<i32>> = Mutex::new(Vec::new());

pub fn cancel_move(job: i32) {
    CANCELLED.lock().unwrap_or_else(|e| e.into_inner()).push(job);
}

fn move_cancelled(job: i32) -> bool {
    CANCELLED.lock().unwrap_or_else(|e| e.into_inner()).contains(&job)
}

/// Moves a downloaded catalog model (with the file that lets it see) into `to` (an existing folder). Within one drive
/// this is instant; to another drive the files are copied with their checksums checked, and only then are the old
/// copies deleted. `progress` gets (bytes copied, total). Returns the message to show; the caller records the new folder.
pub fn move_model(job: i32, model: &str, to: &Path, mut progress: impl FnMut(u64, u64)) -> Result<String, String> {
    let Some(m) = catalog(model) else { return Err("SnipBoard doesn't know that model.".into()) };
    let from = model_folder(model);
    if !to.is_dir() {
        return Err(format!("There's no folder at {}.", to.display()));
    }
    if from.canonicalize().ok() == to.canonicalize().ok() {
        return Ok(format!("The model is already in {}.", to.display()));
    }
    let missing = m.missing(&from);
    let have = |p: &Part| !missing.iter().any(|x| x.file == p.file);
    // A copy already in the new folder is used if it's the right file.
    let mut there: Vec<Part> = Vec::new();
    for p in m.parts().filter(|p| to.join(p.file).exists()) {
        if file_sha256(&to.join(p.file)).as_deref() != Some(p.sha256) {
            return Err(format!("There's already a different file called {} in that folder, so nothing was moved.", p.file));
        }
        there.push(p);
    }
    let is_there = |p: &Part| there.iter().any(|x| x.file == p.file);
    let moving: Vec<Part> = m.parts().filter(|p| have(p) && !is_there(p)).collect();
    if moving.is_empty() && !there.iter().any(|p| p.file == m.file) {
        // Nothing to move (not downloaded yet, or its folder isn't there): later downloads go to the new folder.
        return Ok(format!("The model will be stored in {}.", to.display()));
    }
    stop_if_using(&from.join(m.file));
    let old: Vec<PathBuf> = m.parts().filter(|p| have(p)).map(|p| from.join(p.file)).collect();
    let total: u64 = moving.iter().map(|p| p.size).sum();
    let mut copied: Vec<PathBuf> = Vec::new();
    let mut renamed: Vec<(PathBuf, PathBuf)> = Vec::new();
    let mut before = 0;
    let mut result = Ok(());
    for p in &moving {
        let (src, dest) = (from.join(p.file), to.join(p.file));
        let free = free_space(to).unwrap_or(u64::MAX);
        result = match std::fs::rename(&src, &dest) {
            Ok(()) => {
                renamed.push((src, dest));
                Ok(())
            }
            Err(e) if e.kind() == std::io::ErrorKind::CrossesDevices && free < total - before + 200_000_000 => Err(format!(
                "There isn't enough free space: the model needs {}, and {} is free in {}.",
                size_text(total),
                size_text(free),
                to.display()
            )),
            Err(e) if e.kind() == std::io::ErrorKind::CrossesDevices => {
                copied.push(dest.clone());
                copy_checked(job, &src, &dest, p, |done| progress(before + done, total))
            }
            Err(e) if e.kind() == std::io::ErrorKind::PermissionDenied => Err(format!("SnipBoard isn't allowed to write in {}. Pick a folder of your own.", to.display())),
            Err(e) => Err(format!("The model couldn't be moved: {e}")),
        };
        if result.is_err() {
            break;
        }
        before += p.size;
    }
    CANCELLED.lock().unwrap_or_else(|e| e.into_inner()).retain(|j| *j != job);
    if let Err(e) = result {
        // Everything stays in the old folder.
        for f in &copied {
            let _ = std::fs::remove_file(f);
        }
        for (src, dest) in &renamed {
            let _ = std::fs::rename(dest, src);
        }
        return Err(e);
    }
    for f in old {
        let _ = std::fs::remove_file(f);
    }
    Ok(if moving.is_empty() {
        format!("The model is now used from {}.", to.display())
    } else if copied.is_empty() {
        format!("Moved to {}.", to.display())
    } else {
        format!("Moved to {} (copied and checked).", to.display())
    })
}

/// Copies a model file to another drive, checking what arrives.
fn copy_checked(job: i32, from: &Path, dest: &Path, p: &Part, mut progress: impl FnMut(u64)) -> Result<(), String> {
    use sha2::Digest;
    use std::io::Write as _;
    let part = dest.with_file_name(format!("{}.part", p.file));
    let folder = || dest.parent().map(|d| d.display().to_string()).unwrap_or_default();
    let result = (|| -> Result<(), String> {
        let mut src = std::fs::File::open(from).map_err(|e| format!("The model couldn't be read: {e}"))?;
        let mut out = std::fs::File::create(&part).map_err(|e| {
            if e.kind() == std::io::ErrorKind::PermissionDenied {
                format!("SnipBoard isn't allowed to write in {}. Pick a folder of your own.", folder())
            } else {
                format!("Couldn't write in {}: {e}", folder())
            }
        })?;
        let mut hasher = sha2::Sha256::new();
        let mut buf = vec![0u8; 1 << 20];
        let mut done = 0u64;
        let mut last = Instant::now();
        loop {
            if move_cancelled(job) {
                return Err("The move was cancelled. The model is still in its old folder.".into());
            }
            let n = src.read(&mut buf).map_err(|e| format!("The model couldn't be read: {e}"))?;
            if n == 0 {
                break;
            }
            out.write_all(&buf[..n]).map_err(|e| format!("The model couldn't be copied: {e}"))?;
            hasher.update(&buf[..n]);
            done += n as u64;
            if last.elapsed().as_millis() >= 250 {
                last = Instant::now();
                progress(done);
            }
        }
        out.sync_all().map_err(|e| format!("The model couldn't be copied: {e}"))?;
        let hex: String = hasher.finalize().iter().map(|b| format!("{b:02x}")).collect();
        // (A file from an earlier version of the list has another checksum: its copy is compared with what was read.)
        let same = if done == p.size { hex == p.sha256 } else { file_sha256(&part).as_ref() == Some(&hex) };
        if !same {
            return Err("The copy came out damaged (its checksum didn't match), so it was deleted. The model is still in its old folder.".into());
        }
        std::fs::rename(&part, dest).map_err(|e| format!("The model couldn't be copied: {e}"))
    })();
    if result.is_err() {
        let _ = std::fs::remove_file(&part);
    }
    result
}

fn file_sha256(path: &Path) -> Option<String> {
    use sha2::Digest;
    let mut f = std::fs::File::open(path).ok()?;
    let mut h = sha2::Sha256::new();
    std::io::copy(&mut f, &mut h).ok()?;
    Some(h.finalize().iter().map(|b| format!("{b:02x}")).collect())
}

/// "Qwen3 1.7B", or the file's name for the person's own model.
pub fn model_title(model: &str) -> String {
    if let Some(m) = catalog(model) {
        return m.title.to_string();
    }
    Path::new(model).file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_else(|| model.to_string())
}

/// Checks that a file is a GGUF model llama.cpp can load.
pub fn check_model_file(path: &str) -> Result<(), String> {
    let p = Path::new(path);
    if !p.is_absolute() {
        return Err("Choose the model's file.".into());
    }
    let mut f = std::fs::File::open(p).map_err(|e| format!("The file can't be opened: {e}"))?;
    let mut magic = [0u8; 4];
    if f.read_exact(&mut magic).is_err() || &magic != b"GGUF" {
        return Err("This isn't a GGUF model file. The built-in engine needs a model in GGUF format (a file ending in .gguf).".into());
    }
    Ok(())
}

/// "1.28 GB".
pub fn size_text(bytes: u64) -> String {
    if bytes >= 1_000_000_000 {
        format!("{:.2} GB", bytes as f64 / 1e9)
    } else {
        format!("{:.0} MB", bytes as f64 / 1e6)
    }
}

/// A rough token count for planning (a token is rarely less than 3 characters of English).
pub fn tokens_for(chars: usize) -> usize {
    chars / 3 + 1
}

/// The answer's length limit: room for a translation or JSON of the text, and a stop for a model that repeats itself.
pub fn output_cap(chars: usize) -> u32 {
    (2 * tokens_for(chars) + 128).clamp(512, MAX_OUTPUT) as u32
}

/// The context to start the helper with for a text of `chars` characters. `extra`: tokens of a list of tools or a
/// picture.
pub fn context_for(chars: usize, extra: usize) -> u32 {
    let need = tokens_for(chars) + 400 + extra + output_cap(chars) as usize;
    CONTEXTS.iter().copied().find(|c| *c as usize >= need).unwrap_or(*CONTEXTS.last().unwrap())
}

/// Small models sometimes end lines with two spaces (a Markdown line break): no use in a clipboard tile.
pub fn trim_line_ends(text: &str) -> String {
    text.lines().map(str::trim_end).collect::<Vec<_>>().join("\n")
}

/// True when the end of an answer is the same short piece over and over (a small model stuck in a loop).
pub fn looping(text: &str) -> bool {
    // Only the end matters (and this runs for every piece of the answer).
    let mut chars: Vec<char> = text.chars().rev().take(240).collect();
    chars.reverse();
    let n = chars.len();
    for period in 1..=60usize {
        // At least 4 repeats, and at least 120 characters for short pieces.
        let span = (period * 4).max(120);
        if n < span {
            continue;
        }
        let tail = &chars[n - span..];
        if tail.iter().all(|c| c.is_whitespace()) {
            continue;
        }
        if (period..span).all(|i| tail[i] == tail[i - period]) {
            return true;
        }
    }
    false
}

// ---- The helper program ----

/// The folder with llama-server and its libraries: SNIPBOARD_LLAMA_DIR, the installed one, or the one in vendor/.
pub fn engine_dir() -> Option<PathBuf> {
    let has = |d: &Path| d.join("llama-server").is_file();
    if let Some(d) = std::env::var_os("SNIPBOARD_LLAMA_DIR").map(PathBuf::from) {
        return has(&d).then_some(d);
    }
    let installed = PathBuf::from("/usr/lib/snipboard/llama");
    if has(&installed) {
        return Some(installed);
    }
    let dev = std::env::current_exe().ok()?.ancestors().nth(3)?.join("vendor/llama-dist");
    has(&dev).then_some(dev)
}

struct Server {
    child: Child,
    port: u16,
    key: String,
    model: PathBuf,
    eyes: Option<PathBuf>,
    context: u32,
    last_used: Instant,
    log: PathBuf,
}

static SERVER: Mutex<Option<Server>> = Mutex::new(None);
static WATCHDOG: std::sync::Once = std::sync::Once::new();

fn log_path() -> PathBuf {
    crate::snipper::runtime_dir().join("builtin-engine.log")
}

/// The last lines the helper wrote, for a message when it fails.
fn log_tail(path: &Path) -> String {
    let Ok(mut f) = std::fs::File::open(path) else { return String::new() };
    let len = f.metadata().map(|m| m.len()).unwrap_or(0);
    let _ = f.seek(SeekFrom::Start(len.saturating_sub(4000)));
    let mut s = String::new();
    let _ = f.read_to_string(&mut s);
    let lines: Vec<&str> = s.lines().filter(|l| !l.trim().is_empty()).collect();
    // llama.cpp's own error lines say what went wrong; otherwise the last line.
    let errors: Vec<&str> = lines.iter().copied().filter(|l| l.contains("error") || l.contains("failed")).collect();
    let pick = if errors.is_empty() { lines.last().copied().unwrap_or("").to_string() } else { errors[errors.len().saturating_sub(2)..].join(" ") };
    pick.trim().chars().take(300).collect()
}

fn free_port() -> Result<u16, String> {
    let l = TcpListener::bind(("127.0.0.1", 0)).map_err(|e| format!("No free port on this computer ({e})."))?;
    l.local_addr().map(|a| a.port()).map_err(|e| e.to_string())
}

fn new_key() -> String {
    uuid::Uuid::new_v4().simple().to_string()
}

/// Makes sure the helper is running `model` with room for `context` tokens; returns its port and key. Starting
/// takes a moment: the caller waits for /health. `eyes`: the file that lets it see pictures, when the request has one.
pub fn ensure(model: &Path, context: u32, eyes: Option<PathBuf>) -> Result<(u16, String), String> {
    let mut guard = SERVER.lock().unwrap();
    if let Some(s) = guard.as_mut() {
        let running = matches!(s.child.try_wait(), Ok(None));
        if running && s.model == model && s.context >= context && (eyes.is_none() || s.eyes == eyes) {
            s.last_used = Instant::now();
            return Ok((s.port, s.key.clone()));
        }
        stop_server(s);
        *guard = None;
    }
    let dir = engine_dir().ok_or("SnipBoard's built-in engine is missing (it belongs in /usr/lib/snipboard/llama). Reinstall SnipBoard.")?;
    if !model.is_file() {
        return Err("The model's file isn't there any more. Download it again in Settings > AI.".into());
    }
    let port = free_port()?;
    let key = new_key();
    let log = log_path();
    let out = std::fs::File::create(&log).map_err(|e| format!("Couldn't write {}: {e}", log.display()))?;
    let err = out.try_clone().map_err(|e| e.to_string())?;
    let mut cmd = Command::new(dir.join("llama-server"));
    cmd.arg("-m").arg(model)
        .args(["--host", "127.0.0.1", "--port", &port.to_string()])
        .args(["--api-key", &key])
        .args(["-c", &context.to_string(), "-np", "1", "--jinja"])
        // Flash attention made answers slower on a processor (2014 quad-core: 4.4 tokens a second instead of 6.5).
        .args(["-fa", "off"])
        .env("LD_LIBRARY_PATH", &dir)
        .stdin(Stdio::null())
        .stdout(out)
        .stderr(err);
    if let Some(e) = &eyes {
        cmd.arg("--mmproj").arg(e);
    }
    // The helper stops if SnipBoard ends in any way, even a crash.
    {
        use std::os::unix::process::CommandExt;
        // SAFETY: only async-signal-safe calls between fork and exec.
        unsafe {
            cmd.pre_exec(|| {
                libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGTERM as libc::c_ulong);
                Ok(())
            });
        }
    }
    let child = cmd.spawn().map_err(|e| format!("The built-in engine couldn't be started: {e}"))?;
    *guard = Some(Server { child, port, key: key.clone(), model: model.to_path_buf(), eyes, context, last_used: Instant::now(), log });
    drop(guard);
    WATCHDOG.call_once(|| {
        std::thread::spawn(|| loop {
            std::thread::sleep(Duration::from_secs(20));
            let mut g = SERVER.lock().unwrap();
            if let Some(s) = g.as_mut() {
                if s.last_used.elapsed() >= Duration::from_secs(IDLE_SECS) || !matches!(s.child.try_wait(), Ok(None)) {
                    stop_server(s);
                    *g = None;
                }
            }
        });
    });
    Ok((port, key))
}

/// Ok while the helper is running; the reason when it has stopped.
pub fn alive() -> Result<(), String> {
    let mut guard = SERVER.lock().unwrap();
    let Some(s) = guard.as_mut() else { return Err("The built-in engine isn't running.".into()) };
    match s.child.try_wait() {
        Ok(None) => Ok(()),
        _ => {
            let tail = log_tail(&s.log);
            *guard = None;
            Err(if tail.is_empty() { "The built-in engine stopped while loading the model.".into() } else { format!("The built-in engine stopped while loading the model ({tail}).") })
        }
    }
}

/// A request is using the helper: it isn't idle.
pub fn touch() {
    if let Some(s) = SERVER.lock().unwrap().as_mut() {
        s.last_used = Instant::now();
    }
}

/// Stops the helper if it has this model file open (before the file is moved or deleted).
pub fn stop_if_using(file: &Path) {
    let mut g = SERVER.lock().unwrap_or_else(|e| e.into_inner());
    if g.as_ref().is_some_and(|s| s.model == file) {
        if let Some(mut s) = g.take() {
            stop_server(&mut s);
        }
    }
}

fn stop_server(s: &mut Server) {
    // SIGTERM lets it close cleanly; it is killed if it hasn't gone within 2 seconds.
    unsafe {
        libc::kill(s.child.id() as libc::pid_t, libc::SIGTERM);
    }
    for _ in 0..20 {
        if !matches!(s.child.try_wait(), Ok(None)) {
            return;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    let _ = s.child.kill();
    let _ = s.child.wait();
}

/// Stops the helper (when SnipBoard quits).
pub fn shutdown() {
    if let Some(mut s) = SERVER.lock().unwrap().take() {
        stop_server(&mut s);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn contexts_grow_with_the_text() {
        assert_eq!(context_for(60, 0), 2048);
        assert_eq!(context_for(1000, 0), 2048);
        assert_eq!(context_for(2000, 0), 4096);
        assert_eq!(context_for(MAX_CHARS, 0), 4096);
        assert_eq!(context_for(60, 1200), 4096);
        assert_eq!(context_for(0, 1400), 4096);
        assert_eq!(context_for(MAX_CHARS, 1200), 8192);
        assert!(tokens_for(MAX_CHARS) + 400 + output_cap(MAX_CHARS) as usize <= 4096);
    }

    #[test]
    fn output_cap_has_a_floor() {
        assert_eq!(output_cap(10), 512);
        assert_eq!(output_cap(1500), 2 * 501 + 128);
        assert_eq!(output_cap(MAX_CHARS), 2048);
    }

    #[test]
    fn loops_are_seen() {
        assert!(looping(&format!("Bonjour. {}", "la la ".repeat(40))));
        assert!(looping(&format!("Start {}", "The cat sat on the mat and looked around. ".repeat(5))));
        assert!(!looping("A normal answer that does not repeat itself at all, with some ordinary words in it and nothing stuck."));
        assert!(!looping("short"));
        assert!(!looping(&format!("{}\n{}", "x", " ".repeat(200))));
    }

    #[test]
    fn line_ends_are_trimmed() {
        assert_eq!(trim_line_ends("- one  \n- two \n\n- three"), "- one\n- two\n\n- three");
    }

    #[test]
    fn a_model_someone_has_stays_theirs() {
        // The names on people's disks. A changed one would make them download the model again (see CATALOG).
        let names: Vec<_> = CATALOG.iter().flat_map(|m| m.parts().map(|p| (m.id, p.file))).collect();
        assert_eq!(names[..3], [
            ("qwen3-1.7b", "Qwen3-1.7B-Q4_K_M.gguf"),
            ("qwen3.5-0.8b", "Qwen3.5-0.8B-Q4_0.gguf"),
            ("qwen3.5-0.8b", "mmproj-Qwen3.5-0.8B-Q8_0.gguf"),
        ]);
        let dir = std::env::temp_dir().join(format!("snipboard-model-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let m = catalog("qwen3-1.7b").unwrap();
        assert_eq!(m.missing(&dir).len(), 1);
        std::fs::write(dir.join(format!("{}.part", m.file)), b"GGUF half").unwrap();
        assert_eq!(m.missing(&dir).len(), 1, "an unfinished download isn't a model");
        // Another size than the list's, as after a version with a newer file: still used.
        std::fs::write(dir.join(m.file), b"GGUF an earlier file").unwrap();
        assert!(m.missing(&dir).is_empty());
        // Copied to another drive, it's checked against what was read.
        let to = dir.join("copy.gguf");
        copy_checked(0, &dir.join(m.file), &to, &m.parts().next().unwrap(), |_| {}).unwrap();
        assert_eq!(std::fs::read(&to).unwrap(), b"GGUF an earlier file");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn model_titles() {
        assert_eq!(model_title("qwen3-1.7b"), "Qwen3 1.7B");
        assert_eq!(model_title("/home/a/Models/My-Model-Q4.gguf"), "My-Model-Q4");
        assert!(model_file("not-a-model").is_none());
        let home = PathBuf::from(std::env::var_os("HOME").unwrap_or_default());
        assert_eq!(folder_from_input("~").ok(), home.canonicalize().ok());
        assert_eq!(folder_from_input("file:///tmp").ok(), Path::new("/tmp").canonicalize().ok());
        assert!(folder_from_input("relative/path").is_err());
        assert!(folder_from_input("/no/such/folder").is_err());
        assert_eq!(percent_decode("/home/a%20b"), "/home/a b");
        assert_eq!(folder_setting(&models_dir()), None);
        assert_eq!(folder_setting(Path::new("/mnt/models")), Some("/mnt/models".to_string()));
    }
}
