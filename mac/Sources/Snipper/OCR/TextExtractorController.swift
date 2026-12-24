import AppKit

/// Text Extractor, reproducing PowerToys' workflow (src/modules/PowerOCR, OverlayPage.xaml(.cs)):
/// frozen screenshot on every display, 0.4 black mask, accent 2 px selection border, toolbar at
/// top-centre (language, single line, table, settings, cancel) hidden while dragging, Shift moves the
/// selection, a click (< 3 px) copies the word under the pointer, Esc cancels. The recognised text
/// goes straight to the clipboard and the overlay closes - no editor. Then the clipboard panel opens with the text in
/// a new tile; SnipBoard's own windows stay away, also when one was open before.
final class TextExtractorController {
    static let shared = TextExtractorController()
    private var windows: [ExtractorWindow] = []
    /// The floating capture bar (camera, video, ..., text extractor, close) shown above the overlay.
    private var bar: OverlayToolbarWindow?
    var isActive: Bool { !windows.isEmpty }
    /// SnipBoard's windows that were open when this started: off the screen meanwhile (as for a snip), back on cancel.
    private var hiddenWindows: [NSWindow] = []
    /// The app being used, which gets the keyboard back at the end.
    private var previousApp: NSRunningApplication?
    private var wasInSnipBoard = false
    private var starting = false

    func begin() {
        guard !isActive, !starting else { return }
        // Shortcut pressed during a snip: switch the bar over to Text Extractor.
        if CaptureCoordinator.shared.isActive { CaptureCoordinator.shared.switchToTextExtractor(); return }
        guard Permissions.ensureScreenRecording() else { return }
        starting = true
        noteWhereWeWere()
        hiddenWindows = MainWindowController.allWindows.filter { $0.isVisible }
        let panelWasOpen = ClipboardPanelController.shared.isVisible
        ClipboardPanelController.shared.close()
        hiddenWindows.forEach { $0.orderOut(nil) }
        // Give them a moment to leave the screen before freezing it.
        DispatchQueue.main.asyncAfter(deadline: .now() + (panelWasOpen || !hiddenWindows.isEmpty ? 0.25 : 0.01)) {
            Task {
                let shots = try? await ScreenCaptureService.captureAllDisplays()
                await MainActor.run {
                    self.starting = false
                    if let shots { self.begin(withShots: shots) } else { self.cancel() }
                }
            }
        }
    }

    private func noteWhereWeWere() {
        let front = NSWorkspace.shared.frontmostApplication
        wasInSnipBoard = front?.bundleIdentifier == Bundle.main.bundleIdentifier
        previousApp = wasInSnipBoard ? ClipboardFeature.shared.lastExternalApp : front
    }

    /// `hidden`: windows a snip had already taken off the screen, when the bar is switched over from one.
    func begin(withShots shots: [DisplayShot], bar existing: OverlayToolbarWindow? = nil, hidden: [NSWindow]? = nil) {
        guard !isActive else { return }
        if let hidden {
            noteWhereWeWere()
            hiddenWindows = hidden
        }
        let coordinator = CaptureCoordinator.shared
        coordinator.extractorMode = true
        windows = shots.map { ExtractorWindow(shot: $0, controller: self) }
        NSApp.activate(ignoringOtherApps: true)
        windows.forEach { $0.orderFrontRegardless() }
        let mouse = NSEvent.mouseLocation
        (windows.first { $0.shot.screen.frame.contains(mouse) } ?? windows.first)?.makeKey()

        // Every shortcut brings out the one floating bar. For Text Extractor the bar turns into the extractor's
        // options (language, single line, table, settings, close) with a back arrow to the snipping toolbar.
        let fresh = existing == nil
        let b = existing ?? OverlayToolbarWindow(screen: OverlayToolbarWindow.preferredScreen(), coordinator: coordinator)
        b.showExtractorContent(onBack: { [weak self] in self?.switchToSnip(.snip) },
                               onSettings: { [weak self] in self?.openSettings() },
                               onCancel: { [weak self] in self?.cancel() })
        if fresh { b.present() }
        bar = b
        // Error messages sit under the bar on the display that has it.
        for w in windows {
            (w.contentView as? ExtractorView)?.errorTop = w.shot.screen.frame == b.screenRef.frame
                ? Fluent.overlayToolbarTopMargin + Fluent.overlayToolbarHeight : Fluent.extractorToolbarMargin
        }
    }

    func openSettings() {
        close()
        (NSApp.delegate as? AppDelegate)?.openSettings(fromPanel: false)
    }

    /// The bar is out of the way while an area is being dragged.
    func setBarHidden(_ hidden: Bool) { bar?.alphaValue = hidden ? 0 : 1 }

    /// Esc, the bar's close button, or Cancel in the menu: everything as it was.
    func cancel() {
        let back = hiddenWindows
        let app = previousApp, inFront = wasInSnipBoard
        close()
        if inFront, !back.isEmpty {
            back.forEach { $0.makeKeyAndOrderFront(nil) }
            return
        }
        Self.giveBack(to: app)
        // A window that was behind the app in use goes back there, not on top of it.
        back.forEach { $0.orderBack(nil) }
    }

    /// The text has been copied: SnipBoard's windows stay away and the clipboard panel opens beside the app in use,
    /// with the new tile chosen. With clipboard history off there's nothing to show there; a notification says it.
    private func finish(text: String) {
        let app = previousApp
        // The main window opens again from the menu bar with what it had. Extra windows ("Multiple windows") have no
        // way back, so they stay open, behind everything.
        let extra = hiddenWindows.filter { $0 !== MainWindowController.shared?.window }
        close()
        extra.forEach { $0.orderBack(nil) }
        (NSApp.delegate as? AppDelegate)?.hideIfNoWindows()
        Self.giveBack(to: app)
        guard ClipboardFeature.shared.isOn else {
            let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            ToastWindow.showText("Text copied", detail: String(flat.prefix(80)))
            return
        }
        // Once the app is active again the panel opens beside its window and pastes into it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            guard !self.isActive else { return }
            ClipboardPanelController.shared.show(newest: true)
        }
    }

    private static func giveBack(to app: NSRunningApplication?) {
        guard let app, !app.isTerminated, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        if NSApp.isActive { NSApp.yieldActivation(to: app) }
        app.activate(from: NSRunningApplication.current, options: [])
        app.activate()
    }

    func close() {
        hiddenWindows = []
        windows.forEach { $0.orderOut(nil) }
        windows = []
        FluentMenu.dismiss()
        bar?.dismiss(animated: true)
        bar = nil
        CaptureCoordinator.shared.extractorMode = false
    }

    /// The camera / video buttons on the floating bar: leave Text Extractor and snip or record instead.
    func switchToSnip(_ kind: CaptureKind) {
        guard isActive else { return }
        let shots = windows.map { $0.shot }
        let keep = bar
        bar = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
        FluentMenu.dismiss()
        let hidden = hiddenWindows
        hiddenWindows = []
        CaptureCoordinator.shared.resume(withShots: shots, kind: kind, bar: keep, mainWasOpen: hidden.contains { $0 === MainWindowController.shared?.window })
    }

    func extract(from shot: DisplayShot, localRect: NSRect, clickPoint: NSPoint?, view: ExtractorView) {
        let s = AppSettings.shared
        let isClick = clickPoint != nil
        let pixel: CGImage?
        var wordPoint = CGPoint.zero
        if let c = clickPoint {
            // Click mode: recognise a band around the click, then pick the word under it.
            let r = NSRect(x: c.x - 300, y: c.y - 60, width: 600, height: 120).intersection(NSRect(origin: .zero, size: shot.screen.frame.size))
            pixel = shot.crop(localRect: r)
            wordPoint = CGPoint(x: (c.x - r.minX) * shot.scale, y: (c.y - r.minY) * shot.scale)
        } else {
            pixel = shot.crop(localRect: localRect)
        }
        guard let img = pixel else { return }
        view.processing = true
        Task {
            let technical = s.ocrTechnicalText
            let lines = (try? await OCREngine.recognize(img, technical: technical, sourceScale: shot.scale)) ?? []
            let mode: OCRMode = isClick ? .word(wordPoint) : (s.extractorTable ? .table : s.extractorSingleLine ? .singleLine : .region)
            let text = OCREngine.format(lines, mode: mode, technical: technical)
            await MainActor.run {
                view.processing = false
                if text.isEmpty {
                    view.showError("There was no text detected. Try selecting an area again.")
                } else {
                    OutputService.copy(text: text)
                    self.finish(text: text)
                }
            }
        }
    }
}

final class ExtractorWindow: NSWindow {
    let shot: DisplayShot
    init(shot: DisplayShot, controller: TextExtractorController) {
        self.shot = shot
        super.init(contentRect: shot.screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        setFrame(shot.screen.frame, display: false)
        level = .screenSaver
        isOpaque = true
        hasShadow = false
        sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false
        contentView = ExtractorView(shot: shot, controller: controller)
    }
    override var canBecomeKey: Bool { true }
}

final class ExtractorView: NSView {
    override var isFlipped: Bool { true }
    let shot: DisplayShot
    private unowned let controller: TextExtractorController
    private let frozen: NSImage
    private var anchor: NSPoint = .zero
    private var last: NSPoint = .zero
    private var sel: NSRect?
    private var selecting = false
    var processing = false { didSet { needsDisplay = true; spin() } }
    private var spinAngle: CGFloat = 0
    private var error: String?

    /// Distance from the top of the screen to just below the floating bar (where error messages go).
    var errorTop: CGFloat = Fluent.extractorToolbarMargin

    init(shot: DisplayShot, controller: TextExtractorController) {
        self.shot = shot
        self.controller = controller
        frozen = NSImage(cgImage: shot.image, size: shot.screen.frame.size)
        super.init(frame: NSRect(origin: .zero, size: shot.screen.frame.size))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    /// A selection in progress, for pictures.
    func showSample(selection: NSRect) { sel = selection; selecting = true; anchor = selection.origin; last = NSPoint(x: selection.maxX, y: selection.maxY) }

    func showError(_ msg: String) { error = msg; needsDisplay = true }

    private func spin() {
        guard processing else { return }
        Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] t in
            guard let self, self.processing else { t.invalidate(); return }
            self.spinAngle += 12
            self.needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        frozen.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        // Four masks around the selection (TopMask/BottomMask/LeftMask/RightMask, Opacity 0.4).
        let mask = NSBezierPath(rect: bounds)
        if selecting, let s = sel { mask.append(NSBezierPath(rect: s)); mask.windingRule = .evenOdd }
        NSColor.black.withAlphaComponent(Fluent.extractorMaskOpacity).setFill()
        mask.fill()
        if selecting, let s = sel {
            Fluent.accent.setStroke()
            let b = NSBezierPath(rect: s.insetBy(dx: -Fluent.extractorBorderWidth / 2, dy: -Fluent.extractorBorderWidth / 2))
            b.lineWidth = Fluent.extractorBorderWidth
            b.stroke()
        }
        if processing {
            let c = bounds.center
            let arc = NSBezierPath()
            arc.appendArc(withCenter: c, radius: 16, startAngle: spinAngle, endAngle: spinAngle + 270)
            arc.lineWidth = 4; arc.lineCapStyle = .round
            Fluent.accent.setStroke(); arc.stroke()
        }
        if let e = error {
            let ts = textSize(e, font: Fluent.body)
            let r = NSRect(x: bounds.midX - ts.width / 2 - 44, y: errorTop + 8, width: ts.width + 88, height: 48)
            let p = NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8)
            NSColor(hex: 0xFDE7E9).setFill(); p.fill()
            NSColor(white: 0, alpha: 0.08).setStroke(); p.stroke()
            NSColor(hex: 0xC42B1C).setFill()
            NSBezierPath(ovalIn: NSRect(x: r.minX + 16, y: r.midY - 8, width: 16, height: 16)).fill()
            drawText("!", in: NSRect(x: r.minX + 16, y: r.midY - 9, width: 16, height: 16), font: Fluent.font(11, .bold), color: .white, alignment: .center)
            drawText(e, in: NSRect(x: r.minX + 44, y: r.minY, width: ts.width + 4, height: r.height), font: Fluent.body, color: Fluent.textPrimary)
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { controller.cancel(); return }
        super.keyDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        // Context menu: single line, table, settings, cancel (OverlayPage ContextMenuFlyout).
        let s = AppSettings.shared
        let anchorView = NSView(frame: NSRect(origin: convert(event.locationInWindow, from: nil), size: NSSize(width: 1, height: 1)))
        addSubview(anchorView)
        FluentMenu.show([
            FluentMenuItem(glyph: nil, title: "Single line", checked: s.extractorSingleLine) { s.extractorSingleLine.toggle(); if s.extractorSingleLine { s.extractorTable = false } },
            FluentMenuItem(glyph: nil, title: "Table", checked: s.extractorTable) { s.extractorTable.toggle(); if s.extractorTable { s.extractorSingleLine = false } },
            .separator,
            FluentMenuItem(glyph: nil, title: "Settings") { [weak self] in self?.controller.openSettings() },
            .separator,
            FluentMenuItem(glyph: nil, title: "Cancel") { [weak self] in self?.controller.cancel() },
        ], below: anchorView)
        anchorView.removeFromSuperview()
    }

    override func mouseDown(with event: NSEvent) {
        guard !processing else { return }
        window?.makeKey()
        error = nil
        let p = convert(event.locationInWindow, from: nil)
        anchor = p; last = p
        sel = NSRect(origin: p, size: .zero)
        selecting = true
        controller.setBarHidden(true)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard selecting, var s = sel else { return }
        let p = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.shift) {
            // Shift moves the whole selection (ApplyPointerPosition shiftDown branch).
            let nx = min(max(0, s.minX + p.x - last.x), bounds.width - s.width)
            let ny = min(max(0, s.minY + p.y - last.y), bounds.height - s.height)
            anchor.x += nx - s.minX; anchor.y += ny - s.minY
            s.origin = NSPoint(x: nx, y: ny)
        } else {
            let x0 = min(max(0, min(anchor.x, p.x)), bounds.width), y0 = min(max(0, min(anchor.y, p.y)), bounds.height)
            let x1 = min(max(anchor.x, p.x), bounds.width), y1 = min(max(anchor.y, p.y), bounds.height)
            s = NSRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
        }
        last = p
        sel = s
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard selecting, let s = sel else { return }
        selecting = false
        controller.setBarHidden(false)
        // PowerToys: a selection under 3 px in either direction is a click (word mode).
        let isClick = s.width * shot.scale < Fluent.extractorClickThreshold || s.height * shot.scale < Fluent.extractorClickThreshold
        sel = nil
        needsDisplay = true
        controller.extract(from: shot, localRect: s, clickPoint: isClick ? anchor : nil, view: self)
    }
}

/// Text Extractor toolbar: acrylic, corner radius 8, padding 4,8, spacing 4 (OverlayPage.xaml).
final class ExtractorToolbar: NSView {
    override var isFlipped: Bool { true }
    var onCancel: (() -> Void)?
    var onSettings: (() -> Void)?
    /// Back to the snipping toolbar (the arrow shown when this bar has replaced it).
    var onBack: (() -> Void)?
    var showsBack = false { didSet { layoutItems(); needsDisplay = true } }
    private let back = FluentButton(style: .subtle, glyph: .back, tooltip: "Back to snipping toolbar")
    private let language = FluentButton(style: .standard, title: "Automatic")
    private let singleLine = FluentButton(style: .subtle, glyph: .singleLine, tooltip: "Single line")
    private let table = FluentButton(style: .subtle, glyph: .table, tooltip: "Table")
    private let settings = FluentButton(style: .standard, glyph: .settings, tooltip: "Settings")
    private let cancel = FluentButton(style: .standard, glyph: .cancel, tooltip: "Cancel (Esc)")

    private let grip = OverlayGrip()

    var preferredSize: NSSize { NSSize(width: 8 + OverlayGrip.width + (showsBack ? 40 : 0) + 140 + 4 + 36 + 4 + 36 + 4 + 40 + 4 + 40 + 8, height: 32 + 16) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        language.showsChevron = true
        [grip, back, language, singleLine, table, settings, cancel].forEach(addSubview)
        back.isHidden = true
        back.action = { [weak self] in self?.onBack?() }
        language.action = { [weak self] in self?.showLanguages() }
        singleLine.action = { [weak self] in
            let s = AppSettings.shared; s.extractorSingleLine.toggle(); if s.extractorSingleLine { s.extractorTable = false }; self?.refresh()
        }
        table.action = { [weak self] in
            let s = AppSettings.shared; s.extractorTable.toggle(); if s.extractorTable { s.extractorSingleLine = false }; self?.refresh()
        }
        settings.action = { [weak self] in self?.onSettings?() }
        cancel.action = { [weak self] in self?.onCancel?() }
        layoutItems()
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func layoutItems() {
        grip.frame = NSRect(x: 4, y: 8, width: OverlayGrip.width, height: 32)
        var x: CGFloat = 8 + OverlayGrip.width
        back.isHidden = !showsBack
        if showsBack { back.frame = NSRect(x: x, y: 8, width: 36, height: 32); x += 40 }
        for (v, w) in [(language, 140), (singleLine, 36), (table, 36), (settings, 40), (cancel, 40)] as [(NSView, CGFloat)] {
            v.frame = NSRect(x: x, y: 8, width: w, height: 32); x += w + 4
        }
    }

    func refresh() {
        let s = AppSettings.shared
        language.title = OCREngine.languageTitle(s.ocrLanguage)
        singleLine.isToggled = s.extractorSingleLine
        table.isToggled = s.extractorTable
        subviews.forEach { $0.needsDisplay = true }
    }

    private func showLanguages() {
        let s = AppSettings.shared
        var items = [FluentMenuItem(glyph: nil, title: "Automatic", selected: s.ocrLanguage == "auto") { [weak self] in s.ocrLanguage = "auto"; self?.refresh() }]
        for code in OCREngine.supportedLanguages().prefix(12) {
            items.append(FluentMenuItem(glyph: nil, title: OCREngine.languageTitle(code), selected: s.ocrLanguage == code) { [weak self] in s.ocrLanguage = code; self?.refresh() })
        }
        // The overlay window is above normal popups; raise the menu level to match.
        FluentMenu.show(items, below: language)
    }

    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor(hex: 0xF3F3F3, alpha: 0.97).setFill(); p.fill()
        NSColor(white: 0, alpha: 0.1).setStroke(); p.stroke()
    }
}
