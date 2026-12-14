import AppKit

/// Emoji & Symbols from the clipboard panel, without leaving it.
///
/// Apple's picker is opened for a tiny, invisible text field inside the panel (the documented
/// `orderFrontCharacterPalette`), so it appears under the panel's Emoji button and both stay open. Every emoji the
/// picker delivers to that field is passed straight on to the app being pasted into by typing it there (a keyboard
/// event carrying the character, which needs the Accessibility permission), so the clipboard isn't touched. When the
/// picker closes, the keyboard goes back to that app and the panel stays where it is.
final class ClipEmojiRelay {
    /// Called for each piece of text the picker (or typing) delivers.
    var onText: ((String) -> Void)?
    /// Called when emoji mode ends (picker closed, Esc).
    var onEnd: (() -> Void)?

    private let field = RelayTextView(frame: NSRect(x: 0, y: 0, width: 2, height: 18))
    private weak var panel: NSPanel?
    private var watch: Timer?
    /// Window numbers on screen before the picker opened; a new one not belonging to the destination is the picker
    /// (the small popover is drawn in SnipBoard; the expanded Character Viewer is another process).
    private var windowsBefore: Set<Int> = []
    private var pickerSeen = false
    private var missingChecks = 0
    private var excludedPID: pid_t = 0
    private var started = Date()
    private(set) var isActive = false

    init() {
        field.relay = self
        field.isRichText = false
        field.drawsBackground = false
        field.textColor = .clear
        field.insertionPointColor = .clear
        field.alphaValue = 0.01   // effectively invisible, but still a real text field for the input system
        field.isSelectable = true
        field.isEditable = true
    }

    /// Opens the picker under `anchor` (in `host`'s coordinates). `destination` is the app emoji are typed into.
    func begin(in panel: NSPanel, host: NSView, anchor: NSRect, destination: NSRunningApplication?) {
        end(notify: false)
        self.panel = panel
        excludedPID = destination?.processIdentifier ?? 0
        if field.superview !== host { field.removeFromSuperview(); host.addSubview(field) }
        // The picker opens at the text cursor: put the field at the bottom-centre of the Emoji button.
        field.frame = NSRect(x: anchor.midX - 1, y: host.isFlipped ? anchor.maxY - 18 : anchor.minY, width: 2, height: 18)
        field.string = ""
        windowsBefore = Set(Self.onScreenWindows().map(\.number))
        pickerSeen = false
        missingChecks = 0
        started = Date()
        isActive = true
        panel.makeKey()
        panel.makeFirstResponder(field)
        NSApp.orderFrontCharacterPalette(field)
        watch = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.checkPicker() }
    }

    /// Ends emoji mode. The picker is told to close by taking the keyboard away from the field.
    func end(notify: Bool = true) {
        guard isActive else { return }
        isActive = false
        watch?.invalidate(); watch = nil
        if let panel, panel.firstResponder === field { panel.makeFirstResponder(nil) }
        if notify { onEnd?() }
    }

    /// True if a click at `point` (AppKit screen coordinates) landed on the picker.
    func isPickerClick(at point: NSPoint) -> Bool {
        guard isActive else { return false }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let cg = CGPoint(x: point.x, y: mainHeight - point.y)
        // Any picker window under the point counts, whatever else the window list puts above it (it can list
        // invisible helper windows on top).
        let under = Self.onScreenWindows().filter { $0.bounds.contains(cg) }
        let hit = under.contains { isPicker($0) }
        if !hit { DebugLog.write("emoji: click at \(Int(cg.x)),\(Int(cg.y)) not on picker; windows there: " + under.prefix(4).map { "\($0.owner)#\($0.number) L\($0.layer) new:\(!windowsBefore.contains($0.number))" }.joined(separator: ", ")) }
        return hit
    }

    private func isPicker(_ w: WindowInfo) -> Bool {
        !windowsBefore.contains(w.number) && w.pid != excludedPID && w.number != panel?.windowNumber
    }

    private func checkPicker() {
        guard isActive else { return }
        let pickers = Self.onScreenWindows().filter { isPicker($0) && $0.bounds.width > 100 && $0.bounds.height > 100 }
        if !pickers.isEmpty {
            if !pickerSeen {
                DebugLog.write("emoji: picker open: " + pickers.map { "\($0.owner) pid \($0.pid) \(Int($0.bounds.width))x\(Int($0.bounds.height))" }.joined(separator: ", "))
            }
            pickerSeen = true
            missingChecks = 0
        } else if pickerSeen {
            // Switching between the small and expanded picker leaves a short gap: wait for two checks.
            missingChecks += 1
            if missingChecks >= 2 { DebugLog.write("emoji: picker closed"); end() }
        } else if Date().timeIntervalSince(started) > 3 {
            DebugLog.write("emoji: picker never appeared")
            end()
        }
    }

    fileprivate func deliver(_ s: String) {
        guard isActive, !s.isEmpty else { return }
        onText?(s)
    }

    private struct WindowInfo { let number: Int; let pid: pid_t; let owner: String; let layer: Int; let bounds: CGRect }

    private static func onScreenWindows() -> [WindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { w in
            guard let n = w[kCGWindowNumber as String] as? Int, let pid = w[kCGWindowOwnerPID as String] as? Int32,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let wd = b["Width"], let ht = b["Height"] else { return nil }
            if let a = w[kCGWindowAlpha as String] as? CGFloat, a < 0.05 { return nil }
            return WindowInfo(number: n, pid: pid, owner: w[kCGWindowOwnerName as String] as? String ?? "?",
                              layer: w[kCGWindowLayer as String] as? Int ?? 0, bounds: CGRect(x: x, y: y, width: wd, height: ht))
        }
    }

    /// The hidden field: passes on whatever is inserted and keeps nothing.
    private final class RelayTextView: NSTextView {
        weak var relay: ClipEmojiRelay?
        override func insertText(_ string: Any, replacementRange: NSRange) {
            let s = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
            relay?.deliver(s)
            self.string = ""
        }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { relay?.end(); return }   // Esc: back to the clipboard
            super.keyDown(with: event)
        }
    }
}

/// Types text into another app as keyboard input (no clipboard involved). Needs the Accessibility permission.
enum ClipTyper {
    /// Returns false if the events couldn't be created or permission is missing.
    @discardableResult
    static func type(_ text: String, into app: NSRunningApplication?) -> Bool {
        guard ClipPaster.canPostKeystrokes else { return false }
        let src = CGEventSource(stateID: .combinedSessionState)
        // A keyboard event carries at most 20 UTF-16 units; split on character boundaries.
        var chunks: [[UniChar]] = [[]]
        for ch in text {
            let u = Array(String(ch).utf16)
            if chunks[chunks.count - 1].count + u.count > 20 { chunks.append([]) }
            chunks[chunks.count - 1] += u
        }
        for var c in chunks where !c.isEmpty {
            guard let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false) else { return false }
            down.flags = []; up.flags = []
            down.keyboardSetUnicodeString(stringLength: c.count, unicodeString: &c)
            up.keyboardSetUnicodeString(stringLength: c.count, unicodeString: &c)
            if let app, !app.isTerminated { down.postToPid(app.processIdentifier); up.postToPid(app.processIdentifier) }
            else { down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap) }
        }
        return true
    }
}

/// Plain-text diagnostics for testing builds: ~/Library/Logs/SnipBoard/debug.log (the system log hides app text).
enum DebugLog {
    private static let url: URL = {
        let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/SnipBoard", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("debug.log")
    }()
    private static let stamp: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f }()

    static func write(_ line: String) {
        let text = "\(stamp.string(from: Date())) \(line)\n"
        guard let data = text.data(using: .utf8) else { return }
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { try? data.write(to: url) }
    }
}
