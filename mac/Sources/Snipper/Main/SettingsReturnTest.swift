import AppKit

/// `--settings-return-test`: Settings goes back to where it was opened from (back arrow, Esc or the X),
/// and new installs start with clipboard history on. Prints each check and exits 0 when all pass.
final class SettingsReturnTest: NSObject, NSApplicationDelegate {
    private var failed = 0, passed = 0
    private func check(_ ok: Bool, _ what: String) {
        if ok { passed += 1 } else { failed += 1; print("FAIL: \(what)") }
    }
    private func isPage(_ c: MainWindowController, _ want: String) -> Bool { "\(c.page)".hasPrefix(want) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppSettings.shared.settleClipboardDefault()
        check(AppSettings.shared.clipboardEnabled, "a new install starts with clipboard history on")

        let c = MainWindowController.make()
        MainWindowController.shared = c
        c.showWindow(nil)
        let start = c.window!.frame

        // From the start page.
        c.showSettings()
        check(isPage(c, "settings"), "settings opens")
        c.closeSettings()
        check(isPage(c, "landing") && c.window!.isVisible, "back arrow: start page")
        check(c.window!.frame.size == start.size, "back arrow: earlier window size")

        // From a snip being edited, closed with the X.
        let img = NSImage(size: NSSize(width: 300, height: 200), flipped: false) { r in NSColor.systemTeal.setFill(); r.fill(); return true }
        c.showEditor(image: img.cgImage(forProposedRect: nil, context: nil, hints: nil)!, scale: 1)
        let editorFrame = c.window!.frame
        c.showSettings()
        let closes = c.windowShouldClose(c.window!)
        check(!closes, "X in Settings doesn't close the window")
        check(isPage(c, "editor"), "X in Settings: back to the snip")
        check(c.window!.frame.size == editorFrame.size, "X in Settings: the snip's window size")

        // From the clipboard page, with Esc.
        AppSettings.shared.clipboardEnabled = true
        c.toggleClipboard()
        check(isPage(c, "clipboard"), "clipboard page opens")
        c.showSettings()
        c.root.settings.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: c.window!.windowNumber,
                                                       context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
        check(isPage(c, "clipboard"), "Esc in Settings: back to the clipboard page")
        c.closeClipboard()
        check(isPage(c, "editor"), "the clipboard page still goes back to the snip afterwards")

        // Opened with no window showing (menu bar, Text Extractor): the X closes the window.
        c.window!.close()
        check(!c.window!.isVisible, "window closed")
        (NSApp.delegate as? AppDelegate)?.openSettings(fromPanel: false)
        c.showWindow(nil)
        c.showSettings(returnTo: .init(page: nil))
        check(isPage(c, "settings"), "settings opens with no window before")
        _ = c.windowShouldClose(c.window!)
        check(!c.window!.isVisible, "X in Settings closes the window when it was opened from outside")

        print("\(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}
