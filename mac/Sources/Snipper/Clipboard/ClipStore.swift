import AppKit

extension Notification.Name {
    static let clipboardHistoryChanged = Notification.Name("SnipBoardClipboardHistoryChanged")
}

/// Clipboard history on disk: `index.json` (order and metadata) plus one folder per entry holding its bytes.
/// Default location: ~/Library/Application Support/SnipBoard/Clipboard. Nothing expires or is removed unless
/// the person deletes it. Order rule: pinned entries first (in their own order), then the rest.
final class ClipStore {
    /// Set before first use to keep a test session's history in another folder (`--clipboard-store <dir>`).
    static var rootOverride: URL?
    static let shared = ClipStore(root: rootOverride ?? ClipStore.defaultRoot)

    static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SnipBoard", isDirectory: true).appendingPathComponent("Clipboard", isDirectory: true)
    }

    let root: URL
    private(set) var items: [ClipItem] = []
    private let thumbCache = NSCache<NSUUID, NSImage>()
    private let styledCache = NSCache<NSUUID, NSAttributedString>()
    /// Entries' bytes kept in memory after the panel opens, so a click pastes without reading the disk.
    private let snapshotCache: NSCache<NSUUID, SnapshotBox> = {
        let c = NSCache<NSUUID, SnapshotBox>()
        c.totalCostLimit = 256 * 1024 * 1024
        return c
    }()
    private final class SnapshotBox { let snap: ClipSnapshot; init(_ s: ClipSnapshot) { snap = s } }
    /// Posting can be turned off for bulk work (tests).
    var postsNotifications = true

    var pinned: [ClipItem] { items.filter { $0.pinned } }
    var history: [ClipItem] { items.filter { !$0.pinned } }
    var pinnedCount: Int { items.lazy.filter { $0.pinned }.count }

    private struct Index: Codable {
        var version = 1
        var items: [ClipItem]
    }

    init(root: URL) {
        self.root = root
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("items", isDirectory: true), withIntermediateDirectories: true)
        load()
    }

    private var indexURL: URL { root.appendingPathComponent("index.json") }
    private func folder(_ id: UUID) -> URL { root.appendingPathComponent("items", isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true) }

    func load() {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let d = try? Data(contentsOf: indexURL) else { items = []; return }
        guard let idx = try? dec.decode(Index.self, from: d) else {
            // Never overwrite a history we can't read: keep a copy aside before starting empty.
            let aside = root.appendingPathComponent("index-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: indexURL, to: aside)
            NSLog("Clipboard history: index couldn't be read; a copy was kept at \(aside.path)")
            items = []
            return
        }
        items = idx.items.filter { $0.pinned } + idx.items.filter { !$0.pinned }
    }

    private func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(Index(items: items)) {
            // Atomic replace, so a crash mid-write never leaves a broken index.
            try? d.write(to: indexURL, options: .atomic)
        }
        if postsNotifications { NotificationCenter.default.post(name: .clipboardHistoryChanged, object: self) }
    }

    func item(_ id: UUID) -> ClipItem? { items.first { $0.id == id } }

    // MARK: Adding

    /// Adds copied content at the top of ordinary history (below the pins). Identical content already in the
    /// history moves to the top instead of being duplicated; identical pinned content stays where it is.
    /// A `tag` replaces SnipBoard's previous copy with the same tag (one entry per editing session).
    @discardableResult
    func add(_ snap: ClipSnapshot, sourceApp: String?, tag: String? = nil, date: Date = Date()) -> ClipItem? {
        let hash = snap.contentHash
        if let i = items.firstIndex(where: { $0.contentHash == hash }) {
            if items[i].pinned { return items[i] }
            var it = items.remove(at: i)
            it.created = date
            items.insert(it, at: pinnedCount)
            save()
            return it
        }
        if let tag, let old = items.firstIndex(where: { $0.tag == tag && !$0.pinned }) {
            removeFiles(items[old].id)
            items.remove(at: old)
        }
        let desc = snap.describe()
        let id = UUID()
        let dir = folder(id)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var reps: [[ClipRep]] = []
            for (i, entries) in snap.items.enumerated() {
                var row: [ClipRep] = []
                for (j, e) in entries.enumerated() {
                    let name = "\(i)-\(j).bin"
                    try e.data.write(to: dir.appendingPathComponent(name), options: .atomic)
                    row.append(ClipRep(type: e.type.rawValue, file: name))
                }
                reps.append(row)
            }
            if let t = desc.thumbnailPNG { try t.write(to: dir.appendingPathComponent("thumb.png"), options: .atomic) }
            let item = ClipItem(id: id, created: date, kind: desc.kind, pinned: false, preview: desc.preview, searchText: desc.searchText,
                                reps: reps, contentHash: hash, sourceApp: sourceApp, hasPlainText: desc.hasPlainText,
                                hasRichText: desc.hasRichText, pixelWidth: desc.pixelSize?.0, pixelHeight: desc.pixelSize?.1,
                                fileNames: desc.fileNames, tag: tag)
            items.insert(item, at: pinnedCount)
            save()
            return item
        } catch {
            NSLog("Clipboard history: couldn't store an entry: \(error)")
            try? FileManager.default.removeItem(at: dir)
            return nil
        }
    }

    /// Adds text recognised later (e.g. from an image) to an entry's searchable text.
    func appendSearchText(_ text: String, to id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }), !text.isEmpty else { return }
        items[i].searchText = String((items[i].searchText + " " + text).prefix(8000))
        save()
    }

    // MARK: Pinning and ordering

    /// Pinning moves the entry to the top of the pinned section.
    func pin(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }), !items[i].pinned else { return }
        var it = items.remove(at: i)
        it.pinned = true
        items.insert(it, at: 0)
        save()
    }

    /// Unpinning moves the entry to the top of ordinary history, just below the pins.
    func unpin(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].pinned else { return }
        var it = items.remove(at: i)
        it.pinned = false
        items.insert(it, at: pinnedCount)
        save()
    }

    func togglePin(_ id: UUID) {
        guard let it = item(id) else { return }
        if it.pinned { unpin(id) } else { pin(id) }
    }

    /// Moves an unpinned entry to just below the pins. Doesn't pin it.
    func sendToTop(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }), !items[i].pinned else { return }
        let it = items.remove(at: i)
        items.insert(it, at: pinnedCount)
        save()
    }

    /// Moves an entry to `index` within its own section (pinned or history).
    func move(_ id: UUID, toSectionIndex index: Int) {
        guard let it = item(id) else { return }
        var section = it.pinned ? pinned : history
        guard let from = section.firstIndex(where: { $0.id == id }) else { return }
        section.remove(at: from)
        section.insert(it, at: max(0, min(index, section.count)))
        items = it.pinned ? section + history : pinned + section
        save()
    }

    // MARK: Deleting

    func delete(_ ids: [UUID]) {
        let set = Set(ids)
        guard items.contains(where: { set.contains($0.id) }) else { return }
        for id in set { removeFiles(id) }
        items.removeAll { set.contains($0.id) }
        save()
    }

    /// Removes every entry, pinned or not.
    func clearAll() {
        for it in items { removeFiles(it.id) }
        items = []
        save()
    }

    private func removeFiles(_ id: UUID) {
        thumbCache.removeObject(forKey: id as NSUUID)
        styledCache.removeObject(forKey: id as NSUUID)
        snapshotCache.removeObject(forKey: id as NSUUID)
        try? FileManager.default.removeItem(at: folder(id))
    }

    // MARK: Reading

    func snapshot(of item: ClipItem) -> ClipSnapshot {
        if let c = snapshotCache.object(forKey: item.id as NSUUID) { return c.snap }
        let snap = readSnapshot(item)
        snapshotCache.setObject(SnapshotBox(snap), forKey: item.id as NSUUID, cost: snap.totalBytes)
        return snap
    }

    private func readSnapshot(_ item: ClipItem) -> ClipSnapshot {
        let dir = folder(item.id)
        return ClipSnapshot(items: item.reps.map { row in
            row.compactMap { r in
                (try? Data(contentsOf: dir.appendingPathComponent(r.file))).map { ClipSnapshot.Entry(type: NSPasteboard.PasteboardType(r.type), data: $0) }
            }
        })
    }

    /// Loads the first `count` entries into memory in the background (called when the panel opens).
    func prefetch(_ count: Int = 40) {
        let list = Array(items.prefix(count))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            for it in list where self.snapshotCache.object(forKey: it.id as NSUUID) == nil {
                let snap = self.readSnapshot(it)
                self.snapshotCache.setObject(SnapshotBox(snap), forKey: it.id as NSUUID, cost: snap.totalBytes)
            }
        }
    }

    func plainText(of item: ClipItem) -> String? { snapshot(of: item).plainText }

    /// The start of a tile SnipBoard formatted itself (the AI's writing tools), in its own look. Copies from other apps
    /// stay plain on the tile: their colours are made for their own background.
    func styledText(of item: ClipItem) -> NSAttributedString? {
        guard item.kind == .richText, item.sourceApp == Bundle.main.bundleIdentifier else { return nil }
        if let c = styledCache.object(forKey: item.id as NSUUID) { return c }
        guard let d = snapshot(of: item).data(.rtf), let a = NSAttributedString(rtf: d, documentAttributes: nil) else { return nil }
        let t = NSMutableAttributedString(attributedString: a.length > 1200 ? a.attributedSubstring(from: NSRange(location: 0, length: 1200)) : a)
        func swap(_ pattern: String, _ new: String) {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return }
            for m in re.matches(in: t.string, range: NSRange(location: 0, length: t.length)).reversed() {
                t.replaceCharacters(in: m.range, with: re.replacementString(for: m, in: t.string, offset: 0, template: new))
            }
        }
        swap(#"(?m)^\t(\S+)\t"#, "$1 ")
        swap(#"\t"#, "    ")
        swap(#"^\s+|\s+$|\x{FFFC}"#, "")
        styledCache.setObject(t, forKey: item.id as NSUUID)
        return t
    }

    func thumbnail(of item: ClipItem) -> NSImage? {
        if let c = thumbCache.object(forKey: item.id as NSUUID) { return c }
        guard let img = NSImage(contentsOf: folder(item.id).appendingPathComponent("thumb.png")) else { return nil }
        thumbCache.setObject(img, forKey: item.id as NSUUID)
        return img
    }

    /// Full-size image of an image entry (for the editor).
    func image(of item: ClipItem) -> CGImage? {
        let snap = snapshot(of: item)
        guard let d = snap.data(.png) ?? snap.data(.tiff), let src = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    // MARK: Search

    /// Entries whose text, URL, file names or recognised text contain every word of `query`, in display order.
    func search(_ query: String) -> [ClipItem] {
        let words = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return items }
        return items.filter { it in
            let hay = (it.preview + " " + it.searchText + " " + it.fileNames.joined(separator: " ")).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }
}
