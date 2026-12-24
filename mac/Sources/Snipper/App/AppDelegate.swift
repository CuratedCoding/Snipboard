import AppKit

/// Application lifecycle: main window, global shortcuts, in-app accelerators, and the "stay ready"
/// behaviour: ⌘Q hides instead of quitting (hold ⌘Q to quit), Quit in the Dock or the menu bar icon asks first, and
/// the app only has a Dock icon while one of its windows is on screen.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keyMonitor: Any?
    private var quitMonitor: Any?
    private var startedAtLogin = false

    /// Set when the app really should exit (a long ⌘Q press, or macOS logging out / restarting / shutting down).
    private var allowTerminate = false
    private var qIsDown = false
    private var qTimer: Timer?
    private var qHudTimer: Timer?
    private var quitAttempts: [Date] = []
    /// How long ⌘Q has to be held to quit.
    private let quitHoldSeconds: TimeInterval = 1.5
    /// Held longer than this (more than a normal tap) and the "Hold ⌘Q to quit" popup appears.
    private let quitHintAfter: TimeInterval = 0.4

    func applicationWillFinishLaunching(_ notification: Notification) {
        startedAtLogin = LoginItem.launchedAtLogin
        DebugLog.write("app: launched (build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"), \(Bundle.main.bundlePath)); "
            + "marked as login item \(LoginItem.launchMarkedAsLoginItem), signed in \(LoginItem.secondsSinceSignIn.map { "\(Int($0)) s" } ?? "unknown") ago, "
            + "login item on \(LoginItem.isEnabled), kept in the Dock \(Self.isKeptInDock) -> \(startedAtLogin ? "stays hidden" : "shows the window")")
        // snipper: links (like ms-screenclip: on Windows), see CaptureLink.
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        // Log out, restart and shut down must never be held up by the hold-to-quit rule.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            self?.allowTerminate = true
            if QuitQuestion.isAsking { NSApp.abortModal() }
        }
    }

    @objc func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue, let url = URL(string: s) else { return }
        switch CaptureLink.parse(url) {
        case .success(let link): DispatchQueue.main.async { link.run() }
        case .failure(let e): NSLog("\(AppInfo.name) link \(s): \(e)")
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["SNIPBOARD_TEST_WRITINGTOOLS"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { ClipboardPanelController.shared.show() }
        }
        // First, before anything else writes a setting: settings from before the app ID changed (2.2.2), then the
        // clipboard default for new installs.
        let carried = AppSettings.shared.carryOverEarlierSettings()
        AppSettings.shared.settleClipboardDefault()
        buildMainMenu()
        MenuBarItem.shared.install()
        let hk = HotkeyManager.shared
        hk.setHandler(.snip) { CaptureCoordinator.shared.startFromHotkey(kind: .snip) }
        hk.setHandler(.textExtractor) { TextExtractorController.shared.begin() }
        hk.setHandler(.record) { CaptureCoordinator.shared.startFromHotkey(kind: .record) }
        hk.setHandler(.clipboard) { ClipboardPanelController.shared.toggle() }
        ClipboardFeature.shared.start()
        let status = hk.registerAll()
        hk.watchLegacyApp()
        for (id, st) in status where st != .registered && st != .off {
            NSLog("Shortcut \(id.rawValue) (\(AppSettings.shared.shortcut(for: id).display)): \(st.message ?? "")")
        }

        LoginItem.refreshRegistration()
        NSApp.applicationIconImage = NSImage(named: "AppIcon")
        // First launch: start with the Mac so the shortcuts work without opening the app.
        let s = AppSettings.shared
        if !s.loginItemConfigured && AppInfo.registersLoginItemByDefault {
            s.loginItemConfigured = true
            if s.openAtLogin { LoginItem.set(true) }
        }

        // Under the new app ID, "Open SnipBoard when you sign in" has to be registered again.
        if carried && s.openAtLogin { LoginItem.set(true) }

        let main = MainWindowController.make()
        MainWindowController.shared = main
        if ClipboardFeature.shared.testMode {
            // --clipboard: no main window; the clipboard panel opens straight away.
            NSApp.setActivationPolicy(.accessory)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { ClipboardPanelController.shared.show() }
        } else if startedAtLogin {
            // Started by macOS at sign-in: no window, just ready for the shortcuts. No Dock icon either, unless
            // SnipBoard is kept in the Dock (then it shows as running, so its Dock menu has Quit).
            NSApp.setActivationPolicy(Self.hiddenPolicy)
        } else {
            // Opened by the person (Finder, Launchpad, Dock): show the window and the Dock icon.
            NSApp.setActivationPolicy(.regular)
            main.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        installAccelerators()
        installQuitMonitor()

        // Ask for Screen Recording up front so the first snip isn't interrupted.
        if !Permissions.hasScreenRecording { Permissions.requestScreenRecording() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Siri / Writing Tools hand control back to SnipBoard as a "reopen" (like clicking the Dock icon). While
        // Write with Siri is working on a clipboard tile, that must not bring the main window up: it takes the
        // keyboard from the tile and Apple's panel then drops its result.
        if ClipboardPanelController.shared.siriSessionRecent {
            DebugLog.write("siri: reopen during Write with Siri ignored (main window stays hidden)")
            return false
        }
        showMain()
        return true
    }

    // MARK: Quit and hide

    /// Quit in the Dock's right-click menu asks, then quits. Anything else that asks the app to terminate only hides
    /// it, unless hold-to-quit is off, the person held ⌘Q, or macOS is logging out / restarting / shutting down.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if allowTerminate { return .terminateNow }
        if QuitQuestion.isAsking { return .terminateCancel }
        if Self.isFromDock(NSAppleEventManager.shared().currentAppleEvent) {
            // Yes (or macOS started shutting down while it asked): quit. No: everything stays as it was.
            return QuitQuestion.ask() || allowTerminate ? .terminateNow : .terminateCancel
        }
        if !AppSettings.shared.holdToQuit { return .terminateNow }
        noteQuitAttempt()
        hideWindowsNow()
        finishHide()
        return .terminateCancel
    }

    /// Whether a quit request was sent by the Dock.
    static func isFromDock(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventClass == AEEventClass(kCoreEventClass), event.eventID == AEEventID(kAEQuitApplication),
              let pid = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value, pid > 0 else { return false }
        return isDock(pid)
    }
    static func isDock(_ pid: pid_t) -> Bool { NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.dock" }

    func quitNow() { allowTerminate = true; NSApp.terminate(nil) }

    /// "Quit SnipBoard" in the menu bar icon's menu: asks, then quits for real, as the Linux tray's Quit does.
    func askToQuit() {
        guard !QuitQuestion.isAsking else { return }
        if QuitQuestion.ask() || allowTerminate { quitNow() }
    }

    /// Quits and opens again (macOS applies Screen Recording only after a restart).
    func restart() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh",
                       "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath]
        do { try p.run() } catch { NSLog("Restart failed: \(error)"); NSSound.beep(); return }
        quitNow()
    }

    /// Menu item "Quit SnipBoard": a quick click hides the app at once.
    @objc func quitMenuClicked() {
        guard AppSettings.shared.holdToQuit else { allowTerminate = true; NSApp.terminate(nil); return }
        noteQuitAttempt()
        hideWindowsNow()
        finishHide()
    }

    /// ⌘Q is handled here so a tap and a long press can be told apart. A tap hides the windows the moment the
    /// key goes down (no message in the way); the app stays active until the key comes up so a long press is seen.
    private func installQuitMonitor() {
        quitMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] e in
            guard let self, AppSettings.shared.holdToQuit else { return e }
            switch e.type {
            case .keyDown:
                let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
                guard e.keyCode == 12, mods == .command else { return e }   // 12 = Q
                if !e.isARepeat && !self.qIsDown { self.quitKeyDown() }
                return nil
            case .keyUp:
                guard e.keyCode == 12, self.qIsDown else { return e }
                self.quitKeyUp()
                return nil
            case .flagsChanged:
                if self.qIsDown && !e.modifierFlags.contains(.command) { self.quitKeyUp() }
                return e
            default:
                return e
            }
        }
    }

    private func quitKeyDown() {
        qIsDown = true
        hideWindowsNow()
        qTimer?.invalidate()
        qHudTimer?.invalidate()
        // Longer than a normal tap: show the popup. It stays until the key is let go, or until the app quits.
        qHudTimer = Timer.scheduledTimer(withTimeInterval: quitHintAfter, repeats: false) { [weak self] _ in
            guard let self, self.qIsDown else { return }
            QuitHoldHUD.show(fillSeconds: self.quitHoldSeconds - self.quitHintAfter)
        }
        quitArmed = false
        qTimer = Timer.scheduledTimer(withTimeInterval: quitHoldSeconds, repeats: false) { [weak self] _ in
            guard let self, self.qIsDown else { return }
            // Held long enough. Don't quit while ⌘Q is still down: the next app would get the held keys and quit
            // too. Arm instead, and quit the moment the key is released.
            self.quitArmed = true
            QuitHoldHUD.show(fillSeconds: 0.1)
            QuitHoldHUD.setArmed()
        }
    }

    /// Set when ⌘Q has been held long enough; the app quits when the key is released.
    private var quitArmed = false

    private func quitKeyUp() {
        qIsDown = false
        qTimer?.invalidate()
        qTimer = nil
        if quitArmed {
            // Released after a full hold: quit now (the popup disappears with the app, which is the confirmation).
            quitArmed = false
            qHudTimer?.invalidate()
            allowTerminate = true
            NSApp.terminate(nil)
            return
        }
        qHudTimer?.invalidate()
        qHudTimer = nil
        QuitHoldHUD.dismiss()
        noteQuitAttempt()
        finishHide()
    }

    /// Several quick attempts in a row mean the person wants to quit: tell them how.
    private func noteQuitAttempt() {
        let now = Date()
        quitAttempts = quitAttempts.filter { now.timeIntervalSince($0) < 10 } + [now]
        if quitAttempts.count >= 2 {
            quitAttempts = []
            ToastWindow.showText("Hold ⌘Q to quit \(AppInfo.name)",
                                 detail: "A quick press only hides it, so its shortcuts keep working.")
        }
    }

    /// Takes the app's windows off the screen at once (an unfinished capture is cancelled first).
    private func hideWindowsNow() {
        if CaptureCoordinator.shared.isActive { CaptureCoordinator.shared.cancel() }
        if TextExtractorController.shared.isActive { TextExtractorController.shared.close() }
        MainWindowController.shared?.window?.orderOut(nil)
        MainWindowController.extraWindows.forEach { $0.window?.orderOut(nil) }
    }

    /// Windows are all gone: hand focus back to the previous app and drop the Dock icon (and its dot).
    private func finishHide() {
        guard !hasVisibleAppWindows else { return }
        NSApp.deactivate()
        NSApp.setActivationPolicy(Self.hiddenPolicy)
    }

    /// With no window open: no Dock icon, unless SnipBoard is kept in the Dock. A kept icon of an app without a Dock
    /// presence looks closed, and its menu offers Open instead of Quit.
    static var hiddenPolicy: NSApplication.ActivationPolicy { isKeptInDock ? .regular : .accessory }

    /// Whether SnipBoard is one of the apps kept in the Dock.
    static var isKeptInDock: Bool {
        guard let apps = CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString) as? [[String: Any]] else { return false }
        let id = Bundle.main.bundleIdentifier, path = Bundle.main.bundleURL.standardizedFileURL.path
        return apps.contains { app in
            guard let tile = app["tile-data"] as? [String: Any] else { return false }
            if let id, (tile["bundle-identifier"] as? String) == id { return true }
            if let s = (tile["file-data"] as? [String: Any])?["_CFURLString"] as? String, let u = URL(string: s) { return u.standardizedFileURL.path == path }
            return false
        }
    }

    var hasVisibleAppWindows: Bool {
        let wins = [MainWindowController.shared?.window] + MainWindowController.extraWindows.map { $0.window }
        return wins.contains { $0?.isVisible == true }
    }

    /// Text Extractor is done and none of the app's windows is open: no Dock icon.
    func hideIfNoWindows() { finishHide() }

    /// Called when one of the app's windows has closed.
    func windowsDidClose() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !CaptureCoordinator.shared.isActive, !TextExtractorController.shared.isActive else { return }
            self.finishHide()
        }
    }

    // MARK: Windows

    @objc func showMain() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        NSApp.unhide(nil)
        let c = MainWindowController.shared ?? MainWindowController.make()
        MainWindowController.shared = c
        c.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func openSettings() { openSettings(fromPanel: false) }
    /// Settings in the main window. It goes back to the page that was showing, or closes the window if none was
    /// open; from the floating clipboard, the clipboard comes back too.
    func openSettings(fromPanel: Bool) {
        let open = MainWindowController.shared?.window?.isVisible == true
        let current = MainWindowController.shared?.page ?? .landing
        showMain()
        MainWindowController.shared?.showSettings(returnTo: .init(page: open ? current : nil, reopenPanel: fromPanel))
    }

    /// "Permissions…": Settings, at its Permissions section.
    func openPermissions() {
        openSettings(fromPanel: false)
        MainWindowController.shared?.root.settings.scrollToPermissions()
    }

    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "About \(AppInfo.name)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""))
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings as () -> Void), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Hide \(AppInfo.name)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        let quit = NSMenuItem(title: "Quit \(AppInfo.name)", action: #selector(quitMenuClicked), keyEquivalent: "q")
        quit.target = self
        appMenu.addItem(quit)
        appItem.submenu = appMenu
        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        NSApp.mainMenu = main
    }

    /// The Windows accelerators use Ctrl (Ctrl+N, Ctrl+O, Ctrl+Z...). Both Ctrl and ⌘ work here.
    private func installAccelerators() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard let win = NSApp.keyWindow, let c = win.windowController as? MainWindowController else { return e }
            if win.firstResponder is NSTextView { return e }
            let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
            guard mods == .control || mods == .command || mods == [.control, .shift] || mods == [.command, .shift] else { return e }
            let k = e.charactersIgnoringModifiers?.lowercased() ?? ""
            switch k {
            case "n": CaptureCoordinator.shared.startFromMainWindow(); return nil
            case "o": c.root.toolbar.openFile(); return nil
            case "w" where mods == .command: win.performClose(nil); return nil
            default: break
            }
            if case .editor = c.page, c.root.editor.handleShortcut(e) { return nil }
            return e
        }
    }
}
