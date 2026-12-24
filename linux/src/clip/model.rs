//! What a clipboard-history entry is, and how copied content is described (kind, preview, search text).
//! Follows the Mac app's ClipModels.swift.
// Some of these are used only by later stages (clipboard panel, snips, text extraction).
#![allow(dead_code)]

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use uuid::Uuid;

pub const TEXT: &str = "text/plain;charset=utf-8";
pub const HTML: &str = "text/html";
pub const PNG: &str = "image/png";
pub const URI_LIST: &str = "text/uri-list";
pub const MOZ_URL: &str = "text/x-moz-url";
pub const RICH_FORMATS: &[&str] = &["text/rtf", "application/rtf", "text/richtext"];

/// What a history entry mainly is (decides its tile: text preview, thumbnail, or file names).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ClipKind {
    Text,
    RichText,
    Image,
    Url,
    Files,
}

impl ClipKind {
    pub fn label(self) -> &'static str {
        match self {
            ClipKind::Text => "Text",
            ClipKind::RichText => "Formatted text",
            ClipKind::Image => "Image",
            ClipKind::Url => "Link",
            ClipKind::Files => "Files",
        }
    }
    pub fn key(self) -> &'static str {
        match self {
            ClipKind::Text => "text",
            ClipKind::RichText => "richText",
            ClipKind::Image => "image",
            ClipKind::Url => "url",
            ClipKind::Files => "files",
        }
    }
}

/// One stored format: its MIME type and the file (inside the entry's folder) holding its bytes.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ClipRep {
    pub format: String,
    pub file: String,
}

/// One clipboard-history entry. The bytes live in files next to the index; this is the metadata.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClipItem {
    pub id: Uuid,
    pub created: DateTime<Utc>,
    pub kind: ClipKind,
    pub pinned: bool,
    /// Short text shown on the tile.
    pub preview: String,
    /// Text searched by the search box (copied text, URL, file names, recognised text). Capped in length.
    pub search_text: String,
    pub reps: Vec<ClipRep>,
    pub content_hash: String,
    /// X11 window class of the app that was active when it was copied.
    pub source_app: Option<String>,
    pub has_plain_text: bool,
    pub has_rich_text: bool,
    pub pixel_width: Option<u32>,
    pub pixel_height: Option<u32>,
    pub file_names: Vec<String>,
    /// SnipBoard's own copies that replace each other (e.g. one editing session in the editor).
    pub tag: Option<String>,
    #[serde(default)]
    pub has_thumbnail: bool,
}

impl ClipItem {
    /// Pasting as plain text changes something (formatting or a link would be dropped).
    pub fn can_paste_as_plain_text(&self) -> bool {
        self.has_plain_text && (self.has_rich_text || self.kind == ClipKind::Url)
    }
    /// The tile's menu offers "Paste as Plain Text" on every text tile, so it's always in the same place.
    pub fn offers_plain_text_paste(&self) -> bool {
        self.has_plain_text && self.kind != ClipKind::Files && self.kind != ClipKind::Image
    }
}

/// One format of copied content.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Entry {
    pub format: String,
    pub data: Vec<u8>,
}

/// Size and preview of an image (made by Qt in the app, faked in tests).
pub struct ImageInfo {
    pub width: u32,
    pub height: u32,
    pub thumb_png: Option<Vec<u8>>,
}

/// Clipboard contents: captured from the X11 clipboard, or built from SnipBoard's own copies.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Snapshot {
    pub entries: Vec<Entry>,
}

pub struct Description {
    pub kind: ClipKind,
    pub preview: String,
    pub search_text: String,
    pub has_plain_text: bool,
    pub has_rich_text: bool,
    pub pixel_size: Option<(u32, u32)>,
    pub file_names: Vec<String>,
    pub thumbnail_png: Option<Vec<u8>>,
}

fn cap(s: &str, n: usize) -> String {
    s.chars().take(n).collect()
}

impl Snapshot {
    pub fn text(s: &str) -> Snapshot {
        Snapshot { entries: vec![Entry { format: TEXT.into(), data: s.as_bytes().to_vec() }] }
    }

    pub fn total_bytes(&self) -> usize {
        self.entries.iter().map(|e| e.data.len()).sum()
    }

    pub fn data(&self, format: &str) -> Option<&[u8]> {
        self.entries.iter().find(|e| e.format == format).map(|e| e.data.as_slice())
    }

    fn string(&self, format: &str) -> Option<String> {
        self.data(format).map(|d| String::from_utf8_lossy(d).into_owned())
    }

    /// Identical content gives the same hash (used to avoid duplicate entries).
    pub fn content_hash(&self) -> String {
        let mut h = Sha256::new();
        for e in &self.entries {
            h.update(format!("{}:{};", e.format, e.data.len()).as_bytes());
            h.update(&e.data);
        }
        h.finalize().iter().map(|b| format!("{b:02x}")).collect()
    }

    /// Local files in a `text/uri-list` (copied in a file manager).
    pub fn file_paths(&self) -> Vec<String> {
        let Some(list) = self.string(URI_LIST) else { return vec![] };
        let uris: Vec<&str> = list.lines().map(str::trim).filter(|l| !l.is_empty() && !l.starts_with('#')).collect();
        if uris.is_empty() || !uris.iter().all(|u| u.starts_with("file://")) {
            return vec![];
        }
        uris.iter()
            .map(|u| {
                let rest = &u["file://".len()..];
                let path = match rest.find('/') {
                    Some(i) => &rest[i..],
                    None => rest,
                };
                percent_decode(path)
            })
            .collect()
    }

    /// A web link offered as a link (Firefox's `text/x-moz-url`, or a non-file `text/uri-list`).
    pub fn url_string(&self) -> Option<String> {
        if let Some(d) = self.data(MOZ_URL) {
            let s = decode_maybe_utf16(d);
            if let Some(first) = s.lines().next().map(str::trim).filter(|l| !l.is_empty()) {
                return Some(first.to_owned());
            }
        }
        let list = self.string(URI_LIST)?;
        let first = list.lines().map(str::trim).find(|l| !l.is_empty() && !l.starts_with('#'))?;
        if first.starts_with("file://") {
            None
        } else {
            Some(first.to_owned())
        }
    }

    /// Plain text: the plain-text format, or text taken from the HTML.
    pub fn plain_text(&self) -> Option<String> {
        if let Some(s) = self.string(TEXT).filter(|s| !s.is_empty()) {
            return Some(s);
        }
        self.string(HTML).map(|h| strip_html(&h))
    }

    pub fn is_rich(&self) -> bool {
        self.data(HTML).is_some() || RICH_FORMATS.iter().any(|f| self.data(f).is_some())
    }

    pub fn describe(&self, image_info: &dyn Fn(&[u8], u32) -> Option<ImageInfo>) -> Description {
        let files = self.file_paths();
        let text = self.plain_text();
        let rich = self.is_rich();
        let url = self.url_string();

        if !files.is_empty() {
            let names: Vec<String> =
                files.iter().map(|p| p.rsplit('/').find(|s| !s.is_empty()).unwrap_or(p).to_owned()).collect();
            return Description {
                kind: ClipKind::Files,
                preview: names.join("\n"),
                search_text: cap(&format!("{} {}", names.join(" "), files.join(" ")), 4000),
                has_plain_text: text.is_some(),
                has_rich_text: false,
                pixel_size: None,
                file_names: names,
                thumbnail_png: None,
            };
        }
        if let Some(img) = self.data(PNG) {
            if text.as_deref().map_or(true, |t| t.trim().is_empty()) {
                let info = image_info(img, 480);
                let size = info.as_ref().map(|i| (i.width, i.height));
                let label = match size {
                    Some((w, h)) => format!("Image {w} × {h}"),
                    None => "Image".to_owned(),
                };
                return Description {
                    kind: ClipKind::Image,
                    search_text: format!("image picture {label}"),
                    preview: label,
                    has_plain_text: false,
                    has_rich_text: false,
                    pixel_size: size,
                    file_names: vec![],
                    thumbnail_png: info.and_then(|i| i.thumb_png),
                };
            }
        }
        let t = text.or_else(|| url.clone()).unwrap_or_default();
        let trimmed = t.trim();
        let looks_like_url = url.is_some()
            || (!trimmed.chars().any(char::is_whitespace)
                && (trimmed.starts_with("http://") || trimmed.starts_with("https://")));
        let kind = if looks_like_url {
            ClipKind::Url
        } else if rich {
            ClipKind::RichText
        } else {
            ClipKind::Text
        };
        let search = match &url {
            Some(u) => format!("{t} {u}"),
            None => t.clone(),
        };
        // A picture inside a tile SnipBoard formatted: shown small beside the text.
        let inside = self.string(HTML).and_then(|h| crate::format::picture_inside(&h)).and_then(|p| image_info(&p, 240));
        Description {
            kind,
            preview: cap(&t, 600),
            search_text: cap(&search, 4000),
            has_plain_text: !t.is_empty(),
            has_rich_text: rich,
            pixel_size: inside.as_ref().map(|i| (i.width, i.height)),
            file_names: vec![],
            thumbnail_png: inside.and_then(|i| i.thumb_png),
        }
    }
}

/// Decodes `%20` and friends in a file URI path.
pub fn percent_decode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%' && i + 2 < b.len() {
            let hex = |c: u8| (c as char).to_digit(16);
            if let (Some(h), Some(l)) = (hex(b[i + 1]), hex(b[i + 2])) {
                out.push((h * 16 + l) as u8);
                i += 3;
                continue;
            }
        }
        out.push(b[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Firefox sends some formats as UTF-16.
fn decode_maybe_utf16(d: &[u8]) -> String {
    if d.len() >= 2 && d.len() % 2 == 0 && d.iter().skip(1).step_by(2).filter(|b| **b == 0).count() * 2 >= d.len() / 2 {
        let units: Vec<u16> = d.chunks_exact(2).map(|c| u16::from_le_bytes([c[0], c[1]])).collect();
        return String::from_utf16_lossy(&units).trim_start_matches('\u{feff}').to_owned();
    }
    String::from_utf8_lossy(d).into_owned()
}

/// Text from HTML: tags become spaces, common entities are decoded, runs of spaces collapse.
pub fn strip_html(s: &str) -> String {
    let mut t = String::with_capacity(s.len());
    let mut in_tag = false;
    for c in s.chars() {
        match c {
            '<' => in_tag = true,
            '>' if in_tag => {
                in_tag = false;
                t.push(' ');
            }
            _ if !in_tag => t.push(c),
            _ => {}
        }
    }
    for (k, v) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
        t = t.replace(k, v);
    }
    let mut out = String::with_capacity(t.len());
    let mut last_space = false;
    for c in t.chars() {
        if c == ' ' || c == '\t' {
            if !last_space {
                out.push(' ');
            }
            last_space = true;
        } else {
            out.push(c);
            last_space = false;
        }
    }
    out.trim().to_owned()
}
