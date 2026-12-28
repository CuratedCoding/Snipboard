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

        // The window's X with a snip showing: reopening shows the empty start page (the snip stays in history).
        c.window!.performClose(nil)
        check(!c.window!.isVisible, "X with a snip: the window closes")
        c.showWindow(nil)
        check(isPage(c, "landing") && c.root.editor.isHidden, "X with a snip: reopening shows the start page")
        c.showEditor(image: img.cgImage(forProposedRect: nil, context: nil, hints: nil)!, scale: 1)

        // Opened with no window showing (menu bar, Text Extractor): the X closes the window.
        c.window!.close()
        check(!c.window!.isVisible, "window closed")
        (NSApp.delegate as? AppDelegate)?.openSettings(fromPanel: false)
        c.showWindow(nil)
        c.showSettings(returnTo: .init(page: nil))
        check(isPage(c, "settings"), "settings opens with no window before")
        _ = c.windowShouldClose(c.window!)
        check(!c.window!.isVisible, "X in Settings closes the window when it was opened from outside")

        checkTitleAndPermissions(c)
        checkQuit()
        checkGrip()

        print("\(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }

    private func checkTitleAndPermissions(_ c: MainWindowController) {
        c.showLanding()
        c.showWindow(nil)
        check(c.window!.title == AppInfo.name, "title without Settings: just the name")
        c.showSettings()
        check(c.window!.title == "\(AppInfo.name) \(AppInfo.version)", "title in Settings: name and version")
        let t = c.root.settings.rowTitles
        let want = Permissions.Kind.allCases.map(\.title)
        for k in want { check(t.filter { $0 == k }.count == 1, "\(k) is in Settings once") }
        if let header = t.firstIndex(of: "Permissions") {
            check(want.allSatisfy { (t.firstIndex(of: $0) ?? -1) > header }, "all of them are under Permissions")
        } else { check(false, "there's a Permissions section") }
        check(!t.contains("Paste into other apps"), "the old Accessibility card is gone")
        c.root.settings.scrollToPermissions()
        check(c.root.settings.scrollOffset > 0, "Permissions… scrolls down to the section")
        c.closeSettings()
        check(c.window!.title == AppInfo.name, "title after Settings: just the name again")

        AppSettings.shared.micByDefault = false
        check(!Permissions.isWanted(.microphone), "the microphone isn't missing while sound from it is off")
        AppSettings.shared.micByDefault = true
        check(Permissions.isWanted(.microphone), "the microphone is needed once it's on")
        AppSettings.shared.micByDefault = false
    }

    private func checkQuit() {
        let qt = QuitQuestion.text()
        check(qt.string == "While closed no\nShortcuts will be available\nand no clipboard history will be stored", "the Quit question's words")
        var boldWords: [String] = []
        qt.enumerateAttribute(.font, in: NSRange(location: 0, length: qt.length)) { v, r, _ in
            if let f = v as? NSFont, NSFontManager.shared.traits(of: f).contains(.boldFontMask) { boldWords.append((qt.string as NSString).substring(with: r)) }
        }
        check(boldWords == ["Shortcuts", "history"], "only Shortcuts and history are bold")
        check((qt.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.alignment == .center, "the Quit question's words are centred")
        let qq = QuitQuestion.make()
        check(qq.buttons.map(\.title) == ["Cancel", "Quit"] && qq.buttons[1].keyEquivalent == "\r" && qq.buttons[0].keyEquivalent == "\u{1b}", "the Quit question's buttons")
        if let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first {
            check(AppDelegate.isDock(dock.processIdentifier), "the Dock is recognised")
        }
        check(!AppDelegate.isDock(ProcessInfo.processInfo.processIdentifier), "another program isn't taken for the Dock")
        check(!AppDelegate.isFromDock(nil), "no quit request isn't one from the Dock")
    }

    private func checkGrip() {
        let screens = [NSRect(x: 0, y: 0, width: 1000, height: 800), NSRect(x: 1000, y: 100, width: 1200, height: 900)]
        func kept(_ x: CGFloat, _ y: CGFloat, _ mx: CGFloat, _ my: CGFloat) -> NSRect {
            OverlayToolbarWindow.keptOnScreen(NSRect(x: x, y: y, width: 300, height: 48), screens: screens, near: NSPoint(x: mx, y: my))
        }
        check(kept(200, 300, 210, 320).origin == NSPoint(x: 200, y: 300), "a bar inside the display stays where it's dragged")
        check(kept(-50, 790, 0, 799).origin == NSPoint(x: 0, y: 752), "a bar can't go off the edge")
        check(kept(995, 500, 1005, 520).origin == NSPoint(x: 1000, y: 500), "a bar can be dragged to another display")

        let co = CaptureCoordinator.shared
        let bar = OverlayToolbarWindow(screen: NSScreen.main!, coordinator: co)
        bar.showCaptureContent()
        let f = NSScreen.main!.frame
        check(abs(bar.frame.midX - f.midX) <= 1 && bar.frame.maxY == f.maxY - Fluent.overlayToolbarTopMargin, "a capture starts with the bar at the top centre")
        func grip() -> OverlayGrip? { bar.contentView?.subviews.compactMap { $0 as? OverlayGrip }.first }
        check(grip().map { !$0.isHidden && $0.frame.minX < 8 } ?? false, "the snip bar has its grip at the left end")
        bar.drag(to: NSPoint(x: f.minX + 200, y: f.minY + 300), grabbedAt: NSPoint(x: 10, y: 20))
        let at = bar.frame
        check(at.origin == NSPoint(x: f.minX + 190, y: f.minY + 280), "dragging moves the bar with the mouse")
        bar.showExtractorContent(onBack: {}, onSettings: {}, onCancel: {})
        check(grip().map { !$0.isHidden && $0.frame.minX < 8 } ?? false, "the Text Extractor bar has it too")
        check(bar.frame.minX == at.minX && bar.frame.maxY == at.maxY, "switching tools leaves the bar where it was dragged")
        let fresh = OverlayToolbarWindow(screen: NSScreen.main!, coordinator: co)
        check(abs(fresh.frame.midX - f.midX) <= 1, "the next capture starts at the top centre again")
        for w in [bar, fresh] { w.orderOut(nil) }
    }
}
