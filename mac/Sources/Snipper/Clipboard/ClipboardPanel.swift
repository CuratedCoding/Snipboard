import AppKit

/// Clipboard history as a whole: on/off (Settings, or `--clipboard` for a test session), monitoring, the shortcut,
/// and the app you were using last (the destination for pastes made from the main window).
final class ClipboardFeature {
    static let shared = ClipboardFeature()

    /// `--clipboard`: history is on for this run only, without changing the saved setting.
    var testMode = false
    var isOn: Bool { testMode || AppSettings.shared.clipboardEnabled }
    /// The most recent app other than SnipBoard that was in front.
    private(set) var lastExternalApp: NSRunningApplication?
    var pasteboardNoticeDismissed = false
    var accessibilityNoticeDismissed = false
    private var started = false
    private var wasOn: Bool?

    func start() {
        guard !started else { return }
        started = true
        let own = Bundle.main.bundleIdentifier
        if let f = NSWorkspace.shared.frontmostApplication, f.bundleIdentifier != own { lastExternalApp = f }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.bundleIdentifier != own else { return }
            self?.lastExternalApp = app
        }
        NotificationCenter.default.addObserver(forName: .settingsChanged, object: nil, queue: .main) { [weak self] _ in self?.apply() }
        apply()
    }

    /// Starts or stops monitoring and (un)registers ⌥⇧V to match the setting. Stored history is kept when off.
    func apply() {
        let on = isOn
        guard on != wasOn else { return }
        wasOn = on
        if on { ClipboardMonitor.shared.start() } else {
            ClipboardMonitor.shared.stop()
            ClipboardPanelController.shared.close()
        }
        HotkeyManager.shared.registerAll()
    }
}

/// The floating clipboard panel: a non-activating panel (like Spotlight), so the app you were typing in stays the
/// active app while the panel has the keyboard. Pasting then goes straight back to that app.
final class ClipboardPanel: NSPanel {
    let clipboard: ClipboardView
    private let effect = NSVisualEffectView()
    private let tint = TintView()

    init(clipboard: ClipboardView) {
        self.clipboard = clipboard
        super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: 600), styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // isFloatingPanel resets the level, so it comes first (see OverlayToolbarWindow).
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        // Clicking tiles and buttons doesn't take keyboard focus from the app being pasted into; only the search
        // field makes the panel key.
        becomesKeyOnlyIfNeeded = true
        worksWhenModal = true
        isMovableByWindowBackground = true
        // Shows on the Space you're on (also over a full-screen app) without switching Spaces.
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let root = NSView()
        root.wantsLayer = true
        root.layer?.cornerRadius = 10
        root.layer?.masksToBounds = true
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        root.addSubview(effect)
        root.addSubview(tint)
        root.addSubview(clipboard)
        contentView = root
        applyTheme()
    }

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown { clipboard.panelMouseDown(event) }
        super.sendEvent(event)
    }
    /// Main only while Write with Siri edits a tile (Apple's Writing Tools works on the main window).
    override var canBecomeMain: Bool { ClipboardPanelController.shared.writingToolsActive }

    func applyTheme() {
        appearance = clipboard.theme.appearance
        tint.theme = clipboard.theme
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        let b = NSRect(origin: .zero, size: frameRect.size)
        effect.frame = b; tint.frame = b; clipboard.frame = b
    }

    private final class TintView: NSView {
        var theme = ClipTheme.light { didSet { needsDisplay = true } }
        override func draw(_ dirtyRect: NSRect) {
            theme.panelTint.setFill(); bounds.fill()
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
            theme.panelStroke.setStroke(); p.lineWidth = 1; p.stroke()
        }
    }
}

/// Where the floating panel opens. In priority order:
/// A. just right of the window you were using (8 pt gap), when it fits on that display;
/// B. over a full-screen app, near the bottom-right corner of its display;
/// C. otherwise next to the mouse pointer (right of it when it fits).
/// Window positions come from the window list (no Accessibility permission needed).
enum ClipPanelPositioner {
    enum Placement: String { case besideWindow, fullScreen, nearMouse }

    /// Front-most normal window of an app, in AppKit screen coordinates.
    static func frontWindow(of pid: pid_t) -> NSRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? Int32) == pid, (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let wd = b["Width"], let ht = b["Height"], wd >= 80, ht >= 60 else { continue }
            if let alpha = w[kCGWindowAlpha as String] as? CGFloat, alpha < 0.05 { continue }
            return NSRect(x: x, y: mainHeight - y - ht, width: wd, height: ht)
        }
        return nil
    }

    static func screen(containing r: NSRect) -> NSScreen? {
        NSScreen.screens.max { a, b in
            let ia = a.frame.intersection(r), ib = b.frame.intersection(r)
            return ia.width * ia.height < ib.width * ib.height
        }
    }

    static func frame(size: NSSize, window: NSRect?, mouse: NSPoint = NSEvent.mouseLocation) -> (NSRect, Placement) {
        if let win = window, let screen = screen(containing: win), screen.frame.intersects(win) {
            let sf = screen.frame, vf = screen.visibleFrame
            let fullScreen = abs(win.minX - sf.minX) < 2 && abs(win.maxX - sf.maxX) < 2 && abs(win.maxY - sf.maxY) < 2 && win.height >= sf.height - 2
            if fullScreen {
                let h = min(size.height, sf.height - 48)
                return (NSRect(x: sf.maxX - size.width - 16, y: sf.minY + 16, width: size.width, height: h), .fullScreen)
            }
            let x = win.maxX + 8
            if x + size.width <= vf.maxX - 4 {
                let h = min(size.height, vf.height - 8)
                let top = min(win.maxY, vf.maxY - 4)
                let y = max(vf.minY + 4, top - h)
                return (NSRect(x: x, y: y, width: size.width, height: h), .besideWindow)
            }
        }
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        let h = min(size.height, vf.height - 8)
        var x = mouse.x + 16
        if x + size.width > vf.maxX - 4 { x = mouse.x - 16 - size.width }
        x = max(vf.minX + 4, min(x, vf.maxX - size.width - 4))
        let y = max(vf.minY + 4, min(mouse.y + 24 - h, vf.maxY - h - 4))
        return (NSRect(x: x, y: y, width: size.width, height: h), .nearMouse)
    }

    static let width: CGFloat = 360
    static func height(forTiles n: Int) -> CGFloat {
        let chrome: CGFloat = 14 + 40 + 34 + 10
        return chrome + CGFloat(max(1, n)) * (ClipTileMetrics.minHeight + ClipTileMetrics.gap) + 8
    }

    /// Panel size when it opens (the screen limits it further). Automatic: 5 tiles, or the height the person
    /// stretched it to within the last 2 hours. A fixed number in Settings always wins.
    static func preferredSize() -> NSSize {
        preferredSize(fixedTiles: AppSettings.shared.clipboardTilesShown, stretch: AppSettings.shared.clipboardStretch, now: Date())
    }

    static func preferredSize(fixedTiles fixed: Int, stretch: (height: CGFloat, at: Date)?, now: Date) -> NSSize {
        if fixed > 0 { return NSSize(width: width, height: height(forTiles: fixed)) }
        if let st = stretch, now.timeIntervalSince(st.at) < AppSettings.clipboardStretchHoldSeconds, now >= st.at {
            return NSSize(width: width, height: max(height(forTiles: 1), st.height))
        }
        return NSSize(width: width, height: height(forTiles: AppSettings.clipboardAutomaticTiles))
    }
}

final class ClipboardPanelController: NSObject, NSWindowDelegate {
    static let shared = ClipboardPanelController()

    private var panel: ClipboardPanel?
    /// The app that was in front when the panel opened: pastes go there.
    private(set) var targetApp: NSRunningApplication?
    private(set) var lastPlacement: ClipPanelPositioner.Placement?
    private var modalDepth = 0
    private let keyTap = ClipKeyTap()
    private var clickMonitors: [Any] = []
    private let emoji = ClipEmojiRelay()
    /// Write with Siri, parked: nothing in the clipboard starts it any more (Siri on macOS 27.2 never received
    /// the text). Kept so it can come back once Apple documents Siri support for apps.
    private let siri = ClipSiriRelay()
    var isVisible: Bool { panel?.isVisible == true }
    var writingToolsActive: Bool { siri.isActive }
    /// Write with Siri is open, or ended moments ago (Siri can hand back control just after Apple's panel closes).
    var siriSessionRecent: Bool { siri.isActive || siri.endedAt.map { Date().timeIntervalSince($0) < 5 } == true }

    func toggle() { if isVisible { close() } else { show() } }

    /// `newest`: opened to show something just copied (Text Extractor), so that tile is chosen rather than the first pin.
    func show(newest: Bool = false) {
        guard ClipboardFeature.shared.isOn else { return }
        let own = Bundle.main.bundleIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        targetApp = front?.bundleIdentifier == own ? ClipboardFeature.shared.lastExternalApp : front
        let p = panel ?? makePanel()
        ClipStore.shared.prefetch()
        p.clipboard.prepareForShow()
        p.applyTheme()
        let size = ClipPanelPositioner.preferredSize()
        // A window of SnipBoard itself in front (main window) counts too.
        let win: NSRect?
        if front?.bundleIdentifier == own, let w = NSApp.keyWindow ?? NSApp.mainWindow, w.isVisible, w !== p { win = w.frame }
        else { win = targetApp.flatMap { ClipPanelPositioner.frontWindow(of: $0.processIdentifier) } }
        let (frame, placement) = ClipPanelPositioner.frame(size: size, window: win)
        lastPlacement = placement
        if ClipboardFeature.shared.testMode {
            print("clipboard panel: \(placement.rawValue) \(NSStringFromRect(frame)) target=\(targetApp?.bundleIdentifier ?? "none") window=\(win.map { NSStringFromRect($0) } ?? "none")")
            fflush(stdout)
        }
        p.setFrame(frame, display: true)
        p.clipboard.prepareForShow()
        if newest { p.clipboard.focusNewest() }
        // Keep the keyboard focus in the app being pasted into: the panel shows without becoming key, and the
        // keys it needs (arrows, Enter, Esc, Tab, ⌘V, typing to search) are picked up while it's open.
        // Without Accessibility permission that isn't possible, so the panel takes the keyboard instead.
        if keyTap.start(view: p.clipboard, panel: p) {
            p.orderFrontRegardless()
        } else {
            p.makeKeyAndOrderFront(nil)
            p.makeFirstResponder(p.clipboard)
        }
        startClickMonitors()
        ClipSiriBridge.selectionChanged(p.clipboard.focusedItem?.id, window: p)
    }

    /// Clicking anywhere outside the panel closes it, as in Windows.
    private func startClickMonitors() {
        stopClickMonitors()
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            // Clicks on the emoji picker (it belongs to another process when Apple draws it there) keep the panel open.
            if self?.emoji.isPickerClick(at: NSEvent.mouseLocation) == true { return }
            // Writing Tools: parts of Apple's panel belong to a system process, so no outside click closes the
            // clipboard while it's open (Esc or the card's own end does).
            if self?.siri.isActive == true { return }
            self?.clickedOutside()
        }) { clickMonitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] e in
            // While the emoji picker is open, its popover is a SnipBoard window: clicks in it keep the panel open.
            if let self, e.window !== self.panel, !FluentMenu.isOpen, !self.emoji.isActive, !self.siri.isActive { self.clickedOutside() }
            return e
        }) { clickMonitors.append(l) }
    }

    private func stopClickMonitors() {
        clickMonitors.forEach { NSEvent.removeMonitor($0) }
        clickMonitors = []
    }

    private func clickedOutside() {
        guard modalDepth == 0, isVisible else { return }
        if emoji.isActive { DebugLog.write("emoji: click outside closed the panel") }
        close()
    }

    func close() {
        guard let p = panel, p.isVisible else { return }
        if siri.isActive { DebugLog.write("panel: closing during Writing Tools\n" + Thread.callStackSymbols.prefix(6).joined(separator: "\n")) }
        FluentMenu.dismiss()
        ToolTipController.shared.cancel(for: nil)
        ClipFullText.shared.close()
        keyTap.stop()
        stopClickMonitors()
        emoji.end(notify: false)
        siri.end(notify: false)
        ClipSiriBridge.clear(window: p)
        p.orderOut(nil)
    }

    private func makePanel() -> ClipboardPanel {
        let view = ClipboardView(presentation: .floating, theme: .floating())
        let p = ClipboardPanel(clipboard: view)
        p.delegate = self
        p.minSize = NSSize(width: ClipPanelPositioner.width, height: ClipPanelPositioner.height(forTiles: 1))
        p.maxSize = NSSize(width: ClipPanelPositioner.width, height: 10_000)
        view.onClose = { [weak self] in self?.close() }
        view.onPaste = { [weak self] items, plain in self?.paste(items, plain: plain) }
        view.onOpenInEditor = { [weak self] item in
            self?.close()
            if let img = ClipStore.shared.image(of: item) { EditorWindows.open(image: img, scale: NSScreen.main?.backingScaleFactor ?? 2) }
            (NSApp.delegate as? AppDelegate)?.showMain()
        }
        view.onOpenSettings = { [weak self] in
            self?.close()
            (NSApp.delegate as? AppDelegate)?.openSettings(fromPanel: true)
        }
        view.onTextExtractor = { [weak self] in
            self?.close()
            TextExtractorController.shared.begin()
        }
        view.onEmoji = { [weak self] in self?.showEmoji() }
        emoji.onText = { [weak self] text in
            // Typed straight into the app being pasted into; the clipboard isn't touched.
            let ok = ClipTyper.type(text, into: self?.targetApp)
            DebugLog.write("emoji: received \(text.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")) -> typed into \(self?.targetApp?.bundleIdentifier ?? "nil"): \(ok)")
            if !ok { NSSound.beep() }
        }
        emoji.onEnd = { [weak self] in
            // Picker closed: the keyboard goes back to the app being pasted into; the panel stays open.
            guard let self, let p = self.panel, p.isVisible else { return }
            guard p.isKeyWindow else { return }
            if let app = self.targetApp, !app.isTerminated { app.activate() }
            // If the panel still has the keyboard, re-show it without it so the keys go back to that app.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                guard p.isVisible, p.isKeyWindow else { return }
                p.orderOut(nil)
                p.orderFrontRegardless()
            }
        }
        view.onImagePlayground = { [weak self] item in
            self?.close()
            ClipNative.showImagePlayground(idea: item.flatMap { ClipStore.shared.plainText(of: $0) }) { _ in self?.show() }
        }
        siri.onResult = { text in
            // A new tile at the top, like AI's results; the original tile and the clipboard stay as they were.
            let snap = ClipSnapshot(items: [[.init(type: .string, data: Data(text.utf8))]])
            _ = ClipStore.shared.add(snap, sourceApp: Bundle.main.bundleIdentifier)
        }
        siri.onEnd = { [weak self] in
            guard let self, let p = self.panel, p.isVisible else { return }
            // Give the keyboard back to the app being pasted into; the panel stays open.
            if let app = self.targetApp, !app.isTerminated { app.activate() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                guard p.isVisible, p.isKeyWindow else { return }
                p.orderOut(nil)
                p.orderFrontRegardless()
            }
        }
        view.runModal = { [weak self] body in
            guard let self else { return }
            self.modalDepth += 1
            NSApp.activate(ignoringOtherApps: true)
            body()
            self.modalDepth -= 1
            self.panel?.orderFrontRegardless()
        }
        panel = p
        return p
    }

    /// Opens Apple's Emoji & Symbols picker under the panel's Emoji button; chosen emoji go into the app being
    /// pasted into and both stay open. Without Accessibility permission (needed to type into another app), the
    /// picker opens in that app instead and the panel closes.
    private func showEmoji() {
        guard let p = panel else { return }
        if emoji.isActive { emoji.end(); return }
        guard ClipPaster.canPostKeystrokes else {
            close()
            ClipNative.showEmojiAndSymbols(returningTo: targetApp)
            return
        }
        DebugLog.write("emoji: opening picker for \(targetApp?.bundleIdentifier ?? "nil")")
        emoji.begin(in: p, host: p.clipboard, anchor: p.clipboard.emojiButtonFrame, destination: targetApp)
    }

    /// Stretching the panel (automatic mode) is remembered for 2 hours.
    func windowDidEndLiveResize(_ notification: Notification) {
        guard let p = panel, AppSettings.shared.clipboardTilesShown == 0 else { return }
        AppSettings.shared.clipboardStretch = (p.frame.height, Date())
    }

    private func paste(_ items: [ClipItem], plain: Bool) {
        ClipPaster.startedAt = CFAbsoluteTimeGetCurrent()
        let target = targetApp
        // Typing in the panel (Search, Write) gives it the keyboard; the app being pasted into then has to get it
        // back before ⌘V, or the paste goes nowhere.
        let panelHadKeyboard = panel?.isKeyWindow == true
        close()
        // The panel never activated SnipBoard, so the target app is still active; if something did activate
        // SnipBoard (an alert, the main window), switch back first.
        let activate = NSApp.isActive || panelHadKeyboard
        if activate { NSApp.hide(nil) }
        ClipPaster.paste(items, plainText: plain, into: target, activate: activate)
    }

}

/// While the floating panel is open (and not key), picks up the keys the clipboard uses so the app being pasted
/// into keeps its keyboard focus. Uses a session event tap, which needs the Accessibility permission.
final class ClipKeyTap {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private weak var view: ClipboardView?
    private weak var panel: NSPanel?

    /// Returns false when the tap can't be created (no Accessibility permission).
    func start(view: ClipboardView, panel: NSPanel) -> Bool {
        stop()
        guard ClipPaster.canPostKeystrokes else { return false }
        self.view = view
        self.panel = panel
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                        callback: { _, type, event, ctx in
            guard let ctx else { return Unmanaged.passUnretained(event) }
            let tapper = Unmanaged<ClipKeyTap>.fromOpaque(ctx).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = tapper.tap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            return tapper.handle(event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: me) else { return false }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    func stop() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil
        source = nil
    }

    /// True when the key was used by the clipboard (and shouldn't reach the other app).
    private func handle(_ e: CGEvent) -> Bool {
        guard let view, let panel, panel.isVisible, !panel.isKeyWindow, let ne = NSEvent(cgEvent: e) else { return false }
        // While Apple's Writing Tools is open, typing goes to it (its card or panel), not to the clipboard.
        if ClipboardPanelController.shared.writingToolsActive { return false }
        let mods = ne.modifierFlags.intersection([.command, .option, .control, .shift])
        let navigation: Set<UInt16> = [125, 126, 123, 124, 36, 76, 53, 48, 115, 119]   // arrows, Enter, Esc, Tab, Home, End
        if mods.subtracting(.shift).isEmpty, navigation.contains(ne.keyCode) { view.keyDown(with: ne); return true }
        if mods.subtracting(.shift).isEmpty, ne.keyCode == 49, view.selectMode { view.keyDown(with: ne); return true }   // Space checks in Select mode
        if mods.isEmpty, ne.keyCode == 51 || ne.keyCode == 117, view.selectMode { view.keyDown(with: ne); return true }   // Delete removes checked tiles
        if mods == .command, let c = ne.charactersIgnoringModifiers?.lowercased(), c == "v" || c == "f" {
            if c == "f" { panel.makeKey(); view.openSearch() } else { view.pasteFocused() }
            return true
        }
        // Typing a letter or digit starts a search (the panel then takes the keyboard for the search field).
        if mods.subtracting(.shift).isEmpty, view.typingSearches, let ch = ne.characters, ch.count == 1,
           ch.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }) {
            panel.makeKey()
            view.keyDown(with: ne)
            return true
        }
        return false
    }
}
