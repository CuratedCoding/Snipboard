//! Friendly app names for window classes ("org.kde.dolphin" → "Dolphin"), read from the installed desktop
//! entries, for "Apps not recorded" in Settings.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::OnceLock;

fn data_dirs() -> Vec<PathBuf> {
    let home = PathBuf::from(std::env::var_os("HOME").unwrap_or_default());
    let mut v = vec![std::env::var_os("XDG_DATA_HOME").map(PathBuf::from).unwrap_or_else(|| home.join(".local/share"))];
    let sys = std::env::var("XDG_DATA_DIRS").unwrap_or_else(|_| "/usr/local/share:/usr/share".into());
    v.extend(sys.split(':').filter(|s| !s.is_empty()).map(PathBuf::from));
    v.push(home.join(".local/share/flatpak/exports/share"));
    v.push(PathBuf::from("/var/lib/flatpak/exports/share"));
    v
}

/// Lower-case window class or desktop file name → app name. Window classes (StartupWMClass) win over file names.
fn table() -> &'static HashMap<String, String> {
    static T: OnceLock<HashMap<String, String>> = OnceLock::new();
    T.get_or_init(|| {
        let mut by_class = HashMap::new();
        let mut by_file = HashMap::new();
        for dir in data_dirs().iter().rev() {
            let Ok(entries) = std::fs::read_dir(dir.join("applications")) else { continue };
            for e in entries.flatten() {
                let path = e.path();
                if path.extension().and_then(|x| x.to_str()) != Some("desktop") {
                    continue;
                }
                let Ok(text) = std::fs::read_to_string(&path) else { continue };
                let (mut name, mut class, mut in_entry) = (None, None, false);
                for line in text.lines() {
                    let line = line.trim();
                    if line.starts_with('[') {
                        in_entry = line == "[Desktop Entry]";
                    } else if in_entry {
                        if let Some(v) = line.strip_prefix("Name=") {
                            name.get_or_insert_with(|| v.to_string());
                        } else if let Some(v) = line.strip_prefix("StartupWMClass=") {
                            class.get_or_insert_with(|| v.to_lowercase());
                        }
                    }
                }
                let Some(name) = name else { continue };
                if let Some(c) = class {
                    by_class.insert(c, name.clone());
                }
                if let Some(stem) = path.file_stem().and_then(|s| s.to_str()) {
                    let stem = stem.to_lowercase();
                    if let Some(last) = stem.rsplit('.').next() {
                        by_file.entry(last.to_string()).or_insert_with(|| name.clone());
                    }
                    by_file.insert(stem, name);
                }
            }
        }
        by_file.extend(by_class);
        by_file
    })
}

pub fn name(class: &str) -> String {
    let key = class.to_lowercase();
    if let Some(n) = table().get(&key).or_else(|| key.rsplit('.').next().and_then(|l| table().get(l))) {
        return n.clone();
    }
    let mut c = class.chars();
    c.next().map(|f| f.to_uppercase().collect::<String>() + c.as_str()).unwrap_or_default()
}
