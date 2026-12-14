//! "Open SnipBoard when you sign in": a desktop entry in ~/.config/autostart (the freedesktop autostart folder,
//! which KDE Plasma reads at login). SnipBoard then starts hidden, so its shortcut works right away.
//! The entry's presence is the setting: removing it in KDE's own Autostart settings turns it off here too.

use std::path::PathBuf;

const ENTRY: &str = "[Desktop Entry]
Type=Application
Name=SnipBoard
Comment=Clipboard history and snips (starts hidden so its shortcuts work)
Exec=snipboard --background
Icon=snipboard
Terminal=false
X-GNOME-Autostart-enabled=true
X-KDE-autostart-phase=2
";

pub fn path() -> PathBuf {
    let config = std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .unwrap_or_else(|| PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".config"));
    config.join("autostart").join("snipboard.desktop")
}

/// True if SnipBoard starts at login (the entry exists and isn't hidden).
pub fn is_on() -> bool {
    std::fs::read_to_string(path()).map(|s| !s.lines().any(|l| l.trim() == "Hidden=true")).unwrap_or(false)
}

/// Turns starting at login on or off. Returns a message for the person if it couldn't be changed.
pub fn set(on: bool) -> Result<(), String> {
    let p = path();
    if on {
        if let Some(dir) = p.parent() {
            std::fs::create_dir_all(dir).map_err(|e| format!("Couldn't create {}: {e}", dir.display()))?;
        }
        std::fs::write(&p, ENTRY).map_err(|e| format!("Couldn't write {}: {e}", p.display()))
    } else {
        match std::fs::remove_file(&p) {
            Ok(()) => Ok(()),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(e) => Err(format!("Couldn't remove {}: {e}", p.display())),
        }
    }
}

/// On the very first start, SnipBoard sets itself to start at login (as the Mac app registers its login item).
/// Afterwards only the Settings switch (or KDE's Autostart page) changes it.
pub fn first_start() {
    if crate::state::settings().autostart_set_up {
        return;
    }
    if let Err(e) = set(true) {
        eprintln!("SnipBoard: {e}");
    }
    crate::state::update_settings(|s| s.autostart_set_up = true);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn writes_and_removes_the_entry() {
        let dir = std::env::temp_dir().join(format!("snipboard-autostart-{}", std::process::id()));
        std::env::set_var("XDG_CONFIG_HOME", &dir);
        assert!(!is_on());
        set(true).unwrap();
        assert!(is_on());
        let text = std::fs::read_to_string(path()).unwrap();
        assert!(text.contains("Exec=snipboard --background"));
        std::fs::write(path(), format!("{text}Hidden=true\n")).unwrap();
        assert!(!is_on(), "KDE hides an entry with Hidden=true");
        set(false).unwrap();
        assert!(!path().exists());
        set(false).unwrap();
        let _ = std::fs::remove_dir_all(dir);
    }
}
