//! Clipboard history on disk: `index.json` (order and metadata) plus one folder per entry holding its bytes.
//! Default location: ~/.local/share/SnipBoard/Clipboard. Nothing expires or is removed unless the person
//! deletes it. Order rule: pinned entries first (in their own order), then the rest.
//! Follows the Mac app's ClipStore.swift.
// Some of these are used only by later stages (clipboard panel, snips, text extraction).
#![allow(dead_code)]

use std::fs;
use std::path::{Path, PathBuf};

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::model::{ClipItem, ClipRep, Entry, ImageInfo, Snapshot};

#[derive(Serialize, Deserialize)]
struct Index {
    version: u32,
    items: Vec<ClipItem>,
}

pub struct ClipStore {
    pub root: PathBuf,
    items: Vec<ClipItem>,
}

impl ClipStore {
    pub fn default_root() -> PathBuf {
        let data = std::env::var_os("XDG_DATA_HOME")
            .map(PathBuf::from)
            .filter(|p| p.is_absolute())
            .unwrap_or_else(|| PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".local/share"));
        data.join("SnipBoard").join("Clipboard")
    }

    pub fn open(root: impl Into<PathBuf>) -> ClipStore {
        let root = root.into();
        let _ = fs::create_dir_all(root.join("items"));
        let mut s = ClipStore { root, items: vec![] };
        s.load();
        s
    }

    pub fn items(&self) -> &[ClipItem] {
        &self.items
    }
    pub fn pinned(&self) -> Vec<&ClipItem> {
        self.items.iter().filter(|i| i.pinned).collect()
    }
    pub fn history(&self) -> Vec<&ClipItem> {
        self.items.iter().filter(|i| !i.pinned).collect()
    }
    pub fn pinned_count(&self) -> usize {
        self.items.iter().filter(|i| i.pinned).count()
    }
    pub fn item(&self, id: Uuid) -> Option<&ClipItem> {
        self.items.iter().find(|i| i.id == id)
    }

    fn index_path(&self) -> PathBuf {
        self.root.join("index.json")
    }
    pub fn folder(&self, id: Uuid) -> PathBuf {
        self.root.join("items").join(id.to_string())
    }
    pub fn thumbnail_path(&self, item: &ClipItem) -> Option<PathBuf> {
        item.has_thumbnail.then(|| self.folder(item.id).join("thumb.png"))
    }

    pub fn load(&mut self) {
        let Ok(d) = fs::read(self.index_path()) else {
            self.items = vec![];
            return;
        };
        match serde_json::from_slice::<Index>(&d) {
            Ok(idx) => {
                let (p, h): (Vec<_>, Vec<_>) = idx.items.into_iter().partition(|i| i.pinned);
                self.items = p.into_iter().chain(h).collect();
            }
            Err(e) => {
                // Never overwrite a history we can't read: keep a copy aside before starting empty.
                let aside = self.root.join(format!("index-unreadable-{}.json", Utc::now().timestamp()));
                let _ = fs::copy(self.index_path(), &aside);
                eprintln!("Clipboard history: index couldn't be read ({e}); a copy was kept at {}", aside.display());
                self.items = vec![];
            }
        }
    }

    fn save(&self) {
        let idx = Index { version: 1, items: self.items.clone() };
        if let Ok(d) = serde_json::to_vec_pretty(&idx) {
            // Atomic replace, so a crash mid-write never leaves a broken index.
            let _ = write_atomic(&self.index_path(), &d);
        }
    }

    // Adding

    /// Adds copied content at the top of ordinary history (below the pins). Identical content already in the
    /// history moves to the top instead of being duplicated; identical pinned content stays where it is.
    /// A `tag` replaces SnipBoard's previous copy with the same tag (one entry per editing session).
    pub fn add(
        &mut self,
        snap: &Snapshot,
        source_app: Option<String>,
        tag: Option<String>,
        date: DateTime<Utc>,
        image_info: &dyn Fn(&[u8], u32) -> Option<ImageInfo>,
    ) -> Option<ClipItem> {
        if snap.entries.is_empty() {
            return None;
        }
        let hash = snap.content_hash();
        if let Some(i) = self.items.iter().position(|it| it.content_hash == hash) {
            if self.items[i].pinned {
                return Some(self.items[i].clone());
            }
            let mut it = self.items.remove(i);
            it.created = date;
            let at = self.pinned_count();
            self.items.insert(at, it.clone());
            self.save();
            return Some(it);
        }
        if let Some(t) = &tag {
            if let Some(old) = self.items.iter().position(|it| it.tag.as_ref() == Some(t) && !it.pinned) {
                let id = self.items[old].id;
                self.remove_files(id);
                self.items.remove(old);
            }
        }
        let desc = snap.describe(image_info);
        let id = Uuid::new_v4();
        let dir = self.folder(id);
        let result = (|| -> std::io::Result<ClipItem> {
            fs::create_dir_all(&dir)?;
            let mut reps = vec![];
            for (i, e) in snap.entries.iter().enumerate() {
                let name = format!("{i}.bin");
                write_atomic(&dir.join(&name), &e.data)?;
                reps.push(ClipRep { format: e.format.clone(), file: name });
            }
            let has_thumb = if let Some(t) = &desc.thumbnail_png {
                write_atomic(&dir.join("thumb.png"), t)?;
                true
            } else {
                false
            };
            Ok(ClipItem {
                id,
                created: date,
                kind: desc.kind,
                pinned: false,
                preview: desc.preview,
                search_text: desc.search_text,
                reps,
                content_hash: hash,
                source_app,
                has_plain_text: desc.has_plain_text,
                has_rich_text: desc.has_rich_text,
                pixel_width: desc.pixel_size.map(|s| s.0),
                pixel_height: desc.pixel_size.map(|s| s.1),
                file_names: desc.file_names,
                tag,
                has_thumbnail: has_thumb,
            })
        })();
        match result {
            Ok(item) => {
                let at = self.pinned_count();
                self.items.insert(at, item.clone());
                self.save();
                Some(item)
            }
            Err(e) => {
                eprintln!("Clipboard history: couldn't store an entry: {e}");
                let _ = fs::remove_dir_all(&dir);
                None
            }
        }
    }

    /// Adds text recognised later (e.g. from an image) to an entry's searchable text.
    pub fn append_search_text(&mut self, text: &str, id: Uuid) {
        if text.is_empty() {
            return;
        }
        if let Some(it) = self.items.iter_mut().find(|i| i.id == id) {
            it.search_text = format!("{} {}", it.search_text, text).chars().take(8000).collect();
            self.save();
        }
    }

    // Pinning and ordering

    /// Pinning moves the entry to the top of the pinned section.
    pub fn pin(&mut self, id: Uuid) {
        let Some(i) = self.items.iter().position(|it| it.id == id && !it.pinned) else { return };
        let mut it = self.items.remove(i);
        it.pinned = true;
        self.items.insert(0, it);
        self.save();
    }

    /// Unpinning moves the entry to the top of ordinary history, just below the pins.
    pub fn unpin(&mut self, id: Uuid) {
        let Some(i) = self.items.iter().position(|it| it.id == id && it.pinned) else { return };
        let mut it = self.items.remove(i);
        it.pinned = false;
        let at = self.pinned_count();
        self.items.insert(at, it);
        self.save();
    }

    pub fn toggle_pin(&mut self, id: Uuid) {
        match self.item(id).map(|i| i.pinned) {
            Some(true) => self.unpin(id),
            Some(false) => self.pin(id),
            None => {}
        }
    }

    /// Moves an unpinned entry to just below the pins. Doesn't pin it.
    pub fn send_to_top(&mut self, id: Uuid) {
        let Some(i) = self.items.iter().position(|it| it.id == id && !it.pinned) else { return };
        let it = self.items.remove(i);
        let at = self.pinned_count();
        self.items.insert(at, it);
        self.save();
    }

    /// Moves an entry to `index` within its own section (pinned or history).
    pub fn move_within_section(&mut self, id: Uuid, index: usize) {
        let Some(it) = self.item(id).cloned() else { return };
        let (mut pinned, mut history): (Vec<ClipItem>, Vec<ClipItem>) =
            self.items.drain(..).partition(|i| i.pinned);
        let section = if it.pinned { &mut pinned } else { &mut history };
        if let Some(from) = section.iter().position(|i| i.id == id) {
            section.remove(from);
            let to = index.min(section.len());
            section.insert(to, it);
        }
        self.items = pinned.into_iter().chain(history).collect();
        self.save();
    }

    // Deleting

    pub fn delete(&mut self, ids: &[Uuid]) {
        if !self.items.iter().any(|i| ids.contains(&i.id)) {
            return;
        }
        for id in ids {
            self.remove_files(*id);
        }
        self.items.retain(|i| !ids.contains(&i.id));
        self.save();
    }

    /// Removes every entry, pinned or not.
    pub fn clear_all(&mut self) {
        let ids: Vec<Uuid> = self.items.iter().map(|i| i.id).collect();
        for id in ids {
            self.remove_files(id);
        }
        self.items.clear();
        self.save();
    }

    fn remove_files(&self, id: Uuid) {
        let _ = fs::remove_dir_all(self.folder(id));
    }

    // Reading

    pub fn snapshot(&self, item: &ClipItem) -> Snapshot {
        let dir = self.folder(item.id);
        Snapshot {
            entries: item
                .reps
                .iter()
                .filter_map(|r| fs::read(dir.join(&r.file)).ok().map(|data| Entry { format: r.format.clone(), data }))
                .collect(),
        }
    }

    pub fn plain_text(&self, item: &ClipItem) -> Option<String> {
        self.snapshot(item).plain_text()
    }

    // Search

    /// Entries whose text, URL, file names or recognised text contain every word of `query`, in display order.
    pub fn search(&self, query: &str) -> Vec<&ClipItem> {
        let words: Vec<String> = query.to_lowercase().split_whitespace().map(str::to_owned).collect();
        self.items
            .iter()
            .filter(|it| {
                if words.is_empty() {
                    return true;
                }
                let hay = format!("{} {} {}", it.preview, it.search_text, it.file_names.join(" ")).to_lowercase();
                words.iter().all(|w| hay.contains(w.as_str()))
            })
            .collect()
    }
}

fn write_atomic(path: &Path, data: &[u8]) -> std::io::Result<()> {
    let tmp = path.with_extension(format!("tmp-{}", std::process::id()));
    fs::write(&tmp, data)?;
    fs::rename(&tmp, path)
}

#[cfg(test)]
mod tests {
    //! The Mac app's clipboard self-test, store part, ported.
    use super::*;
    use crate::clip::model::{ClipKind, HTML, PNG, TEXT, URI_LIST};

    fn temp_root() -> PathBuf {
        let p = std::env::temp_dir().join(format!("snipboard-test-{}", Uuid::new_v4()));
        fs::create_dir_all(&p).unwrap();
        p
    }
    fn fake_image(_: &[u8], _: u32) -> Option<ImageInfo> {
        Some(ImageInfo { width: 40, height: 30, thumb_png: Some(vec![1, 2, 3]) })
    }
    fn add(s: &mut ClipStore, snap: &Snapshot) -> ClipItem {
        s.add(snap, None, None, Utc::now(), &fake_image).unwrap()
    }
    fn snap(entries: &[(&str, &[u8])]) -> Snapshot {
        Snapshot { entries: entries.iter().map(|(f, d)| Entry { format: f.to_string(), data: d.to_vec() }).collect() }
    }
    fn ids(v: &[ClipItem]) -> Vec<Uuid> {
        v.iter().map(|i| i.id).collect()
    }

    #[test]
    fn mac_self_test_store_part() {
        let root = temp_root();
        let mut store = ClipStore::open(&root);

        // Adding and describing
        let t_a = add(&mut store, &Snapshot::text("Alpha note"));
        assert!(store.items().len() == 1 && t_a.kind == ClipKind::Text && t_a.preview == "Alpha note");
        add(&mut store, &Snapshot::text("Alpha note"));
        assert_eq!(store.items().len(), 1, "identical copy isn't duplicated");
        let img = add(&mut store, &snap(&[(PNG, b"png-bytes")]));
        assert!(img.kind == ClipKind::Image && img.pixel_width == Some(40) && img.pixel_height == Some(30));
        assert!(store.thumbnail_path(&img).unwrap().exists(), "image thumbnail stored");
        let file = add(&mut store, &snap(&[(URI_LIST, b"file:///home/user/Report%202026.pdf\r\n")]));
        assert!(file.kind == ClipKind::Files && file.file_names == vec!["Report 2026.pdf".to_string()]);
        let url = add(&mut store, &Snapshot::text("https://example.com/page"));
        assert!(url.kind == ClipKind::Url && url.can_paste_as_plain_text(), "URL recognised");
        let rich = add(&mut store, &snap(&[(TEXT, b"Bold words"), (HTML, b"<b>Bold</b> words")]));
        assert!(rich.kind == ClipKind::RichText && rich.can_paste_as_plain_text());
        assert!(
            t_a.offers_plain_text_paste()
                && rich.offers_plain_text_paste()
                && url.offers_plain_text_paste()
                && !t_a.can_paste_as_plain_text()
                && !img.offers_plain_text_paste()
                && !file.offers_plain_text_paste(),
            "menu offers Paste as Plain Text on every text tile, not images or files"
        );
        assert_eq!(store.snapshot(&rich).entries.len(), 2, "rich text keeps both formats");
        assert_eq!(ids(store.items()), vec![rich.id, url.id, file.id, img.id, t_a.id], "newest first");

        // Pinning and ordering
        store.pin(t_a.id);
        store.pin(img.id);
        assert!(store.items()[..2].iter().map(|i| i.id).eq([img.id, t_a.id]) && store.pinned_count() == 2);
        let fresh = add(&mut store, &Snapshot::text("Fresh copy"));
        assert_eq!(store.items()[2].id, fresh.id, "new copy goes below the pins");
        store.send_to_top(file.id);
        assert!(store.items()[2].id == file.id && !store.item(file.id).unwrap().pinned, "Send to Top");
        store.send_to_top(t_a.id);
        assert!(store.items()[..2].iter().map(|i| i.id).eq([img.id, t_a.id]), "Send to Top ignores pins");
        store.move_within_section(t_a.id, 0);
        assert_eq!(store.pinned().iter().map(|i| i.id).collect::<Vec<_>>(), vec![t_a.id, img.id]);
        store.move_within_section(file.id, 3);
        assert_eq!(
            store.history().iter().map(|i| i.id).collect::<Vec<_>>(),
            vec![fresh.id, rich.id, url.id, file.id],
            "reorder within history"
        );
        store.unpin(img.id);
        assert!(store.items()[1].id == img.id && store.pinned_count() == 1, "unpinning goes to top of history");

        // Identical copy of a pinned entry stays where it is
        let n = store.items().len();
        add(&mut store, &Snapshot::text("Alpha note"));
        assert!(store.items().len() == n && store.items()[0].id == t_a.id && store.items()[0].pinned);
        // Identical copy of an older history entry moves it to the top of history
        add(&mut store, &snap(&[(TEXT, b"Bold words"), (HTML, b"<b>Bold</b> words")]));
        assert_eq!(store.items()[1].id, rich.id);

        // Persistence
        let order = ids(store.items());
        let reopened = ClipStore::open(&root);
        assert_eq!(ids(reopened.items()), order, "order survives a restart");
        assert!(reopened.item(t_a.id).unwrap().pinned, "pins survive a restart");
        assert_eq!(reopened.plain_text(reopened.item(rich.id).unwrap()).as_deref(), Some("Bold words"));

        // Search
        let found = |s: &ClipStore, q: &str| s.search(q).iter().map(|i| i.id).collect::<Vec<_>>();
        assert_eq!(found(&store, "example"), vec![url.id]);
        assert_eq!(found(&store, "report"), vec![file.id]);
        assert!(found(&store, "bold zebra").is_empty(), "search needs every word");
        assert_eq!(ids(store.items()), order, "search leaves the order alone");
        store.append_search_text("Invoice 42", img.id);
        assert_eq!(found(&store, "invoice"), vec![img.id], "recognised text is searchable");

        // Tagged copies replace each other
        store.add(&Snapshot::text("edit one"), None, Some("edit-x".into()), Utc::now(), &fake_image);
        let e2 = store.add(&Snapshot::text("edit two"), None, Some("edit-x".into()), Utc::now(), &fake_image).unwrap();
        let tagged: Vec<Uuid> = store.items().iter().filter(|i| i.tag.as_deref() == Some("edit-x")).map(|i| i.id).collect();
        assert_eq!(tagged, vec![e2.id]);

        // Deleting
        store.delete(&[url.id]);
        assert!(store.item(url.id).is_none() && !store.folder(url.id).exists(), "delete removes entry and files");

        // Clear everything
        store.clear_all();
        let leftovers = fs::read_dir(root.join("items")).unwrap().count();
        assert!(store.items().is_empty() && leftovers == 0 && ClipStore::open(&root).items().is_empty());
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn unreadable_index_is_kept_aside() {
        let root = temp_root();
        fs::write(root.join("index.json"), b"{ not json").unwrap();
        let s = ClipStore::open(&root);
        assert!(s.items().is_empty());
        assert!(fs::read_dir(&root).unwrap().any(|e| e.unwrap().file_name().to_string_lossy().starts_with("index-unreadable-")));
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn describing_linux_formats() {
        let none = |_: &[u8], _: u32| None;
        // Firefox "Copy Link": UTF-16 text/x-moz-url
        let moz: Vec<u8> = "https://debian.org\nDebian".encode_utf16().flat_map(|u| u.to_le_bytes()).collect();
        let d = snap(&[(crate::clip::model::MOZ_URL, &moz), (TEXT, b"https://debian.org")]).describe(&none);
        assert_eq!(d.kind, ClipKind::Url);
        // An image with only an <img> tag as HTML is still an image
        let d = snap(&[(HTML, b"<img src=\"x.png\">"), (PNG, b"png")]).describe(&none);
        assert_eq!(d.kind, ClipKind::Image);
        // HTML-only text is readable
        let d = snap(&[(HTML, b"<p>Hello&nbsp;<b>there</b> &amp; you</p>")]).describe(&none);
        assert!(d.kind == ClipKind::RichText && d.preview == "Hello there & you");
        // Multiple files from a file manager
        let d = snap(&[(URI_LIST, b"file:///a/one.txt\r\nfile:///b/two%C3%A9.png\r\n")]).describe(&none);
        assert_eq!(d.file_names, vec!["one.txt".to_string(), "twoé.png".to_string()]);
    }
}
