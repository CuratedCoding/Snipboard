import AppKit
import ApplicationServices

/// Pasting from clipboard history into another app.
///
/// For each item: put its saved data back on the clipboard (not recorded again), make sure the destination is the
/// active app, then send ⌘V. Several items are pasted one after another in the order given, never joined together.
/// Sending ⌘V to another app needs the Accessibility permission (Privacy & Security › Accessibility). Without it the
/// first item is put on the clipboard and the person presses ⌘V. macOS doesn't report whether the other app
/// accepted a paste, so only failures SnipBoard can see (restoring the data, creating the key events) stop the
/// sequence, with the standard alert sound.
enum ClipPaster {
    static var canPostKeystrokes: Bool { CGPreflightPostEventAccess() }

    /// Shows macOS's Accessibility request (once) and opens the pane.
    static func requestAccess() {
        if !CGRequestPostEventAccess(), let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(u)
        }
    }

    /// Delay after restoring before ⌘V, and after ⌘V before the next item (images take longer to paste).
    static let settleDelay = 0.03
    static func gap(after item: ClipItem) -> Double { item.kind == .image || item.kind == .files ? 0.4 : 0.15 }

    /// When the click (or key) that started the current paste happened, for the timing log.
    static var startedAt: CFAbsoluteTime = 0
    private static func ms() -> String { String(format: "%.1f ms", (CFAbsoluteTimeGetCurrent() - startedAt) * 1000) }

    static func paste(_ items: [ClipItem], plainText: Bool, into app: NSRunningApplication?, activate: Bool, completion: ((Bool) -> Void)? = nil) {
        guard let first = items.first else { completion?(false); return }
        if startedAt == 0 || CFAbsoluteTimeGetCurrent() - startedAt > 1 { startedAt = CFAbsoluteTimeGetCurrent() }
        let monitor = ClipboardMonitor.shared
        NSLog("SnipBoard paste: \(items.count) item(s) into \(app?.bundleIdentifier ?? "frontmost app") pid \(app?.processIdentifier ?? -1); keystroke permission \(canPostKeystrokes ? "granted" : "NOT granted"); activate \(activate)")
        guard canPostKeystrokes else {
            let ok = monitor.restore(first, plainTextOnly: plainText && first.hasPlainText)
            if !ok { NSSound.beep() }
            ToastWindow.showText(items.count > 1 ? "First item copied — press ⌘V to paste" : "Copied — press ⌘V to paste",
                                 detail: "To paste for you, turn on \(AppInfo.name) in System Settings › Privacy & Security › Accessibility.",
                                 button: "Open Accessibility settings") {
                if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(u) }
            }
            if !ClipboardFeature.shared.accessibilityNoticeDismissed { requestAccess(); ClipboardFeature.shared.accessibilityNoticeDismissed = true }
            completion?(false)
            return
        }

        // Normal case: the panel never took focus, so the destination is still the active app and nothing needs
        // to wait. Otherwise (an alert or the main window activated SnipBoard) hand focus back and pause briefly.
        let focusKept = !activate && (app == nil || NSWorkspace.shared.frontmostApplication?.processIdentifier == app?.processIdentifier)

        func send(_ i: Int, _ it: ClipItem) {
            // Stop if the destination quit in the meantime.
            if let app, app.isTerminated { NSSound.beep(); NSLog("SnipBoard paste: destination app quit"); completion?(false); return }
            guard postCommandV(to: app) else { NSSound.beep(); NSLog("SnipBoard paste: couldn't create the ⌘V events"); completion?(false); return }
            NSLog("SnipBoard paste timing: item \(i + 1)/\(items.count) ⌘V sent \(ms()) after the click")
            if i + 1 < items.count { DispatchQueue.main.asyncAfter(deadline: .now() + gap(after: it)) { step(i + 1) } } else { startedAt = 0; completion?(true) }
        }

        func step(_ i: Int) {
            guard i < items.count else { completion?(true); return }
            let it = items[i]
            guard monitor.restore(it, plainTextOnly: plainText && it.hasPlainText) else { NSSound.beep(); completion?(false); return }
            NSLog("SnipBoard paste timing: item \(i + 1) on the clipboard \(ms()) after the click")
            // The clipboard write is finished when restore returns, so the first item's ⌘V can go at once.
            if i == 0 && focusKept { send(i, it) } else { DispatchQueue.main.asyncAfter(deadline: .now() + settleDelay) { send(i, it) } }
        }

        if focusKept {
            step(0)
        } else {
            // Give keyboard focus back to the destination explicitly.
            if let app, !app.isTerminated {
                if NSApp.isActive { NSApp.yieldActivation(to: app) }
                app.activate(from: NSRunningApplication.current, options: [])
                app.activate()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { step(0) }
        }
    }

    /// Sends ⌘V. With a destination app it goes straight to that app's process (its menu handles ⌘V, so the paste
    /// lands in its focused text even if window focus is unsettled); otherwise to whatever app is active.
    /// Returns false if the events couldn't be created.
    static func postCommandV(to app: NSRunningApplication? = nil) -> Bool {
        let src = CGEventSource(stateID: .combinedSessionState)
        let v: CGKeyCode = 9  // kVK_ANSI_V
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        if let app, !app.isTerminated {
            down.postToPid(app.processIdentifier)
            up.postToPid(app.processIdentifier)
        } else {
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
        return true
    }
}
