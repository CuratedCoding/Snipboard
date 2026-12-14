import AppKit

/// Apple's Writing Tools (Write with Siri) straight from the clipboard, without SnipBoard's Writing Tools window.
///
/// The selected tile turns into an editable text box in place, inside the clipboard (so it moves with it), its text
/// is selected and Apple's panel opens beside it (the documented `showWritingTools`). Apple's rewrite plays out in the
/// tile. When Writing Tools finishes, changed text is handed back (it becomes a new tile at the top) and the tile goes
/// back to normal; the original item is untouched.
final class ClipSiriRelay: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
    /// The rewritten text, when it differs from the original.
    var onResult: ((String) -> Void)?
    /// Called when the session ends (finished, cancelled or never started).
    var onEnd: (() -> Void)?

    /// How Apple's Writing Tools is asked to work. `limited` (the default) shows Apple's result in its own panel with
    /// Replace and Copy; `complete` rewrites the tile in place. Switch for testing with
    /// `defaults write io.github.curatedcoding.snipboard siriWritingToolsBehavior complete` (or `limited`).
    static let behaviorKey = "siriWritingToolsBehavior"

    private let box = NSView()
    private let textView = ClipSiriTextView(frame: .zero)
    private weak var panel: NSPanel?
    private var original = ""
    private var watch: Timer?
    private var started = Date()
    private var toolsSeen = false
    private var presentCount = 0
    private var activated = false
    /// When Apple's panel was last seen gone, and when the text last changed (Writing Tools at work).
    private var missingSince: Date?
    private var lastChange: Date?
    private var windowsBefore: Set<Int> = []
    private(set) var isActive = false
    private var mainObserver: Any?
    /// SnipBoard's own windows (the main window) hidden for the session, put back afterwards.
    private var hiddenWindows: [NSWindow] = []
    /// When the last session ended.
    private(set) var endedAt: Date?
    /// Diagnostics: the last state line written (only changes are logged), observers for focus changes, the
    /// pasteboard count at the start (Apple's Copy button changes it), and SnipBoard's own windows at the start
    /// (Apple's panel is drawn in a window inside SnipBoard's process).
    private var lastState = ""
    private var observers: [(NotificationCenter, Any)] = []
    private var pasteboardCount = 0
    private var pasteboardChanged: Date?
    private var ownWindowsBefore: Set<ObjectIdentifier> = []
    private var logEdits = false

    static var isAvailable: Bool { ClipNative.writingToolsAvailable }

    override init() {
        super.init()
        box.wantsLayer = true
        box.layer?.cornerRadius = 6
        box.layer?.borderWidth = 2
        box.layer?.masksToBounds = true
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.autoresizingMask = [.width, .height]
        textView.isRichText = false
        textView.drawsBackground = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.font = Fluent.font(13.5)
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        if #available(macOS 15.0, *) {
            textView.allowedWritingToolsResultOptions = [.plainText]
        }
        textView.delegate = self
        textView.textStorage?.delegate = self
        textView.log = { [weak self] line in
            guard let self, self.isActive else { return }
            self.log(line)
        }
        scroll.documentView = textView
        box.addSubview(scroll)
    }

    /// Opens Writing Tools for `text`, turning the tile at `anchor` (in `host`'s coordinates) into a text box.
    func begin(text: String, in panel: NSPanel, host: NSView, anchor: NSRect) {
        end(notify: false)
        guard #available(macOS 15.2, *), Self.isAvailable, !text.isEmpty else { return }
        self.panel = panel
        original = text
        // In place of the tile, at least tall enough for a few lines.
        var r = anchor
        let h = min(max(r.height, 110), 240, host.bounds.height)
        if !host.isFlipped { r.origin.y = r.maxY - h }
        r.size.height = h
        box.frame = r
        box.subviews.first?.frame = box.bounds
        let dark = panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        box.layer?.backgroundColor = (dark ? NSColor(white: 0.17, alpha: 1) : NSColor.white).cgColor
        box.layer?.borderColor = NSColor.controlAccentColor.cgColor
        textView.textColor = dark ? .white : .black
        textView.requestorsSeen = []
        logEdits = false
        textView.string = text
        textView.scrollToBeginningOfDocument(nil)
        host.addSubview(box)
        windowsBefore = Set(ClipWindowList.onScreen().map(\.number))
        ownWindowsBefore = Set(NSApp.windows.map(ObjectIdentifier.init))
        toolsSeen = false
        presentCount = 0
        activated = false
        missingSince = nil
        lastChange = nil
        lastState = ""
        pasteboardCount = NSPasteboard.general.changeCount
        pasteboardChanged = nil
        started = Date()
        isActive = true
        let limited = UserDefaults.standard.string(forKey: Self.behaviorKey) != "complete"
        textView.writingToolsBehavior = limited ? .limited : .complete
        DebugLog.write("siri: ---- session start, macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        DebugLog.write("siri: settings: behavior \(limited ? "limited (Apple shows the result with Replace/Copy)" : "complete (rewrite in place)"), plain text only, editable \(textView.isEditable), TextKit \(textView.textLayoutManager != nil ? "2" : "1")")
        if text.count > 3000 { DebugLog.write("siri: note: long text (\(text.count) characters); use a short tile for clean tests") }
        startObservers()
        logEdits = true
        // SnipBoard's main window keeps being pulled forward when Apple's panel acts (and Writing Tools then stops):
        // take it off screen for the session; it comes back, behind other apps, when Write with Siri ends.
        hiddenWindows = NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) && !$0.isMiniaturized }
        hiddenWindows.forEach { $0.orderOut(nil) }
        if !hiddenWindows.isEmpty { DebugLog.write("siri: hid \(hiddenWindows.count) SnipBoard window(s) for the session") }
        // If SnipBoard's main window tries to come forward during the session, keep it behind and the tile focused.
        mainObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, self.isActive, let w = n.object as? NSWindow, !(w is NSPanel) else { return }
            log("main window came forward; hiding it for the session")
            // Off screen (not just behind): ordering it back would leave it showing.
            w.orderOut(nil)
            self.panel?.makeKey()
            self.panel?.makeMain()
        }
        DebugLog.write("siri: tile editing for \(text.count) characters (app active \(NSApp.isActive))")
        // Apple's panel only opens for the active app, and the clipboard floats over another app without activating
        // SnipBoard: activate (keeping the main window behind), then ask once the activation has landed.
        activated = true
        Self.activateWithoutWindows()
        panel.becomesKeyOnlyIfNeeded = false
        panel.makeKey()
        panel.makeMain()
        panel.makeFirstResponder(textView)
        textView.selectAll(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            for w in NSApp.windows where w.isVisible && !(w is NSPanel) { w.orderBack(nil) }
            self?.present()
        }
        watch = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.check() }
    }

    private func present() {
        guard isActive, let panel, #available(macOS 15.2, *) else { return }
        presentCount += 1
        panel.becomesKeyOnlyIfNeeded = false
        panel.makeKey()
        panel.makeMain()
        panel.makeFirstResponder(textView)
        textView.selectAll(nil)
        textView.showWritingTools(nil)
        log("showWritingTools (try \(presentCount), app active \(NSApp.isActive), panel key \(panel.isKeyWindow), main \(panel.isMainWindow))")
    }

    func end(notify: Bool = true, file: String = #fileID, line: Int = #line) {
        guard isActive else { return }
        log("end requested from \(file):\(line)")
        logEdits = false
        isActive = false
        endedAt = Date()
        watch?.invalidate(); watch = nil
        if let o = mainObserver { NotificationCenter.default.removeObserver(o); mainObserver = nil }
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        hiddenWindows.forEach { $0.orderBack(nil) }
        hiddenWindows = []
        let result = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let changed = !result.isEmpty && result != original.trimmingCharacters(in: .whitespacesAndNewlines)
        log("ended, changed: \(changed)" + (changed ? " result \"\(result.prefix(200))\"" : "")
            + (pasteboardChanged != nil ? " (Apple copied a result: the clipboard records it as a tile)" : ""))
        DebugLog.write("siri: ---- session end")
        if let panel, panel.firstResponder === textView { panel.makeFirstResponder(nil) }
        panel?.becomesKeyOnlyIfNeeded = true
        box.removeFromSuperview()
        if notify {
            if changed { onResult?(result) }
            onEnd?()
        }
    }

    /// True if a click at `point` (AppKit screen coordinates) landed on Apple's panel.
    func isToolsClick(at point: NSPoint) -> Bool {
        guard isActive else { return false }
        let cg = ClipWindowList.cgPoint(point)
        return ClipWindowList.onScreen().contains { isTools($0) && $0.bounds.contains(cg) }
    }

    private func isTools(_ w: ClipWindowList.Info) -> Bool {
        !windowsBefore.contains(w.number) && w.number != panel?.windowNumber
    }

    private func check() {
        guard isActive else { return }
        let active: Bool
        if #available(macOS 15.0, *) { active = textView.isWritingToolsActive } else { active = false }
        let windows = ClipWindowList.onScreen().filter { isTools($0) && $0.bounds.width > 60 && $0.bounds.height > 40 }
        logState(active: active, windows: windows)
        let pb = NSPasteboard.general.changeCount
        if pb != pasteboardCount {
            pasteboardCount = pb
            pasteboardChanged = Date()
            let types = (NSPasteboard.general.types ?? []).map(\.rawValue).prefix(6).joined(separator: ", ")
            let preview = NSPasteboard.general.string(forType: .string).map { "\"\($0.prefix(120))\" (\($0.count) characters)" } ?? "no text"
            log("PASTEBOARD CHANGED (Apple's Copy?): \(preview); types \(types)")
        }
        if active || !windows.isEmpty {
            if !toolsSeen {
                log("Apple panel up (Writing Tools active \(active)): " + windows.map { "\($0.owner) \(NSStringFromRect($0.bounds))" }.joined(separator: ", "))
                // Testing only: click the panel's second choice (Proofread).
                if ProcessInfo.processInfo.environment["SNIPBOARD_TEST_WRITINGTOOLS"] != nil, let w = windows.first {
                    let pt = CGPoint(x: w.bounds.minX + 60, y: w.bounds.minY + 49)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        DebugLog.write("test: clicking \(Int(pt.x)),\(Int(pt.y))")
                        if let keys = ProcessInfo.processInfo.environment["SNIPBOARD_TEST_KEYS"] {
                            // e.g. "125,36" = Down, Return
                            let codes = keys.split(separator: ",").compactMap { CGKeyCode($0) }
                            for (i, c) in codes.enumerated() {
                                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.4) {
                                    DebugLog.write("test: key \(c)")
                                    CGEvent(keyboardEventSource: nil, virtualKey: c, keyDown: true)?.post(tap: .cghidEventTap)
                                    CGEvent(keyboardEventSource: nil, virtualKey: c, keyDown: false)?.post(tap: .cghidEventTap)
                                }
                            }
                            return
                        }
                        let src = CGEventSource(stateID: .hidSystemState)
                        CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)?.post(tap: .cghidEventTap)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            let d = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: pt, mouseButton: .left)
                            d?.setIntegerValueField(.mouseEventClickState, value: 1); d?.post(tap: .cghidEventTap)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                let u = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left)
                                u?.setIntegerValueField(.mouseEventClickState, value: 1); u?.post(tap: .cghidEventTap)
                            }
                        }
                    }
                }
            }
            toolsSeen = true
            missingSince = nil
        } else if toolsSeen {
            // Apple's menu closes while it works and the result is written into the tile afterwards: finish once
            // the text has changed and settled, or give up after a while with no change.
            let now = Date()
            let gone = missingSince ?? now
            if missingSince == nil { log("Apple's panel is gone; waiting for a result (up to 15 s)") }
            missingSince = gone
            // A rewrite in the tile (Replace, or an in-place rewrite) or a copy (Copy) counts as the result.
            if let changed = [lastChange, pasteboardChanged].compactMap({ $0 }).max() {
                if now.timeIntervalSince(max(gone, changed)) > 1.5 { end() }
            } else if now.timeIntervalSince(gone) > 15 {
                log("no result 15 s after Apple's panel closed: giving up")
                end()
            }
        } else if presentCount == 1, Date().timeIntervalSince(started) > 1.6 {
            present()   // one retry
        } else if !activated, Date().timeIntervalSince(started) > 1.0 {
            // Apple's panel didn't come up for the floating clipboard: bring SnipBoard forward (without its
            // main window) and ask again.
            activated = true
            ClipSiriRelay.activateWithoutWindows()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                // Activation can hand the keyboard to SnipBoard's main window: keep it behind, focus the tile.
                for w in NSApp.windows where w.isVisible && !(w is NSPanel) { w.orderBack(nil) }
                self?.present()
            }
        } else if Date().timeIntervalSince(started) > 6 {
            log("Writing Tools never appeared")
            end()
        }
    }

    // MARK: Delegates

    func textViewWritingToolsWillBegin(_ textView: NSTextView) {
        log("DELEGATE: Writing Tools will begin (Apple started working on the tile's text)")
    }
    func textDidChange(_ notification: Notification) {
        if lastChange == nil { log("DELEGATE: text changed (first change)") }
        lastChange = Date()
    }
    func textViewWritingToolsDidEnd(_ textView: NSTextView) {
        log("DELEGATE: Writing Tools did end; text now \(textView.string.count) characters, \(textView.string == original ? "unchanged" : "CHANGED")")
        // Let the last replacement land before reading the text.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.end() }
    }
    /// Apple asks this while reading the text it will work on: proof that it looked at the tile.
    func textView(_ textView: NSTextView, writingToolsIgnoredRangesInEnclosingRange enclosingRange: NSRange) -> [NSValue] {
        log("DELEGATE: Apple read the text (ignored-ranges query for \(NSStringFromRange(enclosingRange)))")
        return []
    }
    /// Every edit of the text, however it is made (Apple may edit the storage without the usual notifications).
    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        guard logEdits, editedMask.contains(.editedCharacters) else { return }
        let piece = (textStorage.string as NSString).substring(with: NSIntersectionRange(editedRange, NSRange(location: 0, length: textStorage.length)))
        log("STORAGE EDIT at \(NSStringFromRange(editedRange)), length change \(delta), now \(textStorage.length) characters: \"\(piece.prefix(80))\"")
        lastChange = Date()
    }

    // MARK: Diagnostics

    private func log(_ line: String) {
        DebugLog.write(String(format: "siri: +%.2fs ", Date().timeIntervalSince(started)) + line)
    }

    /// Focus and window changes during the session: which app is in front, which window has the keyboard.
    private func startObservers() {
        let nc = NotificationCenter.default
        let ws = NSWorkspace.shared.notificationCenter
        func add(_ center: NotificationCenter, _ name: Notification.Name, _ text: @escaping (Notification) -> String?) {
            let o = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                guard let self, self.isActive, let t = text(n) else { return }
                self.log(t)
            }
            observers.append((center, o))
        }
        add(nc, NSApplication.didBecomeActiveNotification) { _ in "EVENT: SnipBoard became the active app" }
        add(nc, NSApplication.didResignActiveNotification) { _ in "EVENT: SnipBoard stopped being the active app" }
        add(nc, NSWindow.didBecomeKeyNotification) { [weak self] n in "EVENT: keyboard focus went to \(self?.describe(n.object as? NSWindow) ?? "?")" }
        add(nc, NSWindow.didResignKeyNotification) { [weak self] n in "EVENT: keyboard focus left \(self?.describe(n.object as? NSWindow) ?? "?")" }
        add(nc, NSWindow.didBecomeMainNotification) { [weak self] n in "EVENT: main window is now \(self?.describe(n.object as? NSWindow) ?? "?")" }
        add(nc, NSWindow.didResignMainNotification) { [weak self] n in "EVENT: main window was \(self?.describe(n.object as? NSWindow) ?? "?")" }
        add(ws, NSWorkspace.didActivateApplicationNotification) { n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            return "EVENT: app in front is now \(app?.localizedName ?? "?") (\(app?.bundleIdentifier ?? "?"))"
        }
    }

    private func describe(_ w: NSWindow?) -> String {
        guard let w else { return "none" }
        if w === panel { return "the clipboard" }
        let isNew = !ownWindowsBefore.contains(ObjectIdentifier(w))
        return "\(isNew ? "new " : "")\(type(of: w)) \"\(w.title)\" \(Int(w.frame.width))x\(Int(w.frame.height))"
    }

    /// One line describing who has focus and whether Apple's panel is up; written only when something changed.
    private func logState(active: Bool, windows: [ClipWindowList.Info]) {
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        let newOwn = NSApp.windows.filter { $0.isVisible && !ownWindowsBefore.contains(ObjectIdentifier($0)) }
            .map { "\(type(of: $0))\($0.isKeyWindow ? " (key)" : "")" }
        let s = textView.string
        let state = [
            "app active \(NSApp.isActive)", "front app \(front)",
            "clipboard key \(panel?.isKeyWindow ?? false) main \(panel?.isMainWindow ?? false)",
            "key window \(describe(NSApp.keyWindow))",
            "tile has focus \(panel?.firstResponder === textView)",
            "selection \(NSStringFromRange(textView.selectedRange()))",
            "Writing Tools active \(active)",
            "Apple panel " + (windows.isEmpty ? "none" : windows.map { "\($0.owner) \(Int($0.bounds.width))x\(Int($0.bounds.height))" }.joined(separator: ", ")),
            "new SnipBoard windows [\(newOwn.joined(separator: ", "))]",
            "text \(s.count) chars \(s == original ? "unchanged" : "CHANGED")",
        ].joined(separator: " | ")
        guard state != lastState else { return }
        lastState = state
        log("STATE " + state)
    }

    /// Esc in the tile cancels.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { end(); return true }
        return false
    }

    /// Activates SnipBoard without bringing its other windows (the main window) forward.
    static func activateWithoutWindows() {
        // SnipBoard wasn't the active app, so its main window (if open) was behind other apps: keep it there.
        let others = NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) }
        NSApp.activate(ignoringOtherApps: true)
        for w in others { w.orderBack(nil) }
    }
}

/// On-screen windows, for telling apart system panels that appear over the clipboard.
enum ClipWindowList {
    struct Info { let number: Int; let pid: pid_t; let owner: String; let layer: Int; let bounds: CGRect }

    static func onScreen() -> [Info] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { w in
            guard let n = w[kCGWindowNumber as String] as? Int, let pid = w[kCGWindowOwnerPID as String] as? Int32,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let wd = b["Width"], let ht = b["Height"] else { return nil }
            if let a = w[kCGWindowAlpha as String] as? CGFloat, a < 0.05 { return nil }
            return Info(number: n, pid: pid, owner: w[kCGWindowOwnerName as String] as? String ?? "?",
                        layer: w[kCGWindowLayer as String] as? Int ?? 0, bounds: CGRect(x: x, y: y, width: wd, height: ht))
        }
    }

    /// AppKit screen point → window-list (top-left origin) point.
    static func cgPoint(_ p: NSPoint) -> CGPoint {
        CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - p.y)
    }
}

/// The tile's text box during Write with Siri. It behaves like a normal text view and logs every way the text can be
/// read or changed from outside (typing, Apple's edits, the Services route Siri may use, focus changes), so the debug
/// log shows whether Apple tried to write a result and whether it was refused.
final class ClipSiriTextView: NSTextView {
    var log: ((String) -> Void)?
    var requestorsSeen: Set<String> = []

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        log?("TEXT VIEW: took keyboard focus (\(ok))")
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        log?("TEXT VIEW: gave up keyboard focus (\(ok))")
        return ok
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        let ok = super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
        log?("TEXT VIEW: asked to change \(NSStringFromRange(affectedCharRange)) to \(replacementString.map { "\"\($0.prefix(60))\" (\($0.count) chars)" } ?? "attributes only") -> \(ok ? "allowed" : "REFUSED")")
        return ok
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let s = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
        log?("TEXT VIEW: insertText \(s.count) chars at \(NSStringFromRange(replacementRange))")
        super.insertText(string, replacementRange: replacementRange)
    }

    override func replaceCharacters(in range: NSRange, with string: String) {
        log?("TEXT VIEW: replaceCharacters \(NSStringFromRange(range)) with \(string.count) chars")
        super.replaceCharacters(in: range, with: string)
    }

    /// The Services route: another process asks whether it can read the selection (and send text back).
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        let r = super.validRequestor(forSendType: sendType, returnType: returnType)
        let key = "\(sendType?.rawValue ?? "-")>\(returnType?.rawValue ?? "-")"
        if requestorsSeen.insert(key).inserted {
            log?("TEXT VIEW: services check send \(sendType?.rawValue ?? "none") / return \(returnType?.rawValue ?? "none") -> \(r != nil ? "yes" : "no")")
        }
        return r
    }

    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let ok = super.writeSelection(to: pboard, types: types)
        log?("TEXT VIEW: selection handed out via services (\(types.map(\.rawValue).joined(separator: ", "))) -> \(ok)")
        return ok
    }

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        let ok = super.readSelection(from: pboard, type: type)
        log?("TEXT VIEW: text sent back via services (\(type.rawValue)) -> \(ok)")
        return ok
    }

    override func readSelection(from pboard: NSPasteboard) -> Bool {
        let ok = super.readSelection(from: pboard)
        log?("TEXT VIEW: text sent back via services -> \(ok)")
        return ok
    }

    @available(macOS 15.2, *)
    override func showWritingTools(_ sender: Any?) {
        log?("TEXT VIEW: showWritingTools called by \(sender.map { String(describing: type(of: $0)) } ?? "SnipBoard")")
        super.showWritingTools(sender)
    }
}
