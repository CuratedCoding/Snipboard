import AppKit
import UniformTypeIdentifiers

enum OutputService {
    // MARK: Clipboard

    /// Another app can hold the clipboard for a moment, so a failed write is retried briefly:
    /// up to 5 attempts, a fixed 50 ms apart.
    static let clipboardMaxAttempts = 5
    static let clipboardRetryDelayMsFixed = 50

    static func clipboardRetryDelayMs(attempt: Int) -> Int { clipboardRetryDelayMsFixed }

    /// Runs a clipboard write, retrying briefly when it reports failure.
    static func writeWithRetry(attempt: Int = 0, _ write: @escaping () -> Bool) {
        if write() { return }
        guard attempt + 1 != clipboardMaxAttempts else {
            NSLog("Couldn't copy to the clipboard after \(clipboardMaxAttempts) attempts")
            return
        }
        let delay = clipboardRetryDelayMs(attempt: attempt)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) { writeWithRetry(attempt: attempt + 1, write) }
    }

    /// `historyTag`: copies with the same tag replace each other in clipboard history (one editing session).
    static func copy(image: CGImage, historyTag: String? = nil) {
        let rep = NSBitmapImageRep(cgImage: image)
        let png = rep.representation(using: .png, properties: [:])
        let tiff = rep.tiffRepresentation
        writeWithRetry {
            let pb = NSPasteboard.general
            pb.clearContents()
            let item = NSPasteboardItem()
            if let png { item.setData(png, forType: .png) }
            if let tiff { item.setData(tiff, forType: .tiff) }
            let ok = pb.writeObjects([item])
            // Clipboard history keeps the PNG (the TIFF is only for apps that need it on the clipboard).
            if ok, let png { ClipboardMonitor.shared.adoptOwnWrite(ClipSnapshot(items: [[.init(type: .png, data: png)]]), tag: historyTag) }
            return ok
        }
    }

    static func copy(text: String) {
        writeWithRetry {
            let pb = NSPasteboard.general
            pb.clearContents()
            let ok = pb.setString(text, forType: .string)
            if ok { ClipboardMonitor.shared.adoptOwnWrite(ClipSnapshot(items: [[.init(type: .string, data: Data(text.utf8))]])) }
            return ok
        }
    }

    static func copy(fileURL: URL) {
        writeWithRetry {
            let pb = NSPasteboard.general
            pb.clearContents()
            let ok = pb.writeObjects([fileURL as NSURL])
            if ok { ClipboardMonitor.shared.adoptOwnWrite(ClipSnapshot(items: [[.init(type: .fileURL, data: fileURL.dataRepresentation)]])) }
            return ok
        }
    }

    // MARK: Files

    static func pngData(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// "Screenshot 2026-11-08 184512.png": the prefix, then the date and time, then the extension.
    static func timestampedName(prefix: String, ext: String, date: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%@ %04d-%02d-%02d %02d%02d%02d.%@", prefix, c.year ?? 0, c.month ?? 0, c.day ?? 0,
                      c.hour ?? 0, c.minute ?? 0, c.second ?? 0, ext)
    }

    static func uniqueURL(in folder: URL, name: String) -> URL {
        var url = folder.appendingPathComponent(name)
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        var i = 1
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) (\(i)).\(ext)")
            i += 1
        }
        return url
    }

    /// Auto-save of the unedited screenshot, like "Automatically save original screenshots".
    @discardableResult
    static func autoSave(image: CGImage) -> URL? {
        let folder = AppSettings.shared.screenshotsFolder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = uniqueURL(in: folder, name: timestampedName(prefix: AppSettings.shared.imageFilePrefix, ext: "png"))
            guard let data = pngData(image) else { return nil }
            try data.write(to: url)
            return url
        } catch {
            NSLog("Auto-save failed: \(error)")
            return nil
        }
    }

    static func saveAs(image: CGImage, from window: NSWindow?, completion: ((URL?) -> Void)? = nil) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg, .gif]
        panel.nameFieldStringValue = timestampedName(prefix: AppSettings.shared.imageFilePrefix, ext: "png")
        panel.directoryURL = AppSettings.shared.screenshotsFolder
        let finish: (NSApplication.ModalResponse) -> Void = { resp in
            guard resp == .OK, let url = panel.url else { completion?(nil); return }
            let rep = NSBitmapImageRep(cgImage: image)
            let type: NSBitmapImageRep.FileType
            switch url.pathExtension.lowercased() {
            case "jpg", "jpeg": type = .jpeg
            case "gif": type = .gif
            default: type = .png
            }
            if let data = rep.representation(using: type, properties: [:]) { try? data.write(to: url) }
            completion?(url)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }

    /// Adds the optional border from settings ("Add border to each screenshot").
    static func applyBorderIfNeeded(_ image: CGImage) -> CGImage {
        let s = AppSettings.shared
        guard s.addBorder else { return image }
        let t = max(1, Int(s.borderThickness.rounded()))
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setStrokeColor(s.borderColor.cgColor)
        ctx.setLineWidth(CGFloat(t))
        ctx.stroke(CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: CGFloat(t) / 2, dy: CGFloat(t) / 2))
        return ctx.makeImage() ?? image
    }
}
