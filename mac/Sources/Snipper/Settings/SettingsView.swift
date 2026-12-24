import AppKit

/// Settings page in the style of the Windows Snipping Tool's:
/// back arrow + "Settings" header, section titles and setting cards with toggles.
final class SettingsView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    /// Esc goes back, like the back arrow.
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { (window?.windowController as? MainWindowController)?.closeSettings() } else { super.keyDown(with: event) }
    }
    private let scroll = NSScrollView()

    /// Scrolls so the card with this title is at the top (screenshots).
    func scrollToCard(titled title: String) {
        layoutSubtreeIfNeeded()
        func find(_ v: NSView) -> SettingsCard? {
            if let c = v as? SettingsCard, c.title == title { return c }
            for s in v.subviews { if let c = find(s) { return c } }
            return nil
        }
        guard let doc = scroll.documentView, let card = find(doc) else { return }
        let y = card.convert(NSPoint.zero, to: doc).y
        scroll.contentView.scroll(to: NSPoint(x: 0, y: doc.isFlipped ? max(0, y - 80) : y))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    private let doc = FlippedDoc()
    private let backButton = FluentButton(style: .subtle, glyph: .back, tooltip: "Back")
    private var rows: [NSView] = []
    private let sidePadding: CGFloat = 56
    private let maxContentWidth: CGFloat = 1000

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = doc
        addSubview(scroll)
        backButton.glyphSize = 16
        backButton.action = { [weak self] in
            (self?.window?.windowController as? MainWindowController)?.closeSettings()
        }
        doc.addSubview(backButton)
        reload()
        #if arch(x86_64) || MODEL_AI
        NotificationCenter.default.addObserver(forName: .aiConfigChanged, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        #endif
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        layoutRows()
    }

    func reload() {
        rows.forEach { $0.removeFromSuperview() }
        rows = buildRows()
        shownPermissions = Self.permissionState()
        rows.forEach { doc.addSubview($0) }
        needsLayout = true
    }

    private func layoutRows() {
        let width = scroll.contentSize.width
        // Cards keep a 56 pt margin on both sides.
        let cardW = min(maxContentWidth, max(200, width - sidePadding * 2))
        let x0 = max(sidePadding, round((width - cardW) / 2))
        backButton.frame = NSRect(x: 4, y: 18, width: 40, height: 40)
        var y: CGFloat = 76
        for r in rows {
            let h: CGFloat
            if let c = r as? SettingsCard { h = c.height(forWidth: cardW) }
            else if let s = r as? SectionHeader { h = s.topGap + 30 }
            else { h = r.frame.height }
            r.frame = NSRect(x: x0, y: y, width: cardW, height: h)
            r.needsLayout = true
            y += h + ((r is SettingsCard) ? 4 : 0)
        }
        doc.frame = NSRect(x: 0, y: 0, width: width, height: y + 40)
        doc.headerX = x0
        doc.needsDisplay = true
    }

    private func refresh() { reload(); layoutRows() }

    /// Height of the page from its top down to the "Screen recording" heading at `width`: every snipping setting
    /// shows, and the gap after the last one (HDR screenshot color corrector) becomes the bottom margin.
    func heightThroughSnipping(width: CGFloat) -> CGFloat {
        let cardW = min(maxContentWidth, max(200, width - sidePadding * 2))
        var y: CGFloat = 76
        for r in rows {
            if let s = r as? SectionHeader {
                if s.title == "Screen recording" { return y + s.topGap }
                y += s.topGap + 30
            } else if let c = r as? SettingsCard {
                y += c.height(forWidth: cardW) + 4
            } else {
                y += r.frame.height
            }
        }
        return y
    }

    // MARK: Rows

    private func buildRows() -> [NSView] {
        let s = AppSettings.shared
        var r: [NSView] = []
        r.append(SectionHeader("Snipping", first: true))
        r.append(SettingsCard.toggle("Automatically copy changes", "Edits to your screenshot are automatically copied to your clipboard",
                                     s.autoCopyScreenshots) { s.autoCopyScreenshots = $0 })
        r.append(SettingsCard.folder("Automatically save original screenshots", nil, s.autoSaveScreenshots, { s.autoSaveScreenshots = $0 },
                                     folderTitle: "Screenshots are saved to", folder: { s.screenshotsFolder },
                                     change: { [weak self] in self?.chooseFolder { s.screenshotsFolder = $0 } }))
        r.append(SettingsCard.toggle("Ask to save edited screenshots", nil, s.askToSaveScreenshots) { s.askToSaveScreenshots = $0 })
        r.append(SettingsCard.toggle("Multiple windows", "Open new screenshots in different windows", s.multipleWindows) { s.multipleWindows = $0 })
        let border = SettingsCard.toggle("Add border to each screenshot", nil, s.addBorder) { s.addBorder = $0 }
        border.expander = BorderOptionsView()
        border.expanded = false
        border.expandButton.glyph = .chevronDown
        r.append(border)
        r.append(SettingsCard.toggle("HDR screenshot color corrector", "Adjusts colors for screenshots taken on HDR monitors", s.hdrCorrector) { s.hdrCorrector = $0 })

        r.append(SectionHeader("Screen recording"))
        r.append(SettingsCard.toggle("Automatically copy changes", "Edits to your screen recording are automatically copied to your clipboard",
                                     s.autoCopyRecordings) { s.autoCopyRecordings = $0 })
        r.append(SettingsCard.folder("Automatically save original screen recordings", nil, s.autoSaveRecordings, { s.autoSaveRecordings = $0 },
                                     folderTitle: "Screen recordings are saved to", folder: { s.recordingsFolder },
                                     change: { [weak self] in self?.chooseFolder { s.recordingsFolder = $0 } }))
        r.append(SettingsCard.toggle("Ask to save edited screen recordings", nil, s.askToSaveRecordings) { s.askToSaveRecordings = $0 })
        let mic = SettingsCard.toggle("Include microphone input by default when a screen recording starts", nil, s.micByDefault) { s.micByDefault = $0 }
        mic.glyph = .mic
        r.append(mic)
        let sys = SettingsCard.toggle("Include system audio by default when a screen recording starts", nil, s.systemAudioByDefault) { s.systemAudioByDefault = $0 }
        sys.glyph = .systemAudio
        r.append(sys)

        r.append(SectionHeader("Shortcuts"))
        // Replaces Windows' "Use the Print screen key..." row: on a Mac the app must be
        // running for its shortcuts, so it can start when you sign in.
        let loginNote = s.openAtLogin && !LoginItem.isEnabled ? "Needs Login Items. See Permissions below." :
            "Shortcuts work right after you sign in, without opening \(AppInfo.name) first."
        r.append(SettingsCard.toggle("Open \(AppInfo.name) when you sign in", loginNote, s.openAtLogin) { [weak self] v in
            s.openAtLogin = v
            if let msg = LoginItem.set(v) {
                let a = NSAlert()
                a.messageText = msg
                a.addButton(withTitle: "Open Login Items")
                a.addButton(withTitle: "OK")
                if a.runModal() == .alertFirstButtonReturn { LoginItem.openLoginItemsSettings() }
            }
            self?.refresh()
        })
        for id in ShortcutID.allCases {
            r.append(ShortcutCard(id: id, onChange: { [weak self] in self?.refresh() }))
        }

        r.append(SectionHeader("Clipboard history"))
        r.append(SettingsCard.toggle("Clipboard history", "Keeps what you copy so you can paste it again (\(s.shortcut(for: .clipboard).display)). History stays on this Mac and is never sent anywhere. Turning this off stops recording but keeps saved items.",
                                     s.clipboardEnabled) { [weak self] v in s.clipboardEnabled = v; self?.refresh() })
        func tilesTitle(_ n: Int) -> String { n == 0 ? "Automatic" : "\(n) items" }
        r.append(SettingsCard.dropdown("Items shown when opened",
                                       "Automatic shows \(AppSettings.clipboardAutomaticTiles). If you stretch the panel, it keeps that size for 2 hours. A number always opens at that size.",
                                       value: tilesTitle(s.clipboardTilesShown)) { [weak self] anchor in
            FluentMenu.show(AppSettings.clipboardTileChoices.map { n in
                FluentMenuItem(glyph: nil, title: tilesTitle(n), selected: s.clipboardTilesShown == n) {
                    s.clipboardTilesShown = n
                    s.clipboardStretch = nil
                    self?.refresh()
                }
            }, below: anchor, alignLeft: false)
        })
        #if !(arch(x86_64) || MODEL_AI)     // Intel Macs have an AI section of their own below
        let aiProblem = ClipWriter.unavailableReason
        r.append(SettingsCard.toggle("AI button (Apple Intelligence)",
            (aiProblem == nil
                ? "Shows the AI button in the clipboard: describe a change to a tile's text and Apple's on-device model writes a new tile. Nothing leaves this Mac."
                : "\(aiProblem!) The button stays in the clipboard, grayed out. Turn this off to hide it.")
                + "\n" + ClipWriter.requirements,
            s.clipboardShowIntelligence) { [weak self] v in s.clipboardShowIntelligence = v; self?.refresh() })
        #endif
        r.append(SettingsCard.toggle("Ask before clearing all history", "Clear Entire History removes pinned items too.",
                                     s.clipboardConfirmClear) { s.clipboardConfirmClear = $0 })
        let excluded = s.clipboardExcludedApps
        r.append(SettingsCard.dropdown("Apps not recorded", "Copies made in these apps never enter the history.",
                                       value: excluded.isEmpty ? "None" : "\(excluded.count) app\(excluded.count == 1 ? "" : "s")") { [weak self] anchor in
            var items = excluded.map { id in
                FluentMenuItem(glyph: .close, title: "Remove \(SettingsView.appName(id))") {
                    s.clipboardExcludedApps = s.clipboardExcludedApps.filter { $0 != id }
                    self?.refresh()
                }
            }
            if !items.isEmpty { items.append(.separator) }
            items.append(FluentMenuItem(glyph: .add, title: "Add App…") { [weak self] in self?.addExcludedApp() })
            FluentMenu.show(items, below: anchor, alignLeft: false)
        })
        if let access = ClipboardMonitor.shared.accessDescription {
            r.append(SettingsCard.button("Clipboard access", access, buttonTitle: "Open System Settings") {
                if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security") { NSWorkspace.shared.open(u) }
            })
        }

        #if arch(x86_64) || MODEL_AI
        r += AISettings.cards { [weak self] in self?.refresh() }
        #endif

        r.append(SectionHeader("Behavior"))
        r.append(SettingsCard.toggle("Hold \u{2318}Q to quit", "A quick \u{2318}Q only hides \(AppInfo.name), so its shortcuts keep working. To quit, hold \u{2318}Q, or right-click its Dock or menu bar icon and choose Quit.",
                                     s.holdToQuit) { s.holdToQuit = $0 })
        r.append(SettingsCard.dropdown("Show the toolbar on", "The floating toolbar that appears when you use a shortcut.",
                                       value: s.toolbarOnMouseDisplay ? "Display with the mouse" : "Main display") { [weak self] anchor in
            FluentMenu.show([
                FluentMenuItem(glyph: nil, title: "Display with the mouse", selected: s.toolbarOnMouseDisplay) { s.toolbarOnMouseDisplay = true; self?.refresh() },
                FluentMenuItem(glyph: nil, title: "Main display", selected: !s.toolbarOnMouseDisplay) { s.toolbarOnMouseDisplay = false; self?.refresh() },
            ], below: anchor, alignLeft: false)
        })
        r.append(SettingsCard.toggle("Close after a shortcut screenshot", "Copy and save the screenshot, then go away, with no notification or editor.",
                                     s.snipThenClose) { s.snipThenClose = $0 })
        r.append(SettingsCard.button("Dock indicator", "To hide the dot under \(AppInfo.name) in the Dock, turn off \"Show indicators for open applications\" in Desktop & Dock. This affects every app.",
                                     buttonTitle: "Open Desktop & Dock") { Permissions.openDockSettings() })

        if LegacySnipper.savedSettings != nil {
            r.append(SettingsCard.button("Import settings from Snipper", "Copies Snipper's capture, recording, text extractor and shortcut settings into \(AppInfo.name). Snipper itself isn't changed.",
                                         buttonTitle: "Import") { [weak self] in
                let n = AppSettings.shared.importFromSnipper()
                HotkeyManager.shared.registerAll()
                let a = NSAlert()
                a.messageText = n > 0 ? "Imported \(n) settings from Snipper" : "Snipper has no saved settings to import"
                a.runModal()
                self?.refresh()
            })
        }

        r.append(SectionHeader("Text extractor"))
        r.append(SettingsCard.toggle("Language correction", "Corrects recognized words using the language's dictionary. Turn off for code, commands, file names and paths.",
                                     s.ocrLanguageCorrection) { [weak self] v in s.ocrLanguageCorrection = v; if v { s.ocrTechnicalText = false }; self?.refresh() })
        r.append(SettingsCard.toggle("Technical text", "Keeps exact spelling, symbols and indentation for terminals, source code, file names and paths. Turns off language correction.",
                                     s.ocrTechnicalText) { [weak self] v in s.ocrTechnicalText = v; if v { s.ocrLanguageCorrection = false }; self?.refresh() })
        let lang = SettingsCard.dropdown("Recognition language", "Text is recognized on this Mac; nothing is sent anywhere.",
                                         value: OCREngine.languageTitle(s.ocrLanguage)) { anchor in
            var items = [FluentMenuItem(glyph: nil, title: "Automatic", selected: s.ocrLanguage == "auto") { s.ocrLanguage = "auto" }]
            for code in OCREngine.supportedLanguages() {
                items.append(FluentMenuItem(glyph: nil, title: OCREngine.languageTitle(code), selected: s.ocrLanguage == code) { s.ocrLanguage = code })
            }
            FluentMenu.show(Array(items.prefix(14)), below: anchor, alignLeft: false)
        }
        r.append(lang)

        r.append(SectionHeader("Appearance"))
        r.append(SettingsCard.dropdown("App theme", nil, value: s.theme.title) { anchor in
            FluentMenu.show(AppTheme.allCases.map { t in FluentMenuItem(glyph: nil, title: t.title, selected: s.theme == t) { s.theme = t } }, below: anchor, alignLeft: false)
        })

        r.append(SectionHeader("Permissions"))
        r += Permissions.Kind.allCases.flatMap { permissionCards($0) }

        r.append(AboutView())
        return r
    }

    /// One permission: whether it's allowed, what it's for, and a button to its page in System Settings.
    private func permissionCards(_ k: Permissions.Kind) -> [SettingsCard] {
        let ok = Permissions.isAllowed(k), name = AppInfo.name
        let detail: String
        switch k {
        case .screenRecording:
            detail = ok ? "Allowed. Screenshots, recordings and Text Extractor can see your screen."
                : "Not allowed. \(name) can't capture your screen until you turn it on and restart \(name). \(Permissions.looksOnAdvice)"
        case .accessibility:
            detail = ok ? "Allowed. Choosing an item in the clipboard pastes it into the app you were using."
                : "Not allowed. Until it is, a chosen clipboard item is copied and you press ⌘V, and Emoji is unavailable. \(Permissions.looksOnAdvice)"
        case .microphone:
            detail = ok ? "Allowed. Screen recordings can include your voice."
                : Permissions.isWanted(k) ? "Not allowed. Screen recordings won't include your voice."
                : "Not allowed, and only needed to record your voice with the screen."
        case .loginItems:
            detail = ok ? "Allowed. \(name) opens when you sign in."
                : LoginItem.needsApproval ? "Waiting for your approval in System Settings › General › Login Items."
                : Permissions.isWanted(k) ? "Not on, so \(name) doesn't open when you sign in."
                : "Off. To have \(name) open when you sign in, turn that on under Shortcuts above."
        }
        // Login Items follows its switch under Shortcuts, so there's nothing to allow while that's off.
        let asks = !ok && (k != .loginItems || Permissions.isWanted(k))
        var r = [SettingsCard.button(k.title, detail, buttonTitle: asks ? "Allow" : "Open System Settings") { [weak self] in
            if asks { Permissions.allow(k) { self?.refresh() } } else { Permissions.openSettings(for: k) }
        }]
        if k == .screenRecording && !ok {
            r.append(SettingsCard.button("Turned it on already?", "macOS applies Screen Recording only after \(name) restarts.",
                                         buttonTitle: "Restart \(name)") { (NSApp.delegate as? AppDelegate)?.restart() })
        }
        return r
    }

    /// What was allowed when the rows were built, so coming back from System Settings shows any change.
    private var shownPermissions: [Bool] = []
    private static func permissionState() -> [Bool] { Permissions.Kind.allCases.map(Permissions.isAllowed) + [LoginItem.needsApproval] }
    func refreshPermissions() { if shownPermissions != Self.permissionState() { refresh() } }

    func scrollToPermissions() {
        window?.layoutIfNeeded()
        layoutRows()
        guard let header = rows.first(where: { ($0 as? SectionHeader)?.title == "Permissions" }) as? SectionHeader else { return }
        let y = min(header.frame.minY + header.topGap - 12, max(0, doc.frame.height - scroll.contentSize.height))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, y)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    /// Section and card titles in order (tests).
    var rowTitles: [String] { rows.compactMap { ($0 as? SectionHeader)?.title ?? ($0 as? SettingsCard)?.title } }
    var scrollOffset: CGFloat { scroll.contentView.bounds.minY }

    static func appName(_ bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID
    }

    private func addExcludedApp() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.prompt = "Exclude"
        guard p.runModal() == .OK, let url = p.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        var list = AppSettings.shared.clipboardExcludedApps
        if !list.contains(id) { list.append(id) }
        AppSettings.shared.clipboardExcludedApps = list
        refresh()
    }

    private func chooseFolder(_ done: @escaping (URL) -> Void) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        if p.runModal() == .OK, let u = p.url { done(u); refresh() }
    }

    private final class FlippedDoc: NSView {
        override var isFlipped: Bool { true }
        var headerX: CGFloat = 56
        override func draw(_ dirtyRect: NSRect) {
            Fluent.windowBackground.setFill(); bounds.fill()
            drawText("Settings", at: NSPoint(x: headerX, y: 24), font: Fluent.font(20, .semibold), color: Fluent.textPrimary)
        }
    }
}

final class SectionHeader: NSView {
    let title: String
    let topGap: CGFloat
    override var isFlipped: Bool { true }
    init(_ title: String, first: Bool = false) {
        self.title = title
        topGap = first ? 0 : 22
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        drawText(title, at: NSPoint(x: 2, y: topGap + 2), font: Fluent.font(14, .semibold), color: Fluent.textPrimary)
    }
}

/// One settings card: title (+ description), and a control on the right.
class SettingsCard: FluentView {
    var title: String
    var detail: String?
    var glyph: Glyph?
    var toggle: FluentToggle?
    var trailing: NSView?
    var expander: NSView? { didSet { if let e = expander { addSubview(e); expandButton.isHidden = false } } }
    var expanded = true
    let expandButton = FluentButton(style: .subtle, glyph: .chevronUp)
    var trailingWidth: CGFloat = 128
    /// Greyed-out title for a feature that can't be used here.
    var dimmed = false { didSet { needsDisplay = true } }

    init(title: String, detail: String?) {
        self.title = title
        self.detail = detail
        super.init(frame: .zero)
        expandButton.isHidden = true
        expandButton.glyphSize = 12
        expandButton.action = { [weak self] in
            guard let self else { return }
            self.expanded.toggle()
            self.expandButton.glyph = self.expanded ? .chevronUp : .chevronDown
            (self.enclosingScrollView?.superview as? SettingsView)?.needsLayout = true
        }
        addSubview(expandButton)
    }
    required init?(coder: NSCoder) { fatalError() }

    static func toggle(_ title: String, _ detail: String?, _ value: Bool, _ change: @escaping (Bool) -> Void) -> SettingsCard {
        let c = SettingsCard(title: title, detail: detail)
        let t = FluentToggle()
        t.isOn = value
        t.onChange = change
        c.toggle = t
        c.addSubview(t)
        return c
    }

    static func folder(_ title: String, _ detail: String?, _ value: Bool, _ change: @escaping (Bool) -> Void,
                       folderTitle: String, folder: @escaping () -> URL, change changeFolder: @escaping () -> Void) -> SettingsCard {
        let c = toggle(title, detail, value, change)
        c.expander = FolderView(title: folderTitle, folder: folder, change: changeFolder)
        return c
    }

    static func dropdown(_ title: String, _ detail: String?, value: String, show: @escaping (NSView) -> Void) -> SettingsCard {
        let c = SettingsCard(title: title, detail: detail)
        let b = FluentButton(style: .subtle, title: value)
        b.showsChevron = true
        b.font = Fluent.body
        b.action = { [weak b] in if let b { show(b) } }
        c.trailing = b
        c.trailingWidth = max(60, b.intrinsicWidth + 8)
        c.addSubview(b)
        return c
    }

    static func button(_ title: String, _ detail: String?, buttonTitle: String, action: @escaping () -> Void) -> SettingsCard {
        let c = SettingsCard(title: title, detail: detail)
        let b = FluentButton(style: .standard, title: buttonTitle, action: action)
        c.trailing = b
        c.trailingWidth = b.intrinsicWidth + 16
        c.addSubview(b)
        return c
    }

    var textLeft: CGFloat { glyph != nil ? 48 : 16 }

    func textWidth(_ w: CGFloat) -> CGFloat { max(80, w - textLeft - trailingWidth - 48) }

    func headerHeight(forWidth w: CGFloat) -> CGFloat {
        let tw = textWidth(w)
        var h = measure(title, Fluent.body, tw)
        if let d = detail { h += 2 + measure(d, Fluent.caption, tw) }
        return max(64, ceil(h) + 26)
    }

    func height(forWidth w: CGFloat) -> CGFloat {
        var h = headerHeight(forWidth: w)
        if let e = expander, expanded { h += e.frame.height > 0 ? e.frame.height : 80 }
        return h
    }

    override func layout() {
        super.layout()
        let hh = headerHeight(forWidth: bounds.width)
        // Switches share one column whether or not the card has an expand arrow (pictures 9-12).
        let right = bounds.width - (toggle != nil ? 48 : 16)
        toggle?.frame = NSRect(x: right - 92, y: round(hh / 2 - 16), width: 92, height: 32)
        if let t = trailing { t.frame = NSRect(x: right - trailingWidth + 8, y: round(hh / 2 - 16), width: trailingWidth - 8, height: 32) }
        expandButton.frame = NSRect(x: bounds.width - 44, y: round(hh / 2 - 16), width: 32, height: 32)
        if let e = expander {
            e.isHidden = !expanded
            e.frame = NSRect(x: 1, y: hh, width: bounds.width - 2, height: e.frame.height > 0 ? e.frame.height : 80)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
        Fluent.cardBackground.setFill(); p.fill()
        Fluent.cardStroke.setStroke(); p.lineWidth = 1; p.stroke()
        let hh = headerHeight(forWidth: bounds.width)
        if let e = expander, expanded {
            Fluent.cardExpandedBackground.setFill()
            NSRect(x: 1, y: hh, width: bounds.width - 2, height: e.frame.height - 1).fill()
            Fluent.cardStroke.setFill()
            NSRect(x: 1, y: hh, width: bounds.width - 2, height: 1).fill()
        }
        if let g = glyph { g.draw(in: NSRect(x: 16, y: round(hh / 2 - 8), width: 16, height: 16), color: Fluent.textPrimary) }
        let tw = textWidth(bounds.width)
        var th = measure(title, Fluent.body, tw)
        if let d = detail { th += 2 + measure(d, Fluent.caption, tw) }
        var y = round(hh / 2 - th / 2)
        let tH = measure(title, Fluent.body, tw)
        draw(title, Fluent.body, dimmed ? Fluent.textSecondary : Fluent.textPrimary, NSRect(x: textLeft, y: y, width: tw, height: tH + 2))
        y += tH + 2
        if let d = detail {
            draw(d, Fluent.caption, Fluent.textSecondary, NSRect(x: textLeft, y: y, width: tw, height: measure(d, Fluent.caption, tw) + 2))
        }
    }

    func measure(_ s: String, _ f: NSFont, _ w: CGFloat) -> CGFloat {
        let ps = NSMutableParagraphStyle(); ps.lineSpacing = f.pointSize > 13 ? 3 : 2
        return ceil((s as NSString).boundingRect(with: NSSize(width: w, height: 1000), options: [.usesLineFragmentOrigin],
                                                 attributes: [.font: f, .paragraphStyle: ps]).height)
    }
    func draw(_ s: String, _ f: NSFont, _ c: NSColor, _ r: NSRect) {
        let ps = NSMutableParagraphStyle(); ps.lineSpacing = f.pointSize > 13 ? 3 : 2
        (s as NSString).draw(with: r, options: [.usesLineFragmentOrigin], attributes: [.font: f, .foregroundColor: c, .paragraphStyle: ps])
    }
}

/// "Screenshots are saved to <path> Change   [Open folder]"
final class FolderView: FluentView {
    let title: String
    let folder: () -> URL
    let change: () -> Void
    private let openButton = FluentButton(style: .standard, title: "Open folder")
    private var linkRect: NSRect = .zero

    init(title: String, folder: @escaping () -> URL, change: @escaping () -> Void) {
        self.title = title
        self.folder = folder
        self.change = change
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 80))
        openButton.action = {
            let f = folder()
            try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
            NSWorkspace.shared.open(f)
        }
        addSubview(openButton)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        openButton.frame = NSRect(x: bounds.width - 127 - 46, y: round(bounds.midY - 16), width: openButton.intrinsicWidth + 2, height: 32)
    }

    override func mouseUp(with event: NSEvent) {
        if linkRect.contains(convert(event.locationInWindow, from: nil)) { change() }
    }

    override func draw(_ dirtyRect: NSRect) {
        let x: CGFloat = 32
        drawText(title, at: NSPoint(x: x, y: 16), font: Fluent.body, color: Fluent.textPrimary)
        let path = (folder().path as NSString).abbreviatingWithTildeInPath
        let f = Fluent.caption
        let pathSize = textSize(path + " ", font: f)
        let maxW = max(60, openButton.frame.minX - x - 70)
        let shown = pathSize.width > maxW ? "…" + String(path.suffix(Int(Double(path.count) * Double(maxW / pathSize.width)) - 2)) : path
        drawText(shown + " ", at: NSPoint(x: x, y: 40), font: f, color: Fluent.textSecondary)
        let lx = x + textSize(shown + " ", font: f).width
        let link = NSAttributedString(string: "Change", attributes: [.font: f, .foregroundColor: Fluent.hyperlink, .underlineStyle: NSUnderlineStyle.single.rawValue])
        link.draw(at: NSPoint(x: lx, y: 40))
        linkRect = NSRect(x: lx, y: 38, width: link.size().width, height: 20)
    }
}

/// Border thickness and colour options shown under "Add border to each screenshot".
final class BorderOptionsView: FluentView {
    private let colors: [UInt32] = [0x000000, 0xFFFFFF, 0x8A8A8A, 0xE81123, 0xFFB900, 0x107C10, 0x0078D4, 0x881798]
    private var swatches: [NSRect] = []
    private var sizes: [NSRect] = []
    init() { super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 92)) }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let i = swatches.firstIndex(where: { $0.contains(p) }) { AppSettings.shared.borderColor = NSColor(hex: colors[i]) }
        if let i = sizes.firstIndex(where: { $0.contains(p) }) { AppSettings.shared.borderThickness = CGFloat([1, 2, 4, 8][i]) }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let s = AppSettings.shared
        drawText("Color", at: NSPoint(x: 32, y: 14), font: Fluent.body, color: Fluent.textPrimary)
        swatches = []
        for (i, c) in colors.enumerated() {
            let r = NSRect(x: 120 + CGFloat(i) * 30, y: 12, width: 22, height: 22)
            swatches.append(r)
            NSColor(hex: c).setFill()
            let p = NSBezierPath(ovalIn: r); p.fill()
            NSColor(white: 0, alpha: 0.2).setStroke(); p.stroke()
            if s.borderColor.usingColorSpace(.sRGB).map({ abs($0.redComponent - NSColor(hex: c).redComponent) < 0.01 && abs($0.greenComponent - NSColor(hex: c).greenComponent) < 0.01 && abs($0.blueComponent - NSColor(hex: c).blueComponent) < 0.01 }) == true {
                Fluent.accent.setStroke()
                let q = NSBezierPath(ovalIn: r.insetBy(dx: -3, dy: -3)); q.lineWidth = 2; q.stroke()
            }
        }
        drawText("Thickness", at: NSPoint(x: 32, y: 54), font: Fluent.body, color: Fluent.textPrimary)
        sizes = []
        for (i, t) in [1, 2, 4, 8].enumerated() {
            let r = NSRect(x: 120 + CGFloat(i) * 56, y: 50, width: 48, height: 28)
            sizes.append(r)
            drawStandardButton(r, hovered: false, pressed: Int(s.borderThickness) == t)
            if Int(s.borderThickness) == t {
                Fluent.accent.setStroke(); let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4); p.lineWidth = 1.5; p.stroke()
            }
            drawText("\(t) px", in: r, font: Fluent.caption, color: Fluent.textPrimary, alignment: .center)
        }
    }
}

/// A shortcut row: "⌥ + Shift + S  [Change]", recording a new combination when asked.
final class ShortcutCard: SettingsCard {
    let id: ShortcutID
    private let changeButton = FluentButton(style: .standard, title: "Change")
    private var recording = false
    private var monitor: Any?
    private var warning: String?
    private let onChange: () -> Void

    init(id: ShortcutID, onChange: @escaping () -> Void) {
        self.id = id
        self.onChange = onChange
        super.init(title: id.title, detail: nil)
        trailingWidth = 230
        let st = HotkeyManager.shared.status[id]
        warning = st?.message
        detail = warning
        changeButton.action = { [weak self] in self?.toggleRecording() }
        addSubview(changeButton)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let hh = headerHeight(forWidth: bounds.width)
        changeButton.frame = NSRect(x: bounds.width - 16 - 86, y: round(hh / 2 - 16), width: 86, height: 32)
    }

    private func toggleRecording() {
        if recording { stop(); return }
        recording = true
        changeButton.title = "Cancel"
        needsDisplay = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            if e.keyCode == 53 { self.stop(); return nil }
            let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !mods.subtracting(.shift).isEmpty else { NSSound.beep(); return nil }
            let combo = KeyCombo(keyCode: UInt32(e.keyCode), modifiers: mods)
            if let other = HotkeyManager.shared.internalConflict(combo, excluding: self.id) {
                self.warning = "Already used for \"\(other.title)\"."
                self.detail = self.warning
                self.stop()
                return nil
            }
            AppSettings.shared.setShortcut(combo, for: self.id)
            let st = HotkeyManager.shared.register(self.id, combo: combo)
            self.warning = st.message
            self.stop()
            self.onChange()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        changeButton.title = "Change"
        needsDisplay = true
        changeButton.needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        detail = warning
        super.draw(dirtyRect)
        let hh = headerHeight(forWidth: bounds.width)
        let text = recording ? "Press new shortcut…" : AppSettings.shared.shortcut(for: id).display
        let f = recording ? Fluent.body : Fluent.font(14, .semibold)
        drawText(text, in: NSRect(x: bounds.width - 230, y: 0, width: 120, height: hh), font: f, color: recording ? Fluent.accent : Fluent.textPrimary, alignment: .right)
        if warning != nil {
            // Warning text is shown in the critical colour.
            let tw = textWidth(bounds.width)
            let th = measure(title, Fluent.body, tw)
            let dh = measure(warning!, Fluent.caption, tw)
            let y = round(hh / 2 - (th + 2 + dh) / 2) + th + 2
            Fluent.cardBackground.setFill(); NSRect(x: textLeft, y: y, width: tw, height: dh + 2).fill()
            draw(warning!, Fluent.caption, NSColor(hex: 0xC42B1C), NSRect(x: textLeft, y: y, width: tw, height: dh + 2))
        }
    }
}

/// "About this app" block.
final class AboutView: FluentView {
    private let diagButton = FluentButton(style: .standard, title: "Copy diagnostics")
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 170))
        diagButton.action = { OutputService.copy(text: Permissions.diagnostics()) }
        addSubview(diagButton)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        diagButton.frame = NSRect(x: 28, y: 116, width: diagButton.intrinsicWidth + 4, height: 32)
    }
    override func draw(_ dirtyRect: NSRect) {
        drawText("About this app", at: NSPoint(x: 28, y: 28), font: Fluent.font(14, .semibold), color: Fluent.textPrimary)
        drawText("\(AppInfo.name) \(AppInfo.versionWithBuild)", at: NSPoint(x: 28, y: 58), font: Fluent.body, color: Fluent.textPrimary)
        drawText("A native macOS screenshot, text-capture, clipboard tool.", at: NSPoint(x: 28, y: 84), font: Fluent.caption, color: Fluent.textSecondary)
    }
}
