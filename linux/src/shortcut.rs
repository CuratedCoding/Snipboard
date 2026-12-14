//! Global shortcuts as text ("Meta+Shift+V"), the way Settings shows them ("Meta + Shift + V"), and how X11
//! grabs them (modifier mask + keysym). Every SnipBoard shortcut mirrors Windows with the Windows key (Meta):
//! clipboard Meta+Shift+V (Windows: Win+V, which KDE's Klipper holds), and later snip Meta+Shift+S, text extractor
//! Meta+Shift+T, record Meta+Shift+R.

pub const DEFAULT_CLIPBOARD: &str = "Meta+Shift+V";
pub const DEFAULT_SNIP: &str = "Meta+Shift+S";
pub const DEFAULT_TEXT_EXTRACTOR: &str = "Meta+Shift+T";

/// Every feature with a shortcut. Each can have a second one, whose id ends in "2" ("snip2").
pub const IDS: [&str; 3] = ["clipboard", "snip", "textExtractor"];

/// The feature a shortcut belongs to: "snip" for "snip" and "snip2".
pub fn base(id: &str) -> &str {
    id.strip_suffix('2').unwrap_or(id)
}

/// A feature's second shortcut ("snip2").
pub fn is_second(id: &str) -> bool {
    id.ends_with('2')
}

pub fn known(id: &str) -> bool {
    IDS.contains(&base(id))
}

/// What a shortcut does, as Settings names it (the Mac's ShortcutID titles).
pub fn title(id: &str) -> &'static str {
    match base(id) {
        "clipboard" => "Open clipboard history",
        "snip" => "Open the snipping toolbar",
        "textExtractor" => "Open Text Extractor",
        "record" => "Start a screen recording",
        _ => "another SnipBoard shortcut",
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Combo {
    pub meta: bool,
    pub ctrl: bool,
    pub alt: bool,
    pub shift: bool,
    /// "V", "7", "F5", "Space", "Print", "!", ...
    pub key: String,
}

/// Named keys: (name, Qt key code, X11 keysym).
const NAMED: &[(&str, i32, u32)] = &[
    ("Space", 0x20, 0x20),
    ("Tab", 0x0100_0001, 0xff09),
    ("Backspace", 0x0100_0003, 0xff08),
    ("Return", 0x0100_0004, 0xff0d),
    ("Enter", 0x0100_0005, 0xff8d),
    ("Insert", 0x0100_0006, 0xff63),
    ("Delete", 0x0100_0007, 0xffff),
    ("Pause", 0x0100_0008, 0xff13),
    ("Print", 0x0100_0009, 0xff61),
    ("Home", 0x0100_0010, 0xff50),
    ("End", 0x0100_0011, 0xff57),
    ("Left", 0x0100_0012, 0xff51),
    ("Up", 0x0100_0013, 0xff52),
    ("Right", 0x0100_0014, 0xff53),
    ("Down", 0x0100_0015, 0xff54),
    ("PgUp", 0x0100_0016, 0xff55),
    ("PgDown", 0x0100_0017, 0xff56),
];

/// Qt keys that are only modifiers: pressing one alone means "keep waiting for the rest of the shortcut".
const MODIFIER_KEYS: &[i32] = &[0x0100_0020, 0x0100_0021, 0x0100_0022, 0x0100_0023, 0x0100_0024, 0x0100_0025, 0x0100_0053, 0x0100_0054, 0x0100_1103];

const QT_SHIFT: i32 = 0x0200_0000;
const QT_CTRL: i32 = 0x0400_0000;
const QT_ALT: i32 = 0x0800_0000;
const QT_META: i32 = 0x1000_0000;

/// What a key press in the Settings "Change" box means.
#[derive(Debug, PartialEq, Eq)]
pub enum Recorded {
    /// Only modifiers so far.
    Waiting,
    /// Needs Meta, Ctrl or Alt (Shift alone would block typing that key).
    NeedsModifier,
    /// A key SnipBoard can't grab.
    Unsupported,
    Done(Combo),
}

impl Combo {
    pub fn parse(text: &str) -> Option<Combo> {
        let mut c = Combo { meta: false, ctrl: false, alt: false, shift: false, key: String::new() };
        let parts: Vec<&str> = text.split('+').collect();
        // "Ctrl++" ends in an empty part before the final "+".
        let (mods, key) = if text.ends_with("++") {
            (&parts[..parts.len() - 2], "+")
        } else {
            (&parts[..parts.len() - 1], *parts.last()?)
        };
        for m in mods {
            match m.trim().to_ascii_lowercase().as_str() {
                "meta" | "super" | "win" => c.meta = true,
                "ctrl" | "control" => c.ctrl = true,
                "alt" => c.alt = true,
                "shift" => c.shift = true,
                _ => return None,
            }
        }
        c.key = key.trim().to_string();
        (c.keysym().is_some() && (c.meta || c.ctrl || c.alt)).then_some(c)
    }

    fn mod_names(&self) -> Vec<&'static str> {
        let mut v = Vec::new();
        if self.meta {
            v.push("Meta");
        }
        if self.ctrl {
            v.push("Ctrl");
        }
        if self.alt {
            v.push("Alt");
        }
        if self.shift {
            v.push("Shift");
        }
        v
    }

    /// Saved form: "Meta+Shift+V".
    pub fn text(&self) -> String {
        let mut v: Vec<String> = self.mod_names().iter().map(|s| s.to_string()).collect();
        v.push(self.key.clone());
        v.join("+")
    }

    /// As Settings and menus show it: "Meta + Shift + V".
    pub fn display(&self) -> String {
        let mut v: Vec<String> = self.mod_names().iter().map(|s| s.to_string()).collect();
        v.push(self.key.clone());
        v.join(" + ")
    }

    /// X11 modifier mask: Shift, Control, Mod1 (Alt), Mod4 (the Windows key).
    pub fn x11_mask(&self) -> u16 {
        (if self.shift { 1 } else { 0 })
            | (if self.ctrl { 4 } else { 0 })
            | (if self.alt { 8 } else { 0 })
            | (if self.meta { 64 } else { 0 })
    }

    pub fn keysym(&self) -> Option<u32> {
        if let Some((_, _, sym)) = NAMED.iter().find(|(n, _, _)| n.eq_ignore_ascii_case(&self.key)) {
            return Some(*sym);
        }
        if let Some(n) = self.key.strip_prefix('F').and_then(|n| n.parse::<u32>().ok()) {
            return (1..=24).contains(&n).then(|| 0xffbe + n - 1);
        }
        let mut chars = self.key.chars();
        match (chars.next(), chars.next()) {
            (Some(ch), None) if ch.is_ascii_graphic() => Some(ch.to_ascii_lowercase() as u32),
            _ => None,
        }
    }

    /// This shortcut as KDE keeps it: a Qt key with its modifiers. KDE drops Shift from keys that need it ("Meta+!"),
    /// so those have two forms.
    pub fn qt_keys(&self) -> Vec<i32> {
        let key = if let Some((_, k, _)) = NAMED.iter().find(|(n, _, _)| n.eq_ignore_ascii_case(&self.key)) {
            *k
        } else if let Some(n) = self.key.strip_prefix('F').and_then(|n| n.parse::<i32>().ok()) {
            0x0100_0030 + n - 1
        } else if let Some(c) = self.key.chars().next() {
            c.to_ascii_uppercase() as i32
        } else {
            return Vec::new();
        };
        let mods = (if self.meta { QT_META } else { 0 }) | (if self.ctrl { QT_CTRL } else { 0 }) | (if self.alt { QT_ALT } else { 0 });
        let symbol = (0x21..0x7f).contains(&key) && !(key as u8 as char).is_ascii_alphanumeric();
        let mut v = vec![mods | key | if self.shift { QT_SHIFT } else { 0 }];
        if self.shift && symbol {
            v.push(mods | key);
        }
        v
    }

    /// A key press from QML (Qt key code and modifier flags).
    pub fn from_qt(key: i32, modifiers: i32) -> Recorded {
        if MODIFIER_KEYS.contains(&key) {
            return Recorded::Waiting;
        }
        let name = if let Some((n, _, _)) = NAMED.iter().find(|(_, k, _)| *k == key) {
            n.to_string()
        } else if (0x0100_0030..0x0100_0030 + 24).contains(&key) {
            format!("F{}", key - 0x0100_0030 + 1)
        } else if (0x21..0x7f).contains(&key) {
            (key as u8 as char).to_ascii_uppercase().to_string()
        } else {
            return Recorded::Unsupported;
        };
        let c = Combo {
            meta: modifiers & QT_META != 0,
            ctrl: modifiers & QT_CTRL != 0,
            alt: modifiers & QT_ALT != 0,
            shift: modifiers & QT_SHIFT != 0,
            key: name,
        };
        if !(c.meta || c.ctrl || c.alt) {
            Recorded::NeedsModifier
        } else {
            Recorded::Done(c)
        }
    }
}

/// "Meta+Shift+V" as shown in Settings ("Meta + Shift + V"); the text itself if it doesn't parse.
pub fn display(text: &str) -> String {
    Combo::parse(text).map(|c| c.display()).unwrap_or_else(|| text.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_is_meta_shift_v() {
        let c = Combo::parse(DEFAULT_CLIPBOARD).unwrap();
        assert_eq!(c.display(), "Meta + Shift + V");
        assert_eq!(c.x11_mask(), 64 | 1);
        assert_eq!(c.keysym(), Some(0x76));
        assert_eq!(c.text(), DEFAULT_CLIPBOARD);
    }

    #[test]
    fn parses_and_rejects() {
        assert_eq!(Combo::parse("Ctrl+Alt+F5").unwrap().keysym(), Some(0xffc2));
        assert_eq!(Combo::parse("Meta+Print").unwrap().keysym(), Some(0xff61));
        assert_eq!(Combo::parse("Ctrl++").unwrap().key, "+");
        assert!(Combo::parse("Shift+V").is_none(), "Shift alone would stop you typing a capital V");
        assert!(Combo::parse("V").is_none());
        assert!(Combo::parse("Meta+Shift+Nope").is_none());
        assert!(Combo::parse("Hyper+V").is_none());
    }

    #[test]
    fn matches_kde_keys() {
        let k = |t: &str| Combo::parse(t).unwrap().qt_keys();
        assert_eq!(k("Meta+V"), [268435542]); // what Plasma 6.3 has for its clipboard list
        assert_eq!(k("Meta+Shift+S"), [301989971]);
        assert_eq!(k("Meta+Shift+Print"), [0x1000_0000 | 0x0200_0000 | 0x0100_0009]);
        assert_eq!(k("Ctrl+F4"), [0x0400_0000 | 0x0100_0033]);
        assert_eq!(k("Meta+Shift+!"), [0x1000_0000 | 0x0200_0000 | 0x21, 0x1000_0000 | 0x21]);
    }

    #[test]
    fn records_qt_key_presses() {
        assert_eq!(Combo::from_qt(0x0100_0022, QT_META), Recorded::Waiting);
        assert_eq!(Combo::from_qt(0x42, QT_SHIFT), Recorded::NeedsModifier);
        match Combo::from_qt(0x42, QT_META | QT_SHIFT) {
            Recorded::Done(c) => assert_eq!(c.text(), "Meta+Shift+B"),
            r => panic!("{r:?}"),
        }
        match Combo::from_qt(0x0100_0033, QT_CTRL) {
            Recorded::Done(c) => assert_eq!(c.text(), "Ctrl+F4"),
            r => panic!("{r:?}"),
        }
        assert_eq!(Combo::from_qt(0x0100_00ff, QT_META), Recorded::Unsupported);
    }
}
