import AppKit
import CryptoKit
import ImageIO

/// What a history entry mainly is (decides its tile: text preview, thumbnail, or file names).
enum ClipKind: String, Codable { case text, richText, image, url, files }

/// One stored representation: the pasteboard type and the file (inside the item's folder) holding its bytes.
struct ClipRep: Codable, Equatable {
    var type: String
    var file: String
}

/// One clipboard-history entry. The bytes live in files next to the index; this is the metadata.
struct ClipItem: Codable, Identifiable, Equatable {
    var id: UUID
    var created: Date
    var kind: ClipKind
    var pinned: Bool
    /// Short text shown on the tile.
    var preview: String
    /// Text searched by the search box (copied text, URL, file names, recognised text). Capped in length.
    var searchText: String
    /// Representations per pasteboard item, in the order they were captured.
    var reps: [[ClipRep]]
    var contentHash: String
    /// Bundle id of the app that was in front when it was copied.
    var sourceApp: String?
    var hasPlainText: Bool
    var hasRichText: Bool
    var pixelWidth: Int?
    var pixelHeight: Int?
    var fileNames: [String]
    /// SnipBoard's own copies that replace each other (e.g. one editing session in the editor).
    var tag: String?

    /// Pasting as plain text changes something (formatting or a link would be dropped). The tile's quick
    /// plain-text button appears only then, so it also hints that the tile carries formatting.
    var canPasteAsPlainText: Bool { hasPlainText && (hasRichText || kind == .url) }

    /// The tile's menu offers "Paste as Plain Text": on every text tile, as on Windows, so it's always in the same
    /// place (on an unformatted tile it pastes the same text as Paste).
    var offersPlainTextPaste: Bool { hasPlainText && kind != .files && kind != .image }
}

/// Pasteboard contents: captured from NSPasteboard, or built from SnipBoard's own copies.
struct ClipSnapshot {
    struct Entry {
        var type: NSPasteboard.PasteboardType
        var data: Data
    }
    var items: [[Entry]]

    /// Representations SnipBoard keeps (plain text, rich text, HTML, images, URLs, file references).
    static let supportedTypes: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string, .rtf, .rtfd, .html, .png, .tiff]

    var totalBytes: Int { items.reduce(0) { $0 + $1.reduce(0) { $0 + $1.data.count } } }

    func data(_ type: NSPasteboard.PasteboardType) -> Data? {
        for item in items { if let e = item.first(where: { $0.type == type }) { return e.data } }
        return nil
    }

    func all(_ type: NSPasteboard.PasteboardType) -> [Data] {
        items.compactMap { $0.first(where: { $0.type == type })?.data }
    }

    /// Identical content gives the same hash (used to avoid duplicate entries).
    var contentHash: String {
        var h = SHA256()
        for (i, item) in items.enumerated() {
            for e in item {
                h.update(data: Data("\(i):\(e.type.rawValue):\(e.data.count);".utf8))
                h.update(data: e.data)
            }
        }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Reads the supported representations of every pasteboard item. Nil when there is nothing usable or the
    /// content is larger than `maxBytes`.
    static func capture(from pb: NSPasteboard, maxBytes: Int) -> ClipSnapshot? {
        guard let pitems = pb.pasteboardItems else { return nil }
        var out: [[Entry]] = []
        var total = 0
        for it in pitems {
            let types = it.types
            var entries: [Entry] = []
            for t in supportedTypes where types.contains(t) {
                guard let d = it.data(forType: t), !d.isEmpty else { continue }
                total += d.count
                if total > maxBytes { return nil }
                entries.append(Entry(type: t, data: d))
            }
            if !entries.isEmpty { out.append(entries) }
        }
        return out.isEmpty ? nil : ClipSnapshot(items: out)
    }

    // MARK: Description

    struct Description {
        var kind: ClipKind
        var preview: String
        var searchText: String
        var hasPlainText: Bool
        var hasRichText: Bool
        var pixelSize: (Int, Int)?
        var fileNames: [String]
        var thumbnailPNG: Data?
    }

    var fileURLs: [URL] { all(.fileURL).compactMap { URL(dataRepresentation: $0, relativeTo: nil) } }

    /// Plain text: the plain-text representation, or text taken from the rich text / HTML.
    var plainText: String? {
        if let d = data(.string), let s = String(data: d, encoding: .utf8), !s.isEmpty { return s }
        if let d = data(.rtf), let a = NSAttributedString(rtf: d, documentAttributes: nil) { return a.string }
        if let d = data(.rtfd), let a = NSAttributedString(rtfd: d, documentAttributes: nil) { return a.string }
        if let d = data(.html), let s = String(data: d, encoding: .utf8) { return ClipSnapshot.stripHTML(s) }
        return nil
    }

    func describe() -> Description {
        let files = fileURLs
        let text = plainText
        let rich = data(.rtf) != nil || data(.rtfd) != nil || data(.html) != nil
        let imageData = data(.png) ?? data(.tiff)
        let urlString = data(.URL).flatMap { String(data: $0, encoding: .utf8) }
        func cap(_ s: String, _ n: Int) -> String { s.count > n ? String(s.prefix(n)) : s }

        if !files.isEmpty {
            let names = files.map { $0.lastPathComponent }
            return Description(kind: .files, preview: names.joined(separator: "\n"),
                               searchText: cap(names.joined(separator: " ") + " " + files.map { $0.path }.joined(separator: " "), 4000),
                               hasPlainText: text != nil, hasRichText: false, pixelSize: nil, fileNames: names, thumbnailPNG: nil)
        }
        if let imageData, text == nil || text!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let (size, thumb) = ClipSnapshot.thumbnail(of: imageData, maxPixels: 480)
            let label = size.map { "Image \($0.0) × \($0.1)" } ?? "Image"
            return Description(kind: .image, preview: label, searchText: "image picture " + label, hasPlainText: false,
                               hasRichText: false, pixelSize: size, fileNames: [], thumbnailPNG: thumb)
        }
        // A picture inside rich text (RTFD): shown small on the tile.
        var inside: ((Int, Int)?, Data?) = (nil, nil)
        if let d = data(.rtfd), d.count < 30_000_000, let a = NSAttributedString(rtfd: d, documentAttributes: nil), let pic = ClipSnapshot.firstPicture(in: a) {
            inside = ClipSnapshot.thumbnail(of: pic, maxPixels: 240)
        }
        let t = text ?? urlString ?? ""
        let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
        let looksLikeURL = urlString != nil || (!trimmed.contains(where: { $0.isWhitespace }) && (trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")))
        return Description(kind: looksLikeURL ? .url : (rich ? .richText : .text), preview: cap(t, 600),
                           searchText: cap(t + (urlString.map { " " + $0 } ?? ""), 4000),
                           hasPlainText: !t.isEmpty, hasRichText: rich, pixelSize: inside.1 == nil ? nil : inside.0, fileNames: [], thumbnailPNG: inside.1)
    }

    private static func firstPicture(in a: NSAttributedString) -> Data? {
        var found: Data?
        a.enumerateAttribute(.attachment, in: NSRange(location: 0, length: a.length)) { v, _, stop in
            if let d = (v as? NSTextAttachment)?.fileWrapper?.regularFileContents, CGImageSourceCreateWithData(d as CFData, nil).map({ CGImageSourceGetCount($0) > 0 }) == true { found = d; stop.pointee = true }
        }
        return found
    }

    /// The tile's own formatting, when it was copied as rich text.
    var rich: NSAttributedString? {
        if let d = data(.rtfd), let a = NSAttributedString(rtfd: d, documentAttributes: nil) { return a }
        return data(.rtf).flatMap { NSAttributedString(rtf: $0, documentAttributes: nil) }
    }

    /// Pixel size and a small PNG preview of an image, made with ImageIO (no full decode).
    static func thumbnail(of data: Data, maxPixels: Int) -> ((Int, Int)?, Data?) {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return (nil, nil) }
        var size: (Int, Int)?
        if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int { size = (w, h) }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return (size, nil) }
        return (size, NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
    }

    static func stripHTML(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (k, v) in ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'"] { t = t.replacingOccurrences(of: k, with: v) }
        return t.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The order in which items were checked in Select mode (paste order). Checking appends, unchecking removes,
/// re-checking appends again; Select All numbers the items top to bottom.
struct ClipSelectionOrder: Equatable {
    private(set) var order: [UUID] = []

    mutating func toggle(_ id: UUID) {
        if let i = order.firstIndex(of: id) { order.remove(at: i) } else { order.append(id) }
    }
    /// Adds ids that aren't selected yet, in the given order (Shift-click ranges).
    mutating func add(_ ids: [UUID]) { for id in ids where !order.contains(id) { order.append(id) } }
    func number(of id: UUID) -> Int? { order.firstIndex(of: id).map { $0 + 1 } }
    func contains(_ id: UUID) -> Bool { order.contains(id) }
    mutating func selectAll(_ topToBottom: [UUID]) { order = topToBottom }
    mutating func keepOnly(_ existing: Set<UUID>) { order.removeAll { !existing.contains($0) } }
    mutating func clear() { order = [] }
    var isEmpty: Bool { order.isEmpty }
    var count: Int { order.count }
}
