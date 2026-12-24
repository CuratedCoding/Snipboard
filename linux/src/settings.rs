//! Saved settings (a small JSON file), changed in the Settings window and the clipboard panel.
//! Location: $XDG_CONFIG_HOME/SnipBoard/settings.json, or `<store>/settings.json` with `--clipboard-store`.

use std::path::PathBuf;

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};

/// Tile counts offered for the panel's height ("Automatic" is 0), as on the Mac.
pub const TILE_CHOICES: &[u32] = &[0, 3, 5, 8, 10, 15, 20];
pub const AUTOMATIC_TILES: u32 = 5;
/// A stretched panel keeps its height for 2 hours.
pub const STRETCH_HOLD_SECONDS: i64 = 2 * 60 * 60;
pub const PANEL_WIDTH: f64 = 360.0;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(default, rename_all = "camelCase")]
pub struct Settings {
    /// 0 = automatic (5 tiles, or the stretched height for 2 hours).
    pub clipboard_tiles_shown: u32,
    pub clipboard_stretch_height: Option<f64>,
    pub clipboard_stretched_at: Option<DateTime<Utc>>,
    pub clipboard_confirm_clear: bool,
    /// "system", "light" or "dark".
    pub theme: String,
    /// Record new copies (turning it off keeps the saved history).
    pub clipboard_enabled: bool,
    /// Window classes (WM_CLASS, compared without case) whose copies are never recorded.
    pub clipboard_excluded_apps: Vec<String>,
    /// The clipboard panel's global shortcut, e.g. "Meta+Shift+V" (see `shortcut.rs`).
    pub clipboard_shortcut: String,
    /// A second shortcut for the same thing ("" = none), here and for the two below.
    pub clipboard_shortcut2: String,
    /// Shortcuts taken over from KDE, so they can be given back.
    pub kde_shortcuts_taken: Vec<crate::kde::Taken>,
    /// Set once the login autostart entry has been created on first start, so turning it off sticks.
    pub autostart_set_up: bool,

    // ---- Snipping (Mac: AppSettings) ----
    /// The snipping toolbar's global shortcut, "Meta+Shift+S" (Windows: Win+Shift+S).
    pub snip_shortcut: String,
    pub snip_shortcut2: String,
    /// "rectangle", "window", "fullscreen" or "freeform".
    pub snip_mode: String,
    /// Seconds the main window's New button waits: 0, 3, 5 or 10.
    pub snip_delay: u32,
    /// "Automatically copy changes": edits in the editor go to the clipboard.
    pub auto_copy_screenshots: bool,
    /// "Automatically save original screenshots" into `screenshots_folder`.
    pub auto_save_screenshots: bool,
    /// Empty = the Pictures folder's "Screenshots" (normally ~/Pictures/Screenshots).
    pub screenshots_folder: String,
    pub ask_to_save_screenshots: bool,
    /// "Multiple windows": new snips open in a new editor window.
    pub multiple_windows: bool,
    pub add_border: bool,
    pub border_thickness: u32,
    /// "#RRGGBB".
    pub border_color: String,
    /// The snipping toolbar opens on the screen with the mouse (else the primary screen).
    pub toolbar_on_mouse_display: bool,
    /// After a shortcut snip: copy and save, then nothing else (no notification, no editor).
    pub snip_then_close: bool,
    /// Saved file names: "<prefix> 2026-12-07 101530.png".
    pub image_file_prefix: String,

    // ---- Text extractor (Mac: AppSettings, PowerToys Text Extractor) ----
    /// Text Extractor's global shortcut, "Meta+Shift+T" (Windows: Win+Shift+T).
    pub text_extractor_shortcut: String,
    pub text_extractor_shortcut2: String,
    /// "Language correction": Tesseract's dictionaries are used (off for code, commands and paths).
    pub ocr_language_correction: bool,
    /// "Technical text": keeps spacing and indentation, no dictionary.
    pub ocr_technical_text: bool,
    /// "auto" or a Tesseract language code ("eng", "deu", …).
    pub ocr_language: String,
    /// Text Extractor joins everything into one line.
    pub extractor_single_line: bool,
    /// Text Extractor separates columns with tabs.
    pub extractor_table: bool,

    // ---- AI (Mac: clipboardShowIntelligence) ----
    /// The AI button is in the clipboard panel's top row. The models themselves live in ai.json.
    pub clipboard_show_ai: bool,
}

pub const SNIP_MODES: &[&str] = &["rectangle", "window", "fullscreen", "freeform"];
pub const SNIP_DELAYS: &[u32] = &[0, 3, 5, 10];
pub const BORDER_THICKNESSES: &[u32] = &[1, 2, 4, 8];

impl Default for Settings {
    fn default() -> Self {
        Settings {
            clipboard_tiles_shown: 0,
            clipboard_stretch_height: None,
            clipboard_stretched_at: None,
            clipboard_confirm_clear: true,
            theme: "system".into(),
            clipboard_enabled: true,
            clipboard_excluded_apps: Vec::new(),
            clipboard_shortcut: crate::shortcut::DEFAULT_CLIPBOARD.into(),
            clipboard_shortcut2: String::new(),
            kde_shortcuts_taken: Vec::new(),
            autostart_set_up: false,
            snip_shortcut: crate::shortcut::DEFAULT_SNIP.into(),
            snip_shortcut2: String::new(),
            snip_mode: "rectangle".into(),
            snip_delay: 0,
            auto_copy_screenshots: true,
            auto_save_screenshots: true,
            screenshots_folder: String::new(),
            ask_to_save_screenshots: false,
            multiple_windows: false,
            add_border: false,
            border_thickness: 1,
            border_color: "#000000".into(),
            toolbar_on_mouse_display: true,
            snip_then_close: false,
            image_file_prefix: "Screenshot".into(),
            text_extractor_shortcut: crate::shortcut::DEFAULT_TEXT_EXTRACTOR.into(),
            text_extractor_shortcut2: String::new(),
            ocr_language_correction: true,
            ocr_technical_text: false,
            ocr_language: "auto".into(),
            extractor_single_line: false,
            extractor_table: false,
            clipboard_show_ai: true,
        }
    }
}

/// "#RRGGBB".
pub fn valid_color(c: &str) -> bool {
    c.len() == 7 && c.starts_with('#') && c[1..].chars().all(|ch| ch.is_ascii_hexdigit())
}

/// The Pictures folder (XDG_PICTURES_DIR from user-dirs.dirs, as KDE and Dolphin use it), else ~/Pictures.
pub fn pictures_dir() -> PathBuf {
    let home = PathBuf::from(std::env::var_os("HOME").unwrap_or_default());
    let config = std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .unwrap_or_else(|| home.join(".config"));
    if let Ok(text) = std::fs::read_to_string(config.join("user-dirs.dirs")) {
        if let Some(p) = parse_user_dir(&text, "XDG_PICTURES_DIR", &home) {
            return p;
        }
    }
    home.join("Pictures")
}

fn parse_user_dir(text: &str, key: &str, home: &std::path::Path) -> Option<PathBuf> {
    for line in text.lines() {
        let line = line.trim();
        let Some(rest) = line.strip_prefix(key).and_then(|r| r.trim_start().strip_prefix('=')) else { continue };
        let v = rest.trim().trim_matches('"');
        let p = if let Some(r) = v.strip_prefix("$HOME") { home.join(r.trim_start_matches('/')) } else { PathBuf::from(v) };
        if p.is_absolute() && p != home {
            return Some(p);
        }
    }
    None
}

/// Panel height that shows `n` tiles of the smallest height (Mac: ClipPanelPositioner.height(forTiles:)).
pub fn height_for_tiles(n: u32) -> f64 {
    let chrome = 14.0 + 40.0 + 34.0 + 10.0;
    chrome + n.max(1) as f64 * (72.0 + 6.0) + 8.0
}

impl Settings {
    pub fn path(store_override: Option<&std::path::Path>) -> PathBuf {
        if let Some(s) = store_override {
            return s.join("settings.json");
        }
        let config = std::env::var_os("XDG_CONFIG_HOME")
            .map(PathBuf::from)
            .filter(|p| p.is_absolute())
            .unwrap_or_else(|| PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".config"));
        config.join("SnipBoard").join("settings.json")
    }

    /// The saved shortcut `id` ("snip", or "snip2" for the second one, "" if there is none).
    pub fn shortcut(&self, id: &str) -> &str {
        match id {
            "snip" => &self.snip_shortcut,
            "snip2" => &self.snip_shortcut2,
            "textExtractor" => &self.text_extractor_shortcut,
            "textExtractor2" => &self.text_extractor_shortcut2,
            "clipboard2" => &self.clipboard_shortcut2,
            _ => &self.clipboard_shortcut,
        }
    }

    pub fn shortcut_mut(&mut self, id: &str) -> &mut String {
        match id {
            "snip" => &mut self.snip_shortcut,
            "snip2" => &mut self.snip_shortcut2,
            "textExtractor" => &mut self.text_extractor_shortcut,
            "textExtractor2" => &mut self.text_extractor_shortcut2,
            "clipboard2" => &mut self.clipboard_shortcut2,
            _ => &mut self.clipboard_shortcut,
        }
    }

    pub fn load(path: &std::path::Path) -> Settings {
        let mut s: Settings = read_json(path).unwrap_or_default();
        if !TILE_CHOICES.contains(&s.clipboard_tiles_shown) {
            s.clipboard_tiles_shown = 0;
        }
        if crate::shortcut::Combo::parse(&s.clipboard_shortcut).is_none() {
            s.clipboard_shortcut = crate::shortcut::DEFAULT_CLIPBOARD.into();
        }
        if !["system", "light", "dark"].contains(&s.theme.as_str()) {
            s.theme = "system".into();
        }
        if crate::shortcut::Combo::parse(&s.snip_shortcut).is_none() {
            s.snip_shortcut = crate::shortcut::DEFAULT_SNIP.into();
        }
        if !SNIP_MODES.contains(&s.snip_mode.as_str()) {
            s.snip_mode = "rectangle".into();
        }
        if !SNIP_DELAYS.contains(&s.snip_delay) {
            s.snip_delay = 0;
        }
        if !BORDER_THICKNESSES.contains(&s.border_thickness) {
            s.border_thickness = 1;
        }
        if !valid_color(&s.border_color) {
            s.border_color = "#000000".into();
        }
        if s.image_file_prefix.trim().is_empty() || s.image_file_prefix.contains('/') {
            s.image_file_prefix = "Screenshot".into();
        }
        if crate::shortcut::Combo::parse(&s.text_extractor_shortcut).is_none() {
            s.text_extractor_shortcut = crate::shortcut::DEFAULT_TEXT_EXTRACTOR.into();
        }
        for second in [&mut s.clipboard_shortcut2, &mut s.snip_shortcut2, &mut s.text_extractor_shortcut2] {
            if crate::shortcut::Combo::parse(second).is_none() {
                second.clear();
            }
        }
        if !valid_ocr_language(&s.ocr_language) {
            s.ocr_language = "auto".into();
        }
        if s.ocr_technical_text {
            s.ocr_language_correction = false;
        }
        if s.extractor_table {
            s.extractor_single_line = false;
        }
        s
    }

    /// Where screenshots are saved: the chosen folder, or "Screenshots" in the Pictures folder.
    pub fn screenshots_dir(&self) -> PathBuf {
        if !self.screenshots_folder.is_empty() {
            return PathBuf::from(&self.screenshots_folder);
        }
        pictures_dir().join("Screenshots")
    }

    /// True if copies made in this app (window class) aren't recorded.
    pub fn is_excluded(&self, app: Option<&str>) -> bool {
        app.is_some_and(|a| self.clipboard_excluded_apps.iter().any(|e| e.eq_ignore_ascii_case(a)))
    }

    pub fn save(&self, path: &std::path::Path) {
        if let Some(dir) = path.parent() {
            let _ = std::fs::create_dir_all(dir);
        }
        if let Ok(d) = serde_json::to_vec_pretty(self) {
            let tmp = path.with_extension("tmp");
            if std::fs::write(&tmp, d).is_ok() {
                let _ = std::fs::rename(tmp, path);
            }
        }
    }

    /// Panel height when it opens (the screen limits it further). Automatic: 5 tiles, or the height the person
    /// stretched it to within the last 2 hours. A fixed number always wins.
    pub fn preferred_height(&self, now: DateTime<Utc>) -> f64 {
        if self.clipboard_tiles_shown > 0 {
            return height_for_tiles(self.clipboard_tiles_shown);
        }
        if let (Some(h), Some(at)) = (self.clipboard_stretch_height, self.clipboard_stretched_at) {
            let age = (now - at).num_seconds();
            if (0..STRETCH_HOLD_SECONDS).contains(&age) {
                return h.max(height_for_tiles(1));
            }
        }
        height_for_tiles(AUTOMATIC_TILES)
    }
}

/// Reads a settings file. One that can't be read is never lost: a copy is kept beside it before the next save writes
/// a fresh one.
pub fn read_json<T: serde::de::DeserializeOwned>(path: &std::path::Path) -> Option<T> {
    let d = std::fs::read(path).ok()?;
    match serde_json::from_slice(&d) {
        Ok(v) => Some(v),
        Err(e) => {
            let name = path.file_stem().unwrap_or_default().to_string_lossy();
            let aside = path.with_file_name(format!("{name}-unreadable-{}.json", Utc::now().timestamp()));
            let _ = std::fs::copy(path, &aside);
            eprintln!("Settings: {} couldn't be read ({e}); a copy was kept at {}", path.display(), aside.display());
            None
        }
    }
}

/// A Tesseract language code ("eng", "chi_sim") or "auto"; it is passed to the tesseract program, so nothing else.
pub fn valid_ocr_language(l: &str) -> bool {
    !l.is_empty() && l.len() <= 32 && l.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '+')
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::Duration;

    #[test]
    fn panel_height_rules_from_the_mac() {
        let now = Utc::now();
        let five = height_for_tiles(5);
        let mut s = Settings::default();
        assert_eq!(s.preferred_height(now), five, "opens at 5 tiles by default");
        s.clipboard_stretch_height = Some(700.0);
        s.clipboard_stretched_at = Some(now - Duration::minutes(90));
        assert_eq!(s.preferred_height(now), 700.0, "a stretched size is kept within 2 hours");
        s.clipboard_stretched_at = Some(now - Duration::minutes(121));
        assert_eq!(s.preferred_height(now), five, "a stretched size reverts to 5 tiles after 2 hours");
        s.clipboard_stretched_at = Some(now - Duration::minutes(10));
        s.clipboard_tiles_shown = 8;
        assert_eq!(s.preferred_height(now), height_for_tiles(8), "a fixed tile count overrides the stretched size");
    }

    #[test]
    fn excluded_apps_ignore_case_and_old_files_get_defaults() {
        let mut s = Settings::default();
        assert!(s.clipboard_enabled && s.clipboard_shortcut == "Meta+Shift+V");
        s.clipboard_excluded_apps = vec!["KeePassXC".into()];
        assert!(s.is_excluded(Some("keepassxc")));
        assert!(!s.is_excluded(Some("kate")) && !s.is_excluded(None));
        let dir = std::env::temp_dir().join(format!("snipboard-settings-{}", std::process::id()));
        let path = dir.join("settings.json");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(
            &path,
            br#"{"clipboardConfirmClear": false, "clipboardShortcut": "nonsense", "snipShortcut2": "junk", "textExtractorShortcut2": "Meta+Shift+X"}"#,
        )
        .unwrap();
        let old = Settings::load(&path);
        assert!(!old.clipboard_confirm_clear && old.clipboard_enabled && old.clipboard_shortcut == "Meta+Shift+V");
        assert_eq!((old.shortcut("clipboard2"), old.shortcut("snip2"), old.shortcut("textExtractor2")), ("", "", "Meta+Shift+X"));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn settings_that_cant_be_read_are_kept_aside() {
        let dir = std::env::temp_dir().join(format!("snipboard-unreadable-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        for name in ["settings", "ai"] {
            let path = dir.join(format!("{name}.json"));
            std::fs::write(&path, "{\"profiles\": 5, \"theme\": [").unwrap();
            if name == "ai" { crate::ai::AiConfig::load(&path).save(&path) } else { Settings::load(&path).save(&path) }
            let kept = std::fs::read_dir(&dir).unwrap().flatten().find(|f| f.file_name().to_string_lossy().starts_with(&format!("{name}-unreadable-")));
            assert_eq!(std::fs::read_to_string(kept.unwrap().path()).unwrap(), "{\"profiles\": 5, \"theme\": [");
        }
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn snipping_defaults_and_pictures_folder() {
        let s = Settings::default();
        assert_eq!(s.snip_shortcut, "Meta+Shift+S");
        assert!(s.auto_copy_screenshots && s.auto_save_screenshots && !s.add_border && s.snip_mode == "rectangle");
        let home = std::path::Path::new("/home/pat");
        let dirs = "# comment\nXDG_DESKTOP_DIR=\"$HOME/Desktop\"\nXDG_PICTURES_DIR=\"$HOME/Bilder\"\n";
        assert_eq!(parse_user_dir(dirs, "XDG_PICTURES_DIR", home), Some(home.join("Bilder")));
        assert_eq!(parse_user_dir("XDG_PICTURES_DIR=\"$HOME/\"", "XDG_PICTURES_DIR", home), None);
        assert!(valid_color("#E81123") && !valid_color("red"));
        let mut t = Settings::default();
        t.screenshots_folder = "/tmp/shots".into();
        assert_eq!(t.screenshots_dir(), PathBuf::from("/tmp/shots"));
    }
}
