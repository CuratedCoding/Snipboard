import AppKit

/// SnipBoard's icon in the menu bar, with the same menu as the Linux version's tray icon: New snip, Text extractor,
/// Clipboard history (each with its shortcut), Open SnipBoard, Settings and Quit SnipBoard. It's there whenever
/// SnipBoard runs, also when it started at sign-in with no window or Dock icon.
final class MenuBarItem: NSObject, NSMenuDelegate {
    static let shared = MenuBarItem()
    private var item: NSStatusItem?

    func install() {
        guard item == nil else { return }
        let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        it.button?.image = Self.icon()
        it.button?.toolTip = AppInfo.name
        let menu = NSMenu()
        menu.delegate = self
        it.menu = menu
        item = it
    }

    /// The clipboard glyph, drawn as a template so macOS colours it like the other menu bar icons.
    static func icon() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { r in
            Glyph.clipboard.draw(in: r.insetBy(dx: 1, dy: 1), color: .black, weight: 1.15)
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = AppInfo.name
        return img
    }

    // Built each time it opens, so changed shortcuts and the clipboard on/off setting show at once.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        let canCapture = Permissions.hasScreenRecording
        for item in [add(menu, "New snip", .snip, #selector(newSnip)), add(menu, "Text extractor", .textExtractor, #selector(textExtractor))] {
            item.isEnabled = canCapture
            item.toolTip = canCapture ? nil : Permissions.needs(.screenRecording)
        }
        let clip = add(menu, "Clipboard history", .clipboard, #selector(clipboard))
        clip.isEnabled = ClipboardFeature.shared.isOn
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open \(AppInfo.name)", action: #selector(openMain), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings", action: #selector(settings), keyEquivalent: "").target = self
        if !Permissions.missing.isEmpty {
            menu.addItem(withTitle: "Permissions…", action: #selector(permissions), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit \(AppInfo.name)", action: #selector(quit), keyEquivalent: "").target = self
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ id: ShortcutID, _ action: Selector) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: action, keyEquivalent: "")
        mi.target = self
        // Shows the shortcut on the right, as the Linux tray menu does.
        let combo = AppSettings.shared.shortcut(for: id)
        let key = KeyCombo.keyName(combo.keyCode)
        if key.count == 1 {
            mi.keyEquivalent = key.lowercased()
            mi.keyEquivalentModifierMask = combo.modifiers
        }
        menu.addItem(mi)
        return mi
    }

    // Each waits a moment so the menu has closed before the screen is captured.
    @objc private func newSnip() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { CaptureCoordinator.shared.startFromHotkey(kind: .snip) } }
    @objc private func textExtractor() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { TextExtractorController.shared.begin() } }
    @objc private func clipboard() { ClipboardPanelController.shared.toggle() }
    @objc private func openMain() { (NSApp.delegate as? AppDelegate)?.showMain() }
    @objc private func settings() { (NSApp.delegate as? AppDelegate)?.openSettings() }
    @objc private func permissions() { (NSApp.delegate as? AppDelegate)?.openPermissions() }
    // After the menu has closed, so the question isn't asked while it's still up.
    @objc private func quit() { DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.askToQuit() } }
}
