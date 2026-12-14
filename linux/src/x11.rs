//! X11 work that Qt doesn't offer: the global shortcut, remembering the app you were using, switching back to it,
//! sending the paste keystroke (XTest), window geometry, and KWin's blur behind the panel.

use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use x11rb::connection::Connection;
use x11rb::protocol::xproto::{
    Atom, AtomEnum, ChangeWindowAttributesAux, ClientMessageEvent, ConnectionExt, EventMask, GrabMode, InputFocus,
    ModMask, PropMode, Window, KEY_PRESS_EVENT, KEY_RELEASE_EVENT,
};
use x11rb::protocol::xtest::ConnectionExt as _;
use x11rb::protocol::Event;
use x11rb::rust_connection::RustConnection;
use x11rb::wrapper::ConnectionExt as _;

/// The most recent active window that isn't SnipBoard's own: pastes go there.
static LAST_EXTERNAL: AtomicU32 = AtomicU32::new(0);

pub fn last_external_window() -> u32 {
    LAST_EXTERNAL.load(Ordering::Relaxed)
}

struct X {
    c: RustConnection,
    root: Window,
}

fn connect() -> Option<X> {
    let (c, screen) = x11rb::connect(None).ok()?;
    let root = c.setup().roots.get(screen)?.root;
    Some(X { c, root })
}

impl X {
    fn atom(&self, name: &str) -> Atom {
        self.c.intern_atom(false, name.as_bytes()).ok().and_then(|r| r.reply().ok()).map(|r| r.atom).unwrap_or(0)
    }

    fn prop32(&self, win: Window, name: &str, ty: impl Into<Atom>, len: u32) -> Vec<u32> {
        let a = self.atom(name);
        self.c
            .get_property(false, win, a, ty, 0, len)
            .ok()
            .and_then(|r| r.reply().ok())
            .and_then(|r| r.value32().map(|v| v.collect()))
            .unwrap_or_default()
    }

    fn active_window(&self) -> Option<Window> {
        self.prop32(self.root, "_NET_ACTIVE_WINDOW", AtomEnum::WINDOW, 1).first().copied().filter(|w| *w != 0)
    }

    fn window_pid(&self, win: Window) -> Option<u32> {
        self.prop32(win, "_NET_WM_PID", AtomEnum::CARDINAL, 1).first().copied()
    }

    fn window_class(&self, win: Window) -> Option<String> {
        let r = self.c.get_property(false, win, AtomEnum::WM_CLASS, AtomEnum::STRING, 0, 256).ok()?.reply().ok()?;
        let parts: Vec<&[u8]> = r.value.split(|b| *b == 0).filter(|s| !s.is_empty()).collect();
        parts.last().map(|p| String::from_utf8_lossy(p).into_owned())
    }

    fn has_window_manager(&self) -> bool {
        !self.prop32(self.root, "_NET_SUPPORTING_WM_CHECK", AtomEnum::WINDOW, 1).is_empty()
    }

    fn keycode(&self, keysym: u32) -> Option<u8> {
        let setup = self.c.setup();
        let (min, max) = (setup.min_keycode, setup.max_keycode);
        let r = self.c.get_keyboard_mapping(min, max - min + 1).ok()?.reply().ok()?;
        let per = r.keysyms_per_keycode as usize;
        r.keysyms.chunks(per).position(|syms| syms.contains(&keysym)).map(|i| min + i as u8)
    }

    fn remember_if_external(&self, win: Option<Window>) {
        if let Some(w) = win {
            if self.window_pid(w) != Some(std::process::id()) {
                LAST_EXTERNAL.store(w, Ordering::Relaxed);
            }
        }
    }
}

/// Window class (WM_CLASS) of the active window, e.g. "firefox" or "kate". None without a window manager.
pub fn active_window_class() -> Option<String> {
    let x = connect()?;
    let w = x.active_window()?;
    x.window_class(w)
}

/// The window's outer rectangle (with its title bar and borders), in X11 pixels.
pub fn frame_rect(win: u32) -> Option<(i32, i32, u32, u32)> {
    let x = connect()?;
    frame_of(&x, win)
}

/// The watcher's connection: the global shortcuts are grabbed on it, so their key presses arrive in its thread.
static WATCHER: OnceLock<Arc<X>> = OnceLock::new();

struct Grab {
    id: String,
    keycode: u8,
    mask: u16,
}

static GRABS: Mutex<Vec<Grab>> = Mutex::new(Vec::new());

/// Shift, Control, Mod1 (Alt) and Mod4 (the Windows key): the modifiers a shortcut is made of.
const SHORTCUT_MODS: u16 = 1 | 4 | 8 | 64;

/// Caps Lock and Num Lock count as modifiers in X11, so each shortcut is grabbed with and without them.
fn lock_variants() -> [u16; 4] {
    let (lock, num) = (u16::from(ModMask::LOCK), u16::from(ModMask::M2));
    [0, lock, num, lock | num]
}

/// Starts the background thread that watches which window is active and receives the global shortcuts
/// grabbed with `grab`. `on_shortcut` gets the shortcut's id ("clipboard").
pub fn start_watcher(on_shortcut: fn(&str)) -> Result<(), String> {
    let x = Arc::new(connect().ok_or("Can't connect to the X11 display.")?);
    x.remember_if_external(x.active_window());
    let active = x.atom("_NET_ACTIVE_WINDOW");
    let _ = x.c.change_window_attributes(x.root, &ChangeWindowAttributesAux::new().event_mask(EventMask::PROPERTY_CHANGE));
    let _ = x.c.flush();
    let _ = WATCHER.set(x.clone());
    std::thread::Builder::new()
        .name("x11-watcher".into())
        .spawn(move || loop {
            match x.c.wait_for_event() {
                Ok(Event::KeyPress(e)) => {
                    let mods = u16::from(e.state) & SHORTCUT_MODS;
                    let id = GRABS.lock().unwrap().iter().find(|g| g.keycode == e.detail && g.mask == mods).map(|g| g.id.clone());
                    if let Some(id) = id {
                        on_shortcut(&id);
                    }
                }
                Ok(Event::PropertyNotify(e)) if e.atom == active => x.remember_if_external(x.active_window()),
                Ok(_) => {}
                Err(_) => break,
            }
        })
        .map_err(|e| e.to_string())?;
    Ok(())
}

/// Grabs `combo` as the global shortcut `id`, replacing what `id` had. If another app already holds it, the
/// old shortcut is kept and the reason comes back for Settings to show.
pub fn grab(id: &str, combo: &crate::shortcut::Combo) -> Result<(), String> {
    let x = WATCHER.get().ok_or("SnipBoard isn't connected to the X11 display.")?;
    let sym = combo.keysym().ok_or("SnipBoard can't use that key.")?;
    let keycode = x.keycode(sym).ok_or_else(|| format!("The {} key isn't on this keyboard layout.", combo.key))?;
    let mask = combo.x11_mask();
    let mut grabs = GRABS.lock().unwrap();
    if grabs.iter().any(|g| g.id == id && g.keycode == keycode && g.mask == mask) {
        return Ok(());
    }
    if let Some(other) = grabs.iter().find(|g| g.id != id && g.keycode == keycode && g.mask == mask) {
        return Err(format!("Already used for \"{}\".", crate::shortcut::title(&other.id)));
    }
    let mut done = Vec::new();
    for extra in lock_variants() {
        let ok = x
            .c
            .grab_key(false, x.root, ModMask::from(mask | extra), keycode, GrabMode::ASYNC, GrabMode::ASYNC)
            .map(|c| c.check().is_ok())
            .unwrap_or(false);
        if !ok {
            for e in done {
                let _ = x.c.ungrab_key(keycode, x.root, ModMask::from(mask | e));
            }
            let _ = x.c.flush();
            return Err("Another app is already using this shortcut.".into());
        }
        done.push(extra);
    }
    if let Some(i) = grabs.iter().position(|g| g.id == id) {
        let old = grabs.remove(i);
        for extra in lock_variants() {
            let _ = x.c.ungrab_key(old.keycode, x.root, ModMask::from(old.mask | extra));
        }
    }
    grabs.push(Grab { id: id.to_string(), keycode, mask });
    let _ = x.c.flush();
    Ok(())
}

/// Lets go of the global shortcut `id`.
pub fn ungrab(id: &str) {
    let Some(x) = WATCHER.get() else { return };
    let mut grabs = GRABS.lock().unwrap();
    if let Some(i) = grabs.iter().position(|g| g.id == id) {
        let old = grabs.remove(i);
        for extra in lock_variants() {
            let _ = x.c.ungrab_key(old.keycode, x.root, ModMask::from(old.mask | extra));
        }
        let _ = x.c.flush();
    }
}

/// Window classes of the open windows (other than SnipBoard's), for "Apps not recorded" in Settings.
pub fn open_window_classes() -> Vec<String> {
    let Some(x) = connect() else { return Vec::new() };
    let mut out: Vec<String> = Vec::new();
    for w in x.prop32(x.root, "_NET_CLIENT_LIST", AtomEnum::WINDOW, 1024) {
        if x.window_pid(w) == Some(std::process::id()) {
            continue;
        }
        if let Some(c) = x.window_class(w) {
            if !out.iter().any(|o| o.eq_ignore_ascii_case(&c)) {
                out.push(c);
            }
        }
    }
    out
}

/// A window that Window mode can pick: its outer rectangle (title bar and borders included) in X11 pixels.
#[derive(Debug, Clone)]
pub struct Pickable {
    pub x: i32,
    pub y: i32,
    pub w: u32,
    pub h: u32,
    pub title: String,
}

/// The windows on the current desktop that aren't minimised, front to back (Mac: pickableWindows). SnipBoard's
/// own windows, panels and the desktop itself are left out.
pub fn pickable_windows() -> Vec<Pickable> {
    let Some(x) = connect() else { return Vec::new() };
    let current = x.prop32(x.root, "_NET_CURRENT_DESKTOP", AtomEnum::CARDINAL, 1).first().copied();
    let hidden = x.atom("_NET_WM_STATE_HIDDEN");
    let skip_types = [x.atom("_NET_WM_WINDOW_TYPE_DOCK"), x.atom("_NET_WM_WINDOW_TYPE_DESKTOP")];
    let utf8 = x.atom("UTF8_STRING");
    let name = x.atom("_NET_WM_NAME");
    let mut out = Vec::new();
    for w in x.prop32(x.root, "_NET_CLIENT_LIST_STACKING", AtomEnum::WINDOW, 4096).into_iter().rev() {
        if x.window_pid(w) == Some(std::process::id()) {
            continue;
        }
        if x.prop32(w, "_NET_WM_STATE", AtomEnum::ATOM, 32).contains(&hidden) {
            continue;
        }
        if x.prop32(w, "_NET_WM_WINDOW_TYPE", AtomEnum::ATOM, 16).iter().any(|t| skip_types.contains(t)) {
            continue;
        }
        if let (Some(cur), Some(d)) = (current, x.prop32(w, "_NET_WM_DESKTOP", AtomEnum::CARDINAL, 1).first().copied()) {
            if d != cur && d != 0xFFFF_FFFF {
                continue;
            }
        }
        let Some((fx, fy, fw, fh)) = frame_of(&x, w) else { continue };
        if fw <= 40 || fh <= 40 {
            continue;
        }
        let title = x
            .c
            .get_property(false, w, name, utf8, 0, 256)
            .ok()
            .and_then(|r| r.reply().ok())
            .map(|r| String::from_utf8_lossy(&r.value).into_owned())
            .unwrap_or_default();
        out.push(Pickable { x: fx, y: fy, w: fw, h: fh, title });
    }
    out
}

fn frame_of(x: &X, win: u32) -> Option<(i32, i32, u32, u32)> {
    let g = x.c.get_geometry(win).ok()?.reply().ok()?;
    let t = x.c.translate_coordinates(win, x.root, 0, 0).ok()?.reply().ok()?;
    let ext = x.prop32(win, "_NET_FRAME_EXTENTS", AtomEnum::CARDINAL, 4);
    let (l, r, top, b) = if ext.len() == 4 { (ext[0], ext[1], ext[2], ext[3]) } else { (0, 0, 0, 0) };
    Some((t.dst_x as i32 - l as i32, t.dst_y as i32 - top as i32, g.width as u32 + l + r, g.height as u32 + top + b))
}

/// Makes the clipboard panel a window of its own. Qt marks a tool window as belonging to all of the app's windows
/// (WM_TRANSIENT_FOR = the group's leader), so KWin minimizes it together with any of them. KDE's task bar leaves it
/// out either way, because of its window type (utility).
pub fn stand_alone(win: u32) {
    let Some(x) = connect() else { return };
    let _ = x.c.delete_property(win, u32::from(AtomEnum::WM_TRANSIENT_FOR)).map(|c| c.check());
}

/// Makes `win` the active window. KWin always honours requests marked as coming from a pager (source 2).
pub fn activate(win: u32) {
    let Some(x) = connect() else { return };
    if x.has_window_manager() {
        let a = x.atom("_NET_ACTIVE_WINDOW");
        let ev = ClientMessageEvent::new(32, win, a, [2, 0, 0, 0, 0]);
        let _ = x.c.send_event(false, x.root, EventMask::SUBSTRUCTURE_REDIRECT | EventMask::SUBSTRUCTURE_NOTIFY, ev);
    } else {
        let _ = x.c.set_input_focus(InputFocus::PARENT, win, x11rb::CURRENT_TIME);
    }
    let _ = x.c.flush();
}

/// Waits until `win` is the active window (or has the keyboard, without a window manager).
pub fn wait_active(win: u32, timeout: Duration) -> bool {
    let Some(x) = connect() else { return false };
    let wm = x.has_window_manager();
    let start = Instant::now();
    while start.elapsed() < timeout {
        let now = if wm {
            x.active_window()
        } else {
            x.c.get_input_focus().ok().and_then(|r| r.reply().ok()).map(|r| r.focus)
        };
        if now == Some(win) {
            return true;
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    false
}

/// How to paste into an app: most use Ctrl+V; terminals use Ctrl+Shift+V (Ctrl+V means something else there,
/// e.g. "next page" in nano); xterm-style terminals use Shift+Insert.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PasteKeys {
    CtrlV,
    CtrlShiftV,
    ShiftInsert,
}

const TERMINALS: &[&str] = &[
    "konsole", "yakuake", "gnome-terminal", "gnome-terminal-server", "kgx", "kitty", "alacritty", "tilix", "terminator",
    "xfce4-terminal", "qterminal", "lxterminal", "mate-terminal", "foot", "wezterm", "org.wezfurlong.wezterm", "guake",
    "sakura", "terminology", "deepin-terminal", "cool-retro-term", "com.mitchellh.ghostty", "ghostty", "tabby", "warp",
];
const XTERMS: &[&str] = &["xterm", "uxterm", "urxvt", "rxvt", "st", "st-256color"];

pub fn paste_keys_for(window: u32) -> PasteKeys {
    let class = connect().and_then(|x| x.window_class(window)).unwrap_or_default().to_lowercase();
    if TERMINALS.contains(&class.as_str()) {
        PasteKeys::CtrlShiftV
    } else if XTERMS.contains(&class.as_str()) {
        PasteKeys::ShiftInsert
    } else {
        PasteKeys::CtrlV
    }
}

/// Waits (up to `timeout`) until Shift, Ctrl, Alt and Super are all released, so a key still held from
/// Shift+Enter doesn't change the paste keystroke.
pub fn wait_modifiers_released(timeout: Duration) {
    let Some(x) = connect() else { return };
    let Some(map) = x.c.get_modifier_mapping().ok().and_then(|r| r.reply().ok()) else { return };
    let per = map.keycodes_per_modifier() as usize;
    // Shift (0), Control (2), Mod1/Alt (3), Mod4/Super (6).
    let codes: Vec<u8> = [0usize, 2, 3, 6]
        .iter()
        .flat_map(|m| map.keycodes[m * per..(m + 1) * per].iter().copied())
        .filter(|k| *k != 0)
        .collect();
    let start = Instant::now();
    while start.elapsed() < timeout {
        let Some(keys) = x.c.query_keymap().ok().and_then(|r| r.reply().ok()).map(|r| r.keys) else { return };
        if !codes.iter().any(|k| keys[(*k / 8) as usize] & (1 << (*k % 8)) != 0) {
            return;
        }
        std::thread::sleep(Duration::from_millis(15));
    }
}

/// Sends the paste keystroke to whatever window has the keyboard (XTest). False if it couldn't be sent.
pub fn send_paste(keys: PasteKeys) -> bool {
    let Some(x) = connect() else { return false };
    let syms: &[u32] = match keys {
        PasteKeys::CtrlV => &[0xffe3, 0x0076],
        PasteKeys::CtrlShiftV => &[0xffe3, 0xffe1, 0x0076],
        PasteKeys::ShiftInsert => &[0xffe1, 0xff63],
    };
    let codes: Option<Vec<u8>> = syms.iter().map(|s| x.keycode(*s)).collect();
    let Some(codes) = codes else { return false };
    for c in &codes {
        if x.c.xtest_fake_input(KEY_PRESS_EVENT, *c, x11rb::CURRENT_TIME, x.root, 0, 0, 0).is_err() {
            return false;
        }
    }
    for c in codes.iter().rev() {
        let _ = x.c.xtest_fake_input(KEY_RELEASE_EVENT, *c, x11rb::CURRENT_TIME, x.root, 0, 0, 0);
    }
    x.c.sync().is_ok()
}

/// Asks KWin to blur what's behind the panel, in the shape of a rounded rectangle.
pub fn set_blur(win: u32, w: u32, h: u32, radius: u32) {
    let Some(x) = connect() else { return };
    let a = x.atom("_KDE_NET_WM_BLUR_BEHIND_REGION");
    let r = radius.min(w / 2).min(h / 2);
    let mut data: Vec<u32> = vec![0, r, w, h.saturating_sub(2 * r)];
    for row in 0..r {
        let dy = r as f64 - row as f64 - 0.5;
        let inset = (r as f64 - (r as f64 * r as f64 - dy * dy).max(0.0).sqrt()).round() as u32;
        data.extend_from_slice(&[inset, row, w - 2 * inset, 1]);
        data.extend_from_slice(&[inset, h - 1 - row, w - 2 * inset, 1]);
    }
    // Waits for the X server to confirm: sent and then dropped with the connection, the request was sometimes lost.
    let sent = x.c.change_property32(PropMode::REPLACE, win, a, AtomEnum::CARDINAL, &data).map(|c| c.check());
    if std::env::var_os("SNIPBOARD_DEBUG").is_some() {
        let back = x.prop32(win, "_KDE_NET_WM_BLUR_BEHIND_REGION", AtomEnum::CARDINAL, 4);
        eprintln!("blur {win:#x}: atom {a}, sent {sent:?}, read back {back:?}");
    }
    let _ = x.c.flush();
}
