//! Taking a shortcut over from KDE, and giving it back. KDE's service (kglobalaccel) holds every shortcut of Plasma and
//! its apps: Meta+V opens Klipper's list, and on a new system Meta+Shift+S belongs to Spectacle. SnipBoard only changes
//! one when the person says so in Settings, the same way KDE's own Shortcuts page does.

use serde::{Deserialize, Serialize};

use crate::qt_clipboard::ffi::{self, KdeShortcut};
use crate::shortcut::Combo;

/// A shortcut SnipBoard took: what it was, and whose.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Taken {
    /// "Meta+V"
    pub shortcut: String,
    /// The Qt key KDE had for it.
    pub key: i32,
    pub component: String,
    pub action: String,
    pub component_name: String,
    pub action_name: String,
}

impl Taken {
    fn kde(&self) -> KdeShortcut {
        KdeShortcut {
            found: true,
            component: self.component.clone(),
            action: self.action.clone(),
            component_name: self.component_name.clone(),
            action_name: self.action_name.clone(),
        }
    }

    /// Whose shortcut it is, in words that can start or end a sentence.
    pub fn owner(&self) -> String {
        match (self.component.as_str(), self.action.as_str()) {
            ("plasmashell", "show-on-mouse-pos") => "KDE's own clipboard list".into(),
            ("plasmashell" | "kwin", _) => format!("KDE's \u{201c}{}\u{201d}", self.action_name),
            _ if self.action_name.is_empty() || self.action_name == self.component_name || self.action == "_launch" => self.component_name.clone(),
            _ => format!("{}'s \u{201c}{}\u{201d}", self.component_name, self.action_name),
        }
    }
}

/// The KDE action that has this shortcut now.
pub fn holder(combo: &Combo) -> Option<Taken> {
    combo.qt_keys().into_iter().find_map(|key| {
        let h = ffi::kde_shortcut_holder(key);
        (h.found && !h.component.to_lowercase().contains("snipboard")).then(|| Taken {
            shortcut: combo.text(),
            key,
            component: h.component,
            action: h.action,
            component_name: h.component_name,
            action_name: h.action_name,
        })
    })
}

/// KDE's action loses this shortcut; any others it has stay.
pub fn release(t: &Taken) -> bool {
    let kde = t.kde();
    let keys: Vec<i32> = ffi::kde_action_keys(&kde).into_iter().filter(|k| *k != t.key).collect();
    ffi::kde_set_keys(&kde, &keys) && !ffi::kde_shortcut_holder(t.key).found
}

/// KDE's action gets its shortcut back (first, as before), unless something else has it by now.
pub fn give_back(t: &Taken) -> bool {
    if ffi::kde_shortcut_holder(t.key).found {
        return false;
    }
    let kde = t.kde();
    let mut keys = vec![t.key];
    keys.extend(ffi::kde_action_keys(&kde).into_iter().filter(|k| *k != t.key));
    ffi::kde_set_keys(&kde, &keys)
}
