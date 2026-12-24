import AppKit

/// The clipboard history interface. The same view (and the same stored history) is used in the floating panel
/// opened with the shortcut and inside the main window.
///
/// Top row: Search, Emoji & Symbols, Image Playground, Writing Tools, ··· (Select Mode, Clear Entire History,
/// Clipboard Settings) and, in the floating panel, Close. Below: the search field (when open), the Select-mode bar
/// (when on), a notice (permissions), then the scrolling tiles.
final class ClipboardView: NSView, NSTextFieldDelegate {
    enum Presentation { case floating, embedded }
    enum Focus: Equatable { case list, search, control(Int) }

    let presentation: Presentation
    var theme: ClipTheme { didSet { applyTheme() } }

    // Hooks supplied by the floating panel controller / main window.
    var onClose: (() -> Void)?
    var onPaste: (([ClipItem], Bool) -> Void)?
    var onOpenInEditor: ((ClipItem) -> Void)?
    var onOpenSettings: (() -> Void)?
    var onEmoji: (() -> Void)?
    var onImagePlayground: ((ClipItem?) -> Void)?
    var onTextExtractor: (() -> Void)?
    /// Runs a modal step (alert) without the floating panel closing underneath it.
    var runModal: ((() -> Void) -> Void)?

    private var store: ClipStore { .shared }

    private let searchButton = ClipIconButton(glyph: .search, tooltip: "Search clipboard history")
    private let emojiButton = ClipIconButton(glyph: .emoji, tooltip: "Emoji & Symbols")
    private let imageButton = ClipIconButton(glyph: .imagePlayground, tooltip: "Image Playground")
    /// Text Extractor: the panel gets out of the way, and comes back with the text in a new tile.
    private let textButton = ClipIconButton(glyph: .ocr, tooltip: "Text extractor")
    private let intelligenceButton = ClipIconButton(glyph: .intelligence, tooltip: "AI")
    private let moreButton = ClipIconButton(glyph: .more, tooltip: "More")
    private let closeButton = ClipIconButton(glyph: .close, tooltip: "Close (Esc)")

    private let searchBox = ClipSearchBox()
    private let writeBox = ClipWriteBox()
    var isWriting: Bool { writeBox.busy }
    private(set) var writeActive = false
    private var writeSourceID: UUID?
    private var writeTask: Task<Void, Never>?
    /// The newest tile Write produced (for Paste Result).
    private var writeResultID: UUID? { didSet { writeBox.hasResult = writeResultID != nil } }
    private let selectAllButton = ClipIconButton(glyph: .selectMode, title: "All", tooltip: "Select all")
    private let pasteAllButton = ClipIconButton(glyph: .clipboard, title: "Paste", tooltip: "Paste all selected, in order")
    private let deleteSelectedButton = ClipIconButton(glyph: .trash, tooltip: "Delete selected")
    private let cancelSelectButton = ClipIconButton(glyph: .close, tooltip: "Cancel selection")
    private let noticeButton = ClipIconButton(glyph: .settings, title: "Open", tooltip: nil)

    private let scroll = NSScrollView()
    let list = ClipListView()

    private(set) var searchActive = false
    private(set) var selectMode = false
    private var query = ""
    /// Right after the floating clipboard opens, typing searches. Any other action ends that: a search started by
    /// typing closes, and only the Search button or ⌘F opens search again.
    private(set) var typeToSearch = true
    /// The open search was started by typing (rather than the Search button or ⌘F).
    private var searchFromTyping = false
    /// Thin strips along the floating panel's edges and corners: they show the resize pointer and stretch the panel.
    private var resizeHandles: [ClipResizeHandle] = []
    private(set) var focus: Focus = .list { didSet { focusChanged() } }
    private var notice: (text: String, button: String, action: () -> Void)?

    init(presentation: Presentation, theme: ClipTheme) {
        self.presentation = presentation
        self.theme = theme
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 600))
        for b in allToolbarButtons + selectButtons + [noticeButton] { addSubview(b) }
        if presentation == .floating {
            addSubview(closeButton)
            resizeHandles = ClipResizeHandle.Edges.all.map { ClipResizeHandle(edges: $0) }
        }
        searchButton.action = { [weak self] in self?.toggleSearch() }
        emojiButton.action = { [weak self] in self?.onEmoji?() }
        imageButton.action = { [weak self] in self?.onImagePlayground?(self?.focusedItem) }
        textButton.action = { [weak self] in self?.onTextExtractor?() }
        intelligenceButton.action = { [weak self] in self?.toggleWrite() }
        moreButton.action = { [weak self] in self?.showGlobalMenu() }
        closeButton.action = { [weak self] in self?.onClose?() }
        selectAllButton.action = { [weak self] in self?.selectAll() }
        pasteAllButton.action = { [weak self] in self?.pasteSelected() }
        deleteSelectedButton.action = { [weak self] in self?.deleteSelected() }
        cancelSelectButton.action = { [weak self] in self?.setSelectMode(false) }
        noticeButton.action = { [weak self] in self?.notice?.action() }

        searchBox.field.delegate = self
        searchBox.onClear = { [weak self] in self?.clearSearch() }
        searchBox.isHidden = true
        addSubview(searchBox)
        writeBox.field.delegate = self
        writeBox.onSend = { [weak self] in self?.submitWrite() }
        writeBox.onClose = { [weak self] in self?.closeWrite() }
        writeBox.onPasteResult = { [weak self] in
            guard let self, let id = self.writeResultID, let it = self.store.item(id) else { NSSound.beep(); return }
            self.paste([it], plain: false)
        }
        writeBox.isHidden = true
        addSubview(writeBox)
        #if arch(x86_64) || MODEL_AI
        writeBox.onStop = { [weak self] in self?.stopWrite() }
        writeBox.onPickModel = { [weak self] in self?.showModels(below: $0) }
        writeBox.onPickAction = { [weak self] in self?.showActions(below: $0) }
        NotificationCenter.default.addObserver(self, selector: #selector(aiConfigChanged), name: .aiConfigChanged, object: nil)
        #endif

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = list
        scroll.contentView.postsBoundsChangedNotifications = true
        list.owner = self
        list.singleClickPastes = presentation == .floating
        addSubview(scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(historyChanged), name: .clipboardHistoryChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged), name: .settingsChanged, object: nil)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Clipboard history")
        applyTheme()
        reloadData()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { presentation == .floating }

    /// Where the Emoji button is, in this view's coordinates (the emoji picker opens under it).
    var emojiButtonFrame: NSRect { emojiButton.frame }
    /// Where `item`'s tile is, in this view's coordinates, clipped to the visible list (nil if not in view).
    func tileFrame(for item: ClipItem) -> NSRect? {
        guard let t = list.tileView(item.id) else { return nil }
        let r = convert(t.bounds, from: t).intersection(convert(scroll.contentView.bounds, from: scroll.contentView))
        return r.isEmpty ? nil : r
    }

    private var allToolbarButtons: [ClipIconButton] { [searchButton, textButton, emojiButton, imageButton, intelligenceButton, moreButton] }
    /// The top row as shown: the AI button whenever its setting is on (grayed out where Apple Intelligence can't be
    /// used); Text Extractor only on the floating panel (the main window has it in its own toolbar, just above).
    private var toolbarButtons: [ClipIconButton] {
        allToolbarButtons.filter { ($0 !== intelligenceButton || ClipWriter.isShown) && ($0 !== textButton || presentation == .floating) }
    }
    private var selectButtons: [ClipIconButton] { [selectAllButton, pasteAllButton, deleteSelectedButton, cancelSelectButton] }
    /// Keyboard order for Tab / arrows.
    private var controls: [ClipIconButton] {
        var c = toolbarButtons.filter { $0.isEnabled }
        if presentation == .floating { c.append(closeButton) }
        if selectMode { c += selectButtons }
        if notice != nil { c.append(noticeButton) }
        return c
    }

    var focusedItem: ClipItem? { list.focusedID.flatMap { id in list.items.first { $0.id == id } } }

    private func applyTheme() {
        appearance = theme.appearance
        for b in allToolbarButtons + selectButtons + [closeButton, noticeButton] { b.theme = theme }
        list.theme = theme
        searchBox.theme = theme
        writeBox.theme = theme
        needsDisplay = true
    }

    // MARK: Layout

    private var topInset: CGFloat { presentation == .floating ? 14 : 8 }

    override func layout() {
        super.layout()
        layoutResizeHandles()
        let w = bounds.width
        var y = topInset
        var x: CGFloat = 8
        let aiProblem = ClipWriter.unavailableReason
        textButton.isHidden = presentation != .floating
        textButton.tooltip = "Text extractor (\(AppSettings.shared.shortcut(for: .textExtractor).display))"
        intelligenceButton.isHidden = !ClipWriter.isShown
        intelligenceButton.isEnabled = aiProblem == nil
        intelligenceButton.tooltip = aiProblem.map { "AI is unavailable. \($0) What's needed is in Settings." } ?? "AI"
        intelligenceButton.isToggled = writeActive
        // Emoji & Symbols types into the app you were in, which needs Accessibility: greyed out until it's allowed.
        emojiButton.isEnabled = ClipPaster.canPostKeystrokes
        emojiButton.tooltip = ClipPaster.canPostKeystrokes ? "Emoji & Symbols"
            : Permissions.needs(.accessibility)
        // Greyed out where macOS can't run it, with the reason on hover (no pop-up when clicked).
        let playground = ClipNative.imagePlaygroundAvailable
        imageButton.isEnabled = playground
        imageButton.tooltip = playground ? "Image Playground"
            : "Image Playground isn't available on this Mac. It needs macOS 15.1 or later on a Mac that supports Apple Intelligence, with Apple Intelligence turned on."
        for b in toolbarButtons.dropLast() { b.frame = NSRect(x: x, y: y, width: 36, height: 34); x += 38 }
        if presentation == .floating {
            closeButton.frame = NSRect(x: w - 44, y: y, width: 36, height: 34)
            moreButton.frame = NSRect(x: w - 82, y: y, width: 36, height: 34)
        } else {
            moreButton.frame = NSRect(x: w - 44, y: y, width: 36, height: 34)
        }
        y += 40
        searchBox.isHidden = !searchActive
        if searchActive {
            searchBox.frame = NSRect(x: 10, y: y, width: w - 20, height: 32)
            y += 40
        }
        writeBox.isHidden = !writeActive
        if writeActive {
            let h = writeBox.height(forWidth: w - 20)
            writeBox.frame = NSRect(x: 10, y: y, width: w - 20, height: h)
            y += h + 2
        }
        headerY = y
        for b in selectButtons { b.isHidden = !selectMode }
        if selectMode {
            var rx = w - 8
            for b in [cancelSelectButton, deleteSelectedButton, pasteAllButton, selectAllButton] {
                let bw = b.title == nil ? 34 : b.preferredWidth
                rx -= bw
                b.frame = NSRect(x: rx, y: y, width: bw, height: 32)
                rx -= 2
            }
        }
        y += 34
        noticeButton.isHidden = notice == nil
        if let n = notice {
            let tw = w - 20 - 16 - noticeButton.preferredWidth - 8
            let th = ceil((n.text as NSString).boundingRect(with: NSSize(width: tw, height: 400), options: [.usesLineFragmentOrigin], attributes: [.font: Fluent.font(12)]).height)
            noticeRect = NSRect(x: 10, y: y, width: w - 20, height: max(40, th + 16))
            noticeButton.title = n.button
            noticeButton.frame = NSRect(x: noticeRect.maxX - noticeButton.preferredWidth - 6, y: round(noticeRect.midY - 15), width: noticeButton.preferredWidth, height: 30)
            y = noticeRect.maxY + 8
        } else {
            noticeRect = .zero
        }
        scroll.frame = NSRect(x: 10, y: y, width: w - 20, height: max(40, bounds.height - y - 10))
        list.relayout()
    }

    private var headerY: CGFloat = 0
    private var noticeRect: NSRect = .zero

    @objc private func scrolled() {
        list.layoutVisible()
        ClipFullText.shared.later()
    }

    override func draw(_ dirtyRect: NSRect) {
        if presentation == .embedded {
            theme.embeddedBackground.setFill(); bounds.fill()
        } else {
            // Grab handle at the top centre (as in the newer Windows panel); the whole top area moves the panel.
            theme.secondary.withAlphaComponent(0.5).setFill()
            NSBezierPath(roundedRect: NSRect(x: bounds.midX - 18, y: 5, width: 36, height: 4), xRadius: 2, yRadius: 2).fill()
        }
        let title: String
        if writeActive {
            title = "AI \u{2014} works on the selected tile"
        } else if selectMode {
            title = list.selection.isEmpty ? "Select items" : "\(list.selection.count) selected"
        } else if searchActive && !query.isEmpty {
            title = list.items.count == 1 ? "1 match" : "\(list.items.count) matches"
        } else {
            title = "Clipboard"
        }
        drawText(title, in: NSRect(x: 14, y: headerY, width: bounds.width - 28, height: 32), font: Fluent.font(14, .semibold), color: theme.text)
        if let n = notice {
            let p = NSBezierPath(roundedRect: noticeRect, xRadius: 6, yRadius: 6)
            (theme.dark ? NSColor(hex: 0x3A3320) : NSColor(hex: 0xFFF4CE)).setFill(); p.fill()
            theme.tileStroke.setStroke(); p.stroke()
            let tr = NSRect(x: noticeRect.minX + 10, y: noticeRect.minY + 8, width: noticeButton.frame.minX - noticeRect.minX - 16, height: noticeRect.height - 16)
            (n.text as NSString).draw(with: tr, options: [.usesLineFragmentOrigin], attributes: [.font: Fluent.font(12), .foregroundColor: theme.text])
        }
        if list.items.isEmpty {
            let msg = searchActive && !query.isEmpty ? "Nothing matches \u{201C}\(query)\u{201D}." :
                "Copied text, images, links and files appear here.\nPin the ones you use often."
            let ps = NSMutableParagraphStyle(); ps.alignment = .center
            let r = NSRect(x: 24, y: scroll.frame.minY + 40, width: bounds.width - 48, height: 60)
            (msg as NSString).draw(with: r, options: [.usesLineFragmentOrigin], attributes: [.font: Fluent.font(13), .foregroundColor: theme.secondary, .paragraphStyle: ps])
        }
    }

    // MARK: Data

    @objc private func historyChanged() { reloadData() }
    @objc private func settingsChanged() {
        theme = presentation == .floating ? ClipTheme.floating() : .light
        if writeActive && !ClipWriter.isOffered { closeWrite() }
        refreshNotice()
        needsLayout = true
    }

    func reloadData() {
        let items = searchActive ? store.search(query) : store.items
        list.highlightTerms = searchActive ? query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init) : []
        list.dragEnabled = !searchActive && !selectMode
        list.selection.keepOnly(Set(store.items.map { $0.id }))
        list.reload(items)
        if list.index(of: list.focusedID) == nil { list.focusedID = items.first?.id }
        refreshNotice()
        needsLayout = true
        needsDisplay = true
    }

    /// Called each time the view is shown: plain list, first entry focused.
    func prepareForShow() {
        if writeActive { closeWrite() }
        if selectMode { setSelectMode(false) }
        if searchActive { closeSearch() }
        typeToSearch = true
        searchFromTyping = false
        theme = presentation == .floating ? ClipTheme.floating() : .light
        reloadData()
        list.focusedID = list.items.first?.id
        focus = .list
        scroll.contentView.scroll(to: .zero)
        list.layoutVisible()
    }

    /// Chooses the newest tile (it's below any pinned ones), so Enter pastes it.
    func focusNewest() {
        guard let item = list.items.first(where: { !$0.pinned }) else { return }
        list.focusedID = item.id
        list.scrollToFocused()
    }

    private func refreshNotice() {
        var n: (String, String, () -> Void)?
        if !ClipboardFeature.shared.isOn {
            n = ("Clipboard history is off, so new copies aren't recorded.", "Turn On", {
                AppSettings.shared.clipboardEnabled = true
            })
        } else if let text = ClipboardMonitor.shared.accessDescription, ClipboardMonitor.shared.privacyBlocked || !ClipboardFeature.shared.pasteboardNoticeDismissed {
            n = (text, "Settings", { [weak self] in
                ClipboardFeature.shared.pasteboardNoticeDismissed = true
                self?.refreshNotice()
                if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security") { NSWorkspace.shared.open(u) }
            })
        } else if !ClipPaster.canPostKeystrokes && !ClipboardFeature.shared.accessibilityNoticeDismissed {
            n = ("To paste straight into other apps, allow \(AppInfo.name) in Accessibility. Until then, a chosen item is copied and you press ⌘V.", "Allow", { [weak self] in
                ClipboardFeature.shared.accessibilityNoticeDismissed = true
                ClipPaster.requestAccess()
                self?.refreshNotice()
            })
        }
        let changed = (notice?.text != n?.0)
        notice = n.map { (text: $0.0, button: $0.1, action: $0.2) }
        if changed { needsLayout = true; needsDisplay = true }
    }

    // MARK: Actions

    func paste(_ items: [ClipItem], plain: Bool) {
        guard !items.isEmpty else { return }
        onPaste?(items, plain)
    }

    func togglePin(_ item: ClipItem) { store.togglePin(item.id) }

    func moveItem(_ item: ClipItem, toSectionIndex idx: Int) { store.move(item.id, toSectionIndex: idx) }

    func listFocused() {
        focus = .list
        if ClipboardPanelController.shared.writingToolsActive { return }
        window?.makeFirstResponder(self)
    }

    func selectionChanged() {
        pasteAllButton.isEnabled = !list.selection.isEmpty
        deleteSelectedButton.isEnabled = !list.selection.isEmpty
        needsDisplay = true
    }

    func showItemMenu(_ item: ClipItem, anchor: NSView) {
        var items: [FluentMenuItem] = []
        items.append(FluentMenuItem(glyph: .clipboard, title: "Paste", shortcut: "Enter") { [weak self] in self?.paste([item], plain: false) })
        if item.offersPlainTextPaste {
            items.append(FluentMenuItem(glyph: .plainText, title: "Paste as Plain Text") { [weak self] in self?.paste([item], plain: true) })
        }
        items.append(FluentMenuItem(glyph: .copy, title: "Copy to Clipboard") { ClipboardMonitor.shared.restore(item) })
        items.append(.separator)
        items.append(FluentMenuItem(glyph: item.pinned ? .pin : .pinFilled, title: item.pinned ? "Unpin" : "Pin") { [weak self] in self?.togglePin(item) })
        if !item.pinned && store.history.first?.id != item.id {
            items.append(FluentMenuItem(glyph: .sendToTop, title: "Send to Top") { [weak self] in self?.store.sendToTop(item.id) })
        }
        if item.kind == .image {
            items.append(FluentMenuItem(glyph: .pen, title: "Open in \(AppInfo.name) Editor") { [weak self] in self?.onOpenInEditor?(item) })
        }
        if item.hasPlainText && item.kind != .files {
            if ClipWriter.isOffered {
                items.append(FluentMenuItem(glyph: .intelligence, title: "AI\u{2026}") { [weak self] in self?.openWrite(source: item) })
            }
        }
        items.append(.separator)
        items.append(FluentMenuItem(glyph: .trash, title: "Delete") { [weak self] in self?.store.delete([item.id]) })
        FluentMenu.show(items, below: anchor, alignLeft: anchor.frame.width < 2, dark: theme.dark)
    }

    private func showGlobalMenu() {
        let items: [FluentMenuItem] = [
            FluentMenuItem(glyph: .selectMode, title: selectMode ? "Leave Select Mode" : "Select Mode") { [weak self] in
                guard let self else { return }
                self.setSelectMode(!self.selectMode)
            },
            FluentMenuItem(glyph: .trash, title: "Clear Entire History…") { [weak self] in self?.clearAll() },
            .separator,
            FluentMenuItem(glyph: .settings, title: "Clipboard Settings") { [weak self] in self?.onOpenSettings?() },
        ]
        FluentMenu.show(items, below: moreButton, alignLeft: false, dark: theme.dark)
    }

    func clearAll() {
        guard !store.items.isEmpty else { return }
        guard AppSettings.shared.clipboardConfirmClear else { store.clearAll(); return }
        let count = store.items.count, pins = store.pinnedCount
        let ask = { [weak self] in
            let a = NSAlert()
            a.messageText = "Clear all clipboard history?"
            a.informativeText = "This removes all \(count) item\(count == 1 ? "" : "s")" + (pins > 0 ? ", including \(pins) pinned" : "") + ". It can't be undone."
            a.addButton(withTitle: "Clear All")
            a.addButton(withTitle: "Cancel")
            a.buttons.first?.hasDestructiveAction = true
            a.showsSuppressionButton = true
            a.suppressionButton?.title = "Don't ask again"
            if a.runModal() == .alertFirstButtonReturn {
                if a.suppressionButton?.state == .on { AppSettings.shared.clipboardConfirmClear = false }
                self?.store.clearAll()
            }
        }
        if let runModal { runModal(ask) } else { ask() }
    }

    // MARK: Search

    private func toggleSearch() { if searchActive { closeSearch() } else { openSearch() } }

    func openSearch() {
        if writeActive { closeWrite() }
        searchFromTyping = false
        searchActive = true
        needsLayout = true
        layoutSubtreeIfNeeded()
        focus = .search
    }

    /// Fills the search box (screenshots / tests).
    func searchFor(_ text: String) {
        if !searchActive { openSearch() }
        searchBox.field.stringValue = text
        query = text
        reloadData()
        list.focusedID = list.items.first?.id
    }

    private func clearSearch() {
        searchBox.field.stringValue = ""
        query = ""
        reloadData()
        focus = .search
    }

    func closeSearch() {
        searchActive = false
        searchFromTyping = false
        query = ""
        searchBox.field.stringValue = ""
        reloadData()
        focus = .list
    }

    func controlTextDidChange(_ obj: Notification) {
        if (obj.object as AnyObject?) === writeBox.field {
            writeBox.status = nil
            #if arch(x86_64) || MODEL_AI
            writeBox.note = nil
            #endif
            return
        }
        query = searchBox.field.stringValue
        reloadData()
        list.focusedID = list.items.first?.id
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if control === writeBox.field {
            switch sel {
            case #selector(NSResponder.insertNewline(_:)): submitWrite(); return true
            case #selector(NSResponder.cancelOperation(_:)):
                #if arch(x86_64) || MODEL_AI
                if writeBox.busy { stopWrite(); return true }
                #endif
                closeWrite(); return true
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)): focus = .list; return true
            default: return false
            }
        }
        switch sel {
        case #selector(NSResponder.moveDown(_:)):
            focus = .list
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if let it = focusedItem { paste([it], plain: false) }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if query.isEmpty { closeSearch() } else { clearSearch() }
            return true
        case #selector(NSResponder.insertTab(_:)):
            focus = .list
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            focus = .control(controls.count - 1)
            return true
        default:
            return false
        }
    }

    // MARK: Select mode

    func setSelectMode(_ on: Bool) {
        if on && writeActive { closeWrite() }
        selectMode = on
        list.selectMode = on
        list.selection.clear()
        list.selectAnchor = nil
        list.dragEnabled = !on && !searchActive
        selectionChanged()
        list.relayout()
        list.refreshTiles()
        needsLayout = true
        needsDisplay = true
        if !on, case .control = focus { focus = .list }
    }

    private func selectAll() {
        list.selection.selectAll(list.items.map { $0.id })
        list.refreshTiles()
        selectionChanged()
    }

    private func pasteSelected() {
        let ids = list.selection.order
        let items = ids.compactMap { id in store.item(id) }
        guard !items.isEmpty else { NSSound.beep(); return }
        setSelectMode(false)
        paste(items, plain: false)
    }

    private func deleteSelected() {
        let ids = list.selection.order
        guard !ids.isEmpty else { return }
        store.delete(ids)
        list.selection.clear()
        selectionChanged()
    }

    // MARK: Write (Apple's on-device model)

    private func toggleWrite() { if writeActive { closeWrite() } else { openWrite(source: nil) } }

    /// Pictures count too: the AI works on the text that's read from them.
    private static func isWritable(_ it: ClipItem) -> Bool { it.kind == .image || (it.hasPlainText && it.kind != .files) }

    /// The text of a tile; for a picture, the text in it (read on this Mac, as Text Extractor does).
    private func sourceText(of item: ClipItem) async -> String? {
        guard item.kind == .image else { return store.plainText(of: item) }
        guard let img = store.image(of: item) else { return nil }
        let lines = (try? await OCREngine.recognize(img, technical: false, sourceScale: 2)) ?? []
        return OCREngine.format(lines, mode: .region, technical: false)
    }
    private static func noText(_ item: ClipItem) -> String { item.kind == .image ? "No text was found in this picture." : "Select a text or picture tile to work on." }

    /// The result as a new tile at the top of history. The clipboard itself isn't changed, and the selection stays on
    /// the original tile, so pressing Enter again retries the same text.
    private func addResult(_ editor: TileEditor) {
        guard let added = store.add(editor.snapshot(), sourceApp: Bundle.main.bundleIdentifier) else { return }
        writeResultID = added.id
        scroll.contentView.scroll(to: .zero)
        list.layoutVisible()
    }

    private func editor(for item: ClipItem, text: String, request: String) -> TileEditor {
        TileEditor(text: text, rich: store.snapshot(of: item).rich, request: request) { [store] in
            // The newest picture, or the tile's own.
            (item.kind == .image ? item : store.items.filter { $0.kind == .image }.max { $0.created < $1.created })
                .flatMap { store.image(of: $0) }.map { NSImage(cgImage: $0, size: NSSize(width: CGFloat($0.width) / 2, height: CGFloat($0.height) / 2)) }
        }
    }

    /// Opens the Write box. It always works on the selected tile (`source` selects that tile first).
    func openWrite(source: ClipItem?) {
        guard ClipWriter.isOffered else { NSSound.beep(); return }
        #if arch(x86_64) || MODEL_AI
        // No model yet: straight to where one is set up.
        if AIStore.shared.config.profiles.isEmpty {
            onOpenSettings?()
            MainWindowController.shared?.root.settings.scrollToCard(titled: AISettings.firstCard)
            return
        }
        writeBox.modelName = writeProfile?.name ?? ""
        writeBox.note = nil
        #endif
        writeResultID = nil
        if searchActive { closeSearch() }
        if selectMode { setSelectMode(false) }
        writeActive = true
        list.writeMode = true
        if let source { list.focusedID = source.id }
        setWriteSource(focusedItem)
        needsLayout = true
        needsDisplay = true
        layoutSubtreeIfNeeded()
        window?.makeKey()
        window?.makeFirstResponder(writeBox.field)
    }

    func closeWrite() {
        #if arch(x86_64) || MODEL_AI
        if writeBox.busy { stopWrite() }
        #endif
        writeActive = false
        list.writeMode = false
        list.writeSourceID = nil
        list.refreshTiles()
        needsLayout = true
        needsDisplay = true
        focus = .list
    }

    /// A tile clicked while Write is open is selected, and Write works on it.
    func chooseWriteSource(_ item: ClipItem) {
        list.focusedID = item.id
        setWriteSource(item)
        window?.makeFirstResponder(writeBox.field)
    }

    /// The selection moved (arrow keys): Write follows it.
    func listFocusMoved() {
        if writeActive { setWriteSource(focusedItem) }
        // Siri's "what's on screen" follows the selected tile (floating clipboard only).
        if presentation == .floating, window?.isVisible == true { ClipSiriBridge.selectionChanged(list.focusedID, window: window) }
    }

    private func setWriteSource(_ item: ClipItem?) {
        let usable = item.flatMap { Self.isWritable($0) ? $0 : nil }
        writeSourceID = usable?.id
        list.writeSourceID = usable?.id
        list.refreshTiles()
        writeBox.status = item != nil && usable == nil ? "The selected tile has no text. Select a text or picture tile." : ClipWriter.unavailableReason
        writeBox.sourcePreview = usable.map { p in
            let flat = p.kind == .image ? "the text in this picture" : p.preview.replacingOccurrences(of: "\n", with: " ")
            return flat.count > 48 ? String(flat.prefix(48)) + "\u{2026}" : flat
        }
    }

    private func submitWrite() {
        let request = writeBox.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !writeBox.busy else { return }
        guard !request.isEmpty else { NSSound.beep(); return }
        guard let id = writeSourceID, let item = store.item(id) else {
            NSSound.beep(); writeBox.status = "Select a text or picture tile to work on."; return
        }
        if let why = ClipWriter.unavailableReason { NSSound.beep(); writeBox.status = why; return }
        #if arch(x86_64) || MODEL_AI
        writeWithModel(request, on: item)
        #else
        writeBox.status = nil
        writeBox.busy = true
        writeTask = Task { @MainActor [weak self] in
            do {
                guard let self else { return }
                guard let text = await self.sourceText(of: item), !text.isEmpty else {
                    self.writeBox.busy = false
                    NSSound.beep(); self.writeBox.status = Self.noText(item); return
                }
                DebugLog.write("ai: request \"\(request)\" on tile \(id): \"\(text.prefix(200))\"")
                let editor = self.editor(for: item, text: text, request: request)
                if editor.isForTools {
                    let calls = try await ClipWriter.format(request: request, on: text, editor: editor)
                    DebugLog.write("ai: tools \(calls.map { "\($0.name) \($0.args)" })")
                } else {
                    let result = try await ClipWriter.run(request: request, on: text, picture: item.kind == .image)
                    DebugLog.write("ai: result \"\(result.prefix(200))\"")
                    guard !result.isEmpty else { self.writeBox.busy = false; self.writeBox.status = "The model returned nothing. Try rewording the request."; return }
                    editor.replaceWords(result)
                }
                self.writeBox.busy = false
                if !editor.done.isEmpty { self.addResult(editor) }
                self.writeBox.status = editor.notes.isEmpty ? nil : editor.notes.joined(separator: " ")
                // Leave the request in place, selected, so it can be tweaked and tried again.
                self.window?.makeFirstResponder(self.writeBox.field)
                self.writeBox.field.currentEditor()?.selectAll(nil)
                if let subject = editor.drawings.first, ClipNative.imagePlaygroundAvailable {
                    ClipNative.showImagePlayground(idea: subject) { [weak self] url in
                        guard let url, let img = NSImage(contentsOf: url) else { return }
                        editor.add(picture: img)
                        self?.addResult(editor)
                    }
                }
            } catch {
                guard let self else { return }
                self.writeBox.busy = false
                self.writeBox.status = ClipWriter.message(for: error)
            }
        }
        #endif
    }

    #if arch(x86_64) || MODEL_AI
    // MARK: Write on Intel Macs (a model the person set up)

    /// The model picked in the box, or the main one.
    private var writeProfile: AIProfile? {
        let c = AIStore.shared.config
        return c.profile(c.lastProfile) ?? c.profiles.first
    }

    @objc private func aiConfigChanged() {
        writeBox.modelName = writeProfile?.name ?? ""
        if writeActive && AIStore.shared.config.profiles.isEmpty { closeWrite() }
    }

    private func showModels(below view: NSView) {
        let c = AIStore.shared.config
        var items = c.profiles.map { p in
            FluentMenuItem(glyph: nil, title: p.name, selected: p.id == writeProfile?.id) { AIStore.shared.update { $0.lastProfile = p.id } }
        }
        items.append(.separator)
        items.append(FluentMenuItem(glyph: .settings, title: "Model Settings…") { [weak self] in
            self?.onOpenSettings?()
            MainWindowController.shared?.root.settings.scrollToCard(titled: AISettings.firstCard)
        })
        FluentMenu.show(items, below: view, dark: theme.dark)
    }

    private func showActions(below view: NSView) {
        let items = AIStore.shared.config.actions.prefix(20).enumerated().map { i, a in
            FluentMenuItem(glyph: nil, title: a.name, shortcut: i < 9 ? "\u{2318}\(i + 1)" : nil) { [weak self] in self?.runAction(a) }
        }
        guard !items.isEmpty else { writeBox.note = "There are no saved actions. Add one in Settings."; return }
        FluentMenu.show(items, below: view, dark: theme.dark)
    }

    private func runAction(_ a: AIAction) {
        guard !writeBox.busy else { return }
        guard let id = writeSourceID, let item = store.item(id) else {
            NSSound.beep(); writeBox.status = "Select a text or picture tile to work on."; return
        }
        writeWithModel(a.prompt, on: item, profile: a.model, temperature: a.temperature)
    }

    private func stopWrite() {
        writeTask?.cancel()
        writeTask = nil
        writeBox.busy = false
        writeBox.progress = nil
        writeBox.note = "Stopped."
        if writeActive { window?.makeFirstResponder(writeBox.field) }
    }

    private func writeWithModel(_ request: String, on item: ClipItem, profile: String = "", temperature: Double = AIRules.balanced) {
        let c = AIStore.shared.config
        let chain = c.chain(c.profile(profile) != nil ? profile : writeProfile?.id ?? "")
        writeBox.status = nil
        writeBox.note = nil
        writeBox.progress = nil
        writeBox.busy = true
        let started = Date()
        var latest = AIRunner.Progress(phase: .connecting)
        var reading = item.kind == .image
        func show(_ box: ClipWriteBox) {
            let what: String
            switch latest.phase {
            case .connecting: what = reading ? "Reading the picture\u{2026}" : "Connecting\u{2026}"
            case .loading: what = "Loading the model\u{2026}"
            case .thinking: what = "Thinking\u{2026}"
            case .writing: what = "Writing\u{2026}"
            }
            let s = Int(Date().timeIntervalSince(started))
            let clock = s < 60 ? "\(s) s" : String(format: "%d:%02d", s / 60, s % 60)
            box.progress = "\(what) \(clock)  \(latest.preview.isEmpty ? latest.model : latest.preview)"
        }
        let clock = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] t in
            if let self, self.writeBox.busy { show(self.writeBox) } else { t.invalidate() }
        }
        writeTask = Task { @MainActor [weak self] in
            defer { clock.invalidate() }
            do {
                let text = await self?.sourceText(of: item) ?? ""
                reading = false
                guard let editor = self?.editor(for: item, text: text, request: request) else { return }
                let tools = editor.isForTools
                // A picture without text can still be shown to a model that sees.
                guard !text.isEmpty || (item.kind == .image && !tools) else { throw AIFailure(Self.noText(item)) }
                let report: AIRunner.Report = { p in
                    latest = p
                    if let self, self.writeBox.busy { show(self.writeBox) }
                }
                let r: AIRunner.Answer
                if tools {
                    r = try await AIRunner.format(chain: chain, instruction: request, editor: editor, text: text, temperature: temperature, report: report)
                } else {
                    r = try await AIRunner.transform(chain: chain, instruction: request, text: text, temperature: temperature,
                                                     picture: item.kind == .image ? self?.store.image(of: item) : nil, report: report)
                    editor.replaceWords(r.text)
                }
                guard let self, !Task.isCancelled else { return }
                self.writeBox.busy = false
                self.addResult(editor)
                self.writeBox.note = r.note.isEmpty ? nil : r.note
                guard self.writeActive else { return }
                self.window?.makeFirstResponder(self.writeBox.field)
                self.writeBox.field.currentEditor()?.selectAll(nil)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.writeBox.busy = false
                self.writeBox.status = error.localizedDescription
            }
        }
    }
    #endif

    /// A request typed in the AI box for the tile at `index`, for pictures.
    func showSampleRequest(_ request: String, on index: Int) {
        guard index < store.items.count else { return }
        list.focusedID = store.items[index].id
        setWriteSource(store.items[index])
        writeBox.field.stringValue = request
    }

    #if arch(x86_64) || MODEL_AI
    /// Sample states of the AI box, for pictures.
    func showSampleWrite(_ state: String) {
        if state.contains("live") {     // a real request, to the pretend server in tests/fake-ai.py
            AIStore.shared.update { $0.profiles[0].endpoint = "http://localhost:18434/v1"; $0.profiles[0].model = "fake-model" }
            writeBox.field.stringValue = "shout"
            if state.contains("picture"), let pic = store.items.first(where: { $0.kind == .image }) { chooseWriteSource(pic) }
            if state.contains("format") { AIStore.shared.update { $0.profiles[0].model = "tool-user" }; writeBox.field.stringValue = "Make it Georgia" }
            submitWrite()
        }
        if state.contains("busy") { writeBox.busy = true; writeBox.progress = "Writing\u{2026} 3 s  \u{2026}the launch is on track for March 4" }
        if state.contains("error") { writeBox.status = "\u{201C}Qwen3 8B on my server\u{201D} can't be used. Nothing is answering at 192.168.0.20:11434. Check the port, that the AI server is running there, and that it accepts connections from other computers (Ollama, for example, needs OLLAMA_HOST=0.0.0.0)." }
        if state.contains("result") { writeResultID = store.items.first?.id; writeBox.note = "\u{201C}Qwen3 8B on my server\u{201D} couldn't be used, so \u{201C}Qwen3 1.7B\u{201D} answered." }
    }
    #endif

    // MARK: Typing to search

    /// A mouse click anywhere in the floating panel (from ClipboardPanel.sendEvent). Any click other than in the
    /// search box ends typing-to-search; outside the tiles it also closes a search that typing started. (A click on
    /// a tile in the results is part of the search: it pastes that result.)
    func panelMouseDown(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if searchActive, searchBox.convert(searchBox.bounds, to: self).contains(p) { return }
        typeToSearch = false
        if searchButton.convert(searchButton.bounds, to: self).contains(p) { searchFromTyping = false; return }
        if scroll.convert(scroll.bounds, to: self).contains(p) { return }
        if searchFromTyping && searchActive { closeSearch() }
    }

    /// Whether typing a letter in the clipboard (while it doesn't have the keyboard) should go to search.
    var typingSearches: Bool { searchActive || typeToSearch }

    // MARK: Resize edges (floating panel)

    private func layoutResizeHandles() {
        guard !resizeHandles.isEmpty else { return }
        let b = ClipResizeHandle.band, w = bounds.width, h = bounds.height
        for r in resizeHandles {
            let e = r.edges
            let x: CGFloat = e.contains(.left) ? 0 : e.contains(.right) ? w - b : b
            let width: CGFloat = e.contains(.left) || e.contains(.right) ? b : w - 2 * b
            // Flipped view: top is y = 0.
            let y: CGFloat = e.contains(.top) ? 0 : e.contains(.bottom) ? h - b : b
            let height: CGFloat = e.contains(.top) || e.contains(.bottom) ? b : h - 2 * b
            r.frame = NSRect(x: x, y: y, width: width, height: height)
        }
        // Always on top of everything else in the panel.
        if Array(subviews.suffix(resizeHandles.count)) != resizeHandles as [NSView] {
            for r in resizeHandles { addSubview(r, positioned: .above, relativeTo: nil) }
        }
    }

    // MARK: Keyboard

    private func focusChanged() {
        let cs = controls
        for (i, b) in cs.enumerated() { b.isFocused = focus == .control(i) }
        for b in allToolbarButtons + selectButtons + [closeButton, noticeButton] where !cs.contains(where: { $0 === b }) { b.isFocused = false }
        // While Write with Siri is editing a tile, that text keeps the keyboard.
        if ClipboardPanelController.shared.writingToolsActive { list.refreshTiles(); return }
        switch focus {
        case .search:
            window?.makeKey()
            window?.makeFirstResponder(searchBox.field)
        case .list:
            if window?.firstResponder !== self { window?.makeFirstResponder(self) }
            if list.focusedID == nil { list.focusedID = list.items.first?.id }
            list.scrollToFocused()
        case .control:
            if window?.firstResponder !== self { window?.makeFirstResponder(self) }
        }
        list.refreshTiles()
    }

    private func moveFocus(by d: Int) {
        guard !list.items.isEmpty else { return }
        let i = list.index(of: list.focusedID) ?? -1
        let n = max(0, min(list.items.count - 1, i + d))
        list.focusedID = list.items[n].id
        list.scrollToFocused()
    }

    private func tab(backwards: Bool) {
        // Order: controls..., search field (when open), list.
        var stops: [Focus] = controls.indices.map { .control($0) }
        if searchActive { stops.append(.search) }
        stops.append(.list)
        let cur = stops.firstIndex(of: focus) ?? (stops.count - 1)
        focus = stops[(cur + (backwards ? stops.count - 1 : 1)) % stops.count]
    }

    override func keyDown(with event: NSEvent) {
        ClipFullText.shared.close()
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.keyCode
        let typing = !mods.contains(.command) && (event.characters ?? "").unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
        // Moving around the tiles (outside a search) counts as another action: typing no longer starts a search.
        if !typing && !searchActive && key != 53 { typeToSearch = false }
        if key == 48 { tab(backwards: mods.contains(.shift)); return }       // Tab / Shift-Tab
        if key == 53 { escape(); return }                                     // Esc
        switch focus {
        case .control(let i):
            let cs = controls
            switch key {
            case 123: focus = .control(max(0, i - 1))                         // ←
            case 124: focus = .control(min(cs.count - 1, i + 1))              // →
            case 125: focus = searchActive ? .search : .list                  // ↓
            case 36, 76, 49: if i < cs.count, cs[i].isEnabled { cs[i].action?() }   // Enter / Space (not on a grayed-out button)
            default: super.keyDown(with: event)
            }
        case .list, .search:
            switch key {
            case 125: moveFocus(by: 1)                                        // ↓
            case 126:                                                         // ↑
                if (list.index(of: list.focusedID) ?? 0) == 0 { focus = searchActive ? .search : .control(0) } else { moveFocus(by: -1) }
            case 115: if let f = list.items.first { list.focusedID = f.id; list.scrollToFocused() }   // Home
            case 119: if let l = list.items.last { list.focusedID = l.id; list.scrollToFocused() }    // End
            case 36, 76:                                                      // Enter
                if selectMode { pasteSelected() } else if let it = focusedItem { paste([it], plain: mods.contains(.shift)) }
            case 49:                                                          // Space: check in Select mode (Shift: the range)
                if selectMode, let id = list.focusedID { list.toggleSelection(id, extend: mods.contains(.shift)) }
            case 51, 117:                                                     // Delete / Forward Delete: remove checked tiles
                if selectMode { deleteSelected() } else { super.keyDown(with: event) }
            default:
                if !mods.contains(.command), let ch = event.characters, !ch.isEmpty, ch.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }),
                   searchActive || typeToSearch {
                    // Typing starts a search (only until another action has been taken; then Search / ⌘F).
                    if !searchActive { openSearch(); searchFromTyping = true }
                    focus = .search
                    searchBox.field.stringValue += ch
                    controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
                    searchBox.field.currentEditor()?.selectedRange = NSRange(location: searchBox.field.stringValue.count, length: 0)
                } else {
                    super.keyDown(with: event)
                }
            }
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // ⌘V inside the clipboard pastes the selected tile (only while the clipboard has the keyboard).
        if mods == .command, event.charactersIgnoringModifiers == "v", focus == .list, window?.firstResponder === self, window?.isKeyWindow == true {
            if selectMode { pasteSelected() } else if let it = focusedItem { paste([it], plain: false) }
            return true
        }
        if mods == .command, event.charactersIgnoringModifiers == "f", window?.isKeyWindow == true {
            openSearch(); return true
        }
        #if arch(x86_64) || MODEL_AI
        // The saved actions, while the AI box is open.
        if mods == .command, writeActive, window?.isKeyWindow == true, let n = Int(event.charactersIgnoringModifiers ?? ""),
           (1...9).contains(n), n <= AIStore.shared.config.actions.count {
            runAction(AIStore.shared.config.actions[n - 1]); return true
        }
        #endif
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { escape() }

    /// ⌘V while the clipboard is open: paste the selected tile (or, in Select mode, the checked ones in order).
    func pasteFocused() {
        if selectMode { pasteSelected() } else if let it = focusedItem { paste([it], plain: false) }
    }

    private func escape() {
        if FluentMenu.isOpen { FluentMenu.dismiss(); return }
        #if arch(x86_64) || MODEL_AI
        if writeActive && writeBox.busy { stopWrite(); return }
        #endif
        if writeActive { closeWrite(); return }
        if selectMode { setSelectMode(false); return }
        if searchActive { closeSearch(); return }
        if case .control = focus { focus = .list; return }
        onClose?()
    }
}

/// Rounded search field with a magnifier and a clear button (Fluent text box).
final class ClipSearchBox: NSView {
    let field = NSTextField()
    private let clear = ClipIconButton(glyph: .close, tooltip: "Clear search")
    var onClear: (() -> Void)?
    var theme = ClipTheme.light { didSet { applyTheme() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Fluent.font(13.5)
        field.placeholderString = "Search"
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setAccessibilityLabel("Search clipboard history")
        addSubview(field)
        clear.action = { [weak self] in self?.onClear?() }
        addSubview(clear)
        applyTheme()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func applyTheme() {
        field.textColor = theme.text
        field.placeholderAttributedString = NSAttributedString(string: "Search", attributes: [.foregroundColor: theme.secondary, .font: Fluent.font(13.5)])
        clear.theme = theme
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let fh: CGFloat = 18
        field.frame = NSRect(x: 34, y: round(bounds.midY - fh / 2) - 1, width: bounds.width - 34 - 34, height: fh + 2)
        clear.frame = NSRect(x: bounds.width - 32, y: round(bounds.midY - 13), width: 28, height: 26)
    }

    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        theme.fieldFill.setFill(); p.fill()
        theme.tileStroke.setStroke(); p.stroke()
        // Accent underline while typing (Fluent text box focus).
        if window?.firstResponder === field.currentEditor() {
            theme.accent.setFill()
            NSRect(x: 1, y: bounds.height - 2, width: bounds.width - 2, height: 2).fill()
        }
        Glyph.search.draw(in: NSRect(x: 11, y: round(bounds.midY - 7.5), width: 15, height: 15), color: theme.secondary)
    }
}
