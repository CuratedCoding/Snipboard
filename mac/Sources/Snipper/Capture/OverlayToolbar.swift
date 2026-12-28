import AppKit

/// The floating capture toolbar (ScreenshotOverlayToolbar), top-centre of the active display.
/// Order: Snip | Record, Snipping area ▾, Quick markup | Color picker,
/// Text extractor | Close.
final class OverlayToolbarWindow: NSPanel {
    let bar: OverlayToolbarView
    let screenRef: NSScreen

    init(screen: NSScreen, coordinator: CaptureCoordinator) {
        screenRef = screen
        bar = OverlayToolbarView(coordinator: coordinator)
        let size = bar.preferredSize
        let f = screen.frame
        let rect = NSRect(x: round(f.midX - size.width / 2), y: f.maxY - Fluent.overlayToolbarTopMargin - size.height, width: size.width, height: size.height)
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // Order matters: setting isFloatingPanel resets the level to "floating" (3), which put the bar
        // underneath the full-screen overlay (level 1000). Set it first, then raise the level above the overlay.
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = bar
    }

    override var canBecomeKey: Bool { false }

    /// Where the bar opens: the display with the mouse (default) or the main display (Settings).
    static func preferredScreen() -> NSScreen {
        if AppSettings.shared.toolbarOnMouseDisplay {
            let mouse = NSEvent.mouseLocation
            if let s = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) { return s }
        }
        return NSScreen.screens.first ?? NSScreen.main ?? NSScreen()
    }

    func refresh() { bar.refresh() }

    /// Text Extractor: this same bar turns into the extractor's options, with a back arrow.
    func showExtractorContent(onBack: @escaping () -> Void, onSettings: @escaping () -> Void, onCancel: @escaping () -> Void) {
        let t = ExtractorToolbar()
        t.showsBack = true
        t.onBack = onBack
        t.onSettings = onSettings
        t.onCancel = onCancel
        swapContent(t, size: t.preferredSize)
    }

    /// Back to the snip / record bar.
    func showCaptureContent() {
        swapContent(bar, size: bar.preferredSize)
        bar.refresh()
    }

    /// Replaces the bar's contents and resizes the window, keeping it top-centre on its display, or where it was
    /// dragged to during this capture.
    private func swapContent(_ v: NSView, size: NSSize) {
        let f = screenRef.frame
        v.frame = NSRect(origin: .zero, size: size)
        let old = frame
        contentView = v
        var new = NSRect(x: round(f.midX - size.width / 2), y: f.maxY - Fluent.overlayToolbarTopMargin - size.height, width: size.width, height: size.height)
        if moved {
            new.origin = NSPoint(x: old.minX, y: old.maxY - size.height)
            new = Self.keptOnScreen(new, screens: NSScreen.screens.map(\.frame), near: NSPoint(x: old.midX, y: old.midY))
        }
        setFrame(new, display: true)
    }

    /// Set once the bar has been dragged by its grip. Each capture makes a new bar, which starts at the top centre.
    private(set) var moved = false

    /// Moves the bar so the point it was picked up at stays under the mouse, on whichever display the mouse is.
    func drag(to mouse: NSPoint, grabbedAt offset: NSPoint) {
        moved = true
        let to = NSRect(x: round(mouse.x - offset.x), y: round(mouse.y - offset.y), width: frame.width, height: frame.height)
        setFrameOrigin(Self.keptOnScreen(to, screens: NSScreen.screens.map(\.frame), near: mouse).origin)
    }

    /// The bar inside the display that has `point` (or the nearest one), so it can't be lost off an edge.
    static func keptOnScreen(_ r: NSRect, screens: [NSRect], near point: NSPoint) -> NSRect {
        func distance(_ s: NSRect) -> CGFloat {
            let dx = max(s.minX - point.x, 0, point.x - s.maxX), dy = max(s.minY - point.y, 0, point.y - s.maxY)
            return dx * dx + dy * dy
        }
        guard let s = screens.min(by: { distance($0) < distance($1) }) else { return r }
        var r = r
        r.origin.x = max(s.minX, min(r.minX, s.maxX - r.width))
        r.origin.y = max(s.minY, min(r.minY, s.maxY - r.height))
        return r
    }

    func present() {
        alphaValue = 0
        let final = frame
        setFrame(final.offsetBy(dx: 0, dy: 24), display: false)
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0, 0, 0, 1)
            animator().alphaValue = 1
            animator().setFrame(final, display: true)
        }
    }

    /// ScreenshotToolbarControlFadeOutAnimation: slide up 72 pt in 0.167 s while fading out.
    func dismiss(animated: Bool) {
        guard animated else { orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Fluent.overlayToolbarHideDuration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 1, 0, 1, 1)
            animator().alphaValue = 0
            animator().setFrame(frame.offsetBy(dx: 0, dy: -Fluent.overlayToolbarHideOffset), display: true)
        }, completionHandler: { self.orderOut(nil) })
    }
}

/// The dots at the left end of the floating capture bar: drag them to move the bar off what you want to capture.
/// Always visible. It sits on the bar's own window, so dragging it never starts a selection.
final class OverlayGrip: FluentView {
    static let width: CGFloat = 18
    private var grabbed: NSPoint?

    override init(frame: NSRect) {
        super.init(frame: frame)
        tooltipText = "Move"
        setAccessibilityElement(true)
        setAccessibilityRole(.handle)
        setAccessibilityLabel("Move the toolbar")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        guard let w = window else { return }
        FluentMenu.dismiss()
        ToolTipController.shared.cancel(for: nil)
        let m = NSEvent.mouseLocation
        grabbed = NSPoint(x: m.x - w.frame.minX, y: m.y - w.frame.minY)
        pressed = true
        NSCursor.closedHand.set()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let grabbed else { return }
        (window as? OverlayToolbarWindow)?.drag(to: NSEvent.mouseLocation, grabbedAt: grabbed)
        NSCursor.closedHand.set()
    }
    override func mouseUp(with event: NSEvent) {
        grabbed = nil
        pressed = false
        NSCursor.openHand.set()
    }

    override func draw(_ dirtyRect: NSRect) {
        (hovered || pressed ? Fluent.textPrimary : Fluent.textSecondary).setFill()
        for col in 0..<2 {
            for row in 0..<4 {
                NSBezierPath(ovalIn: NSRect(x: bounds.midX - 4 + CGFloat(col) * 5.5, y: bounds.midY - 9.75 + CGFloat(row) * 5.5, width: 2.5, height: 2.5)).fill()
            }
        }
    }
}

final class OverlayToolbarView: NSView {
    override var isFlipped: Bool { true }
    private unowned let coordinator: CaptureCoordinator
    let toggle = CaptureModeToggle()
    let areaButton = FluentButton(style: .overlaySubtle, glyph: .rectSnip, tooltip: "Snipping area")
    let markupButton = FluentButton(style: .overlaySubtle, glyph: .quickMarkup, tooltip: "Quick markup (Ctrl + E)")
    let sep1 = FluentSeparator()
    let pickerButton = FluentButton(style: .overlaySubtle, glyph: .colorPicker, tooltip: "Color picker")
    let ocrButton = FluentButton(style: .overlaySubtle, glyph: .ocr)
    let sep2 = FluentSeparator()
    let closeButton = FluentButton(style: .overlaySubtle, glyph: .close, tooltip: "Close (Esc)")

    let grip = OverlayGrip()

    /// 329 x 48, plus the grip.
    let preferredSize = NSSize(width: 329 + OverlayGrip.width, height: Fluent.overlayToolbarHeight)

    init(coordinator: CaptureCoordinator) {
        self.coordinator = coordinator
        super.init(frame: NSRect(origin: .zero, size: preferredSize))
        toggle.overlayStyle = true
        toggle.segmentWidth = 37
        areaButton.showsChevron = true
        [grip, toggle, areaButton, markupButton, sep1, pickerButton, ocrButton, sep2, closeButton].forEach(addSubview)
        toggle.onChange = { [weak coordinator] k in
            // While Text Extractor owns the bar, the camera / video buttons go back to a snip or recording.
            if coordinator?.extractorMode == true { TextExtractorController.shared.switchToSnip(k) } else { coordinator?.setKind(k) }
        }
        areaButton.action = { [weak self] in self?.showAreaMenu() }
        markupButton.action = { [weak coordinator] in
            guard let c = coordinator else { return }
            c.quickMarkup.toggle(); c.colorPicker = false
            if c.quickMarkup && c.mode != .rectangle { c.setMode(.rectangle) } else { c.refreshOverlays() }
        }
        pickerButton.action = { [weak coordinator] in
            guard let c = coordinator else { return }
            c.colorPicker.toggle(); c.quickMarkup = false; c.refreshOverlays()
        }
        ocrButton.action = { [weak coordinator] in if coordinator?.extractorMode != true { coordinator?.switchToTextExtractor() } }
        closeButton.action = { [weak coordinator] in coordinator?.cancel() }
        layoutItems()
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func layoutItems() {
        let y: CGFloat = 8, h: CGFloat = 32
        defer { subviews.filter { $0 !== grip }.forEach { $0.frame.origin.x += OverlayGrip.width } }
        grip.frame = NSRect(x: 4, y: y, width: OverlayGrip.width, height: h)
        toggle.frame = NSRect(x: 9, y: y, width: 74, height: h)
        areaButton.frame = NSRect(x: 92, y: y, width: 50, height: h)
        markupButton.frame = NSRect(x: 150, y: y, width: 36, height: h)
        sep1.frame = NSRect(x: 193, y: y, width: 1, height: h)
        pickerButton.frame = NSRect(x: 198, y: y, width: 36, height: h)
        ocrButton.frame = NSRect(x: 240, y: y, width: 36, height: h)
        sep2.frame = NSRect(x: 282, y: y, width: 1, height: h)
        closeButton.frame = NSRect(x: 287, y: y, width: 36, height: h)
    }

    func refresh() {
        let extractor = coordinator.extractorMode
        let record = coordinator.kind == .record
        toggle.noSelection = extractor
        toggle.kind = coordinator.kind
        areaButton.glyph = record ? coordinator.recordMode.glyph : coordinator.mode.glyph
        areaButton.tooltipText = record ? "Recording area" : "Snipping area"
        areaButton.isEnabled = !extractor
        markupButton.isToggled = coordinator.quickMarkup && !extractor
        markupButton.isEnabled = !record && !extractor
        pickerButton.isToggled = coordinator.colorPicker && !extractor
        pickerButton.isEnabled = !record && !extractor
        ocrButton.isToggled = extractor
        ocrButton.tooltipText = "Text extractor (\(AppSettings.shared.shortcut(for: .textExtractor).display))"
        subviews.forEach { $0.needsDisplay = true }
    }

    private func showAreaMenu() {
        // Recording offers Rectangle and Window; a click on the desktop in Window mode records the whole screen.
        let record = coordinator.kind == .record
        let modes: [SnipMode] = record ? [.rectangle, .window] : SnipMode.allCases
        let current = record ? coordinator.recordMode : coordinator.mode
        let items = modes.map { m in
            FluentMenuItem(glyph: m.glyph, title: m.title, selected: m == current) { [weak self] in self?.coordinator.setMode(m) }
        }
        FluentMenu.show(items, below: areaButton, offsetX: -4)
    }

    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Fluent.overlayCornerRadius, yRadius: Fluent.overlayCornerRadius)
        Fluent.overlayToolbarFill.setFill(); p.fill()
        NSColor(white: 0, alpha: 0.1).setStroke(); p.lineWidth = 1; p.stroke()
    }
}

enum AutoSaveOutcome { case saved, failed, off }

/// Notification after a snip taken with the shortcut: the snip as a "hero" image on top, two text
/// lines chosen by the auto-save result (saved, failed to save, or auto-save off), and one
/// "Markup and share" button. Clicking the toast or the button opens the editor.
final class ToastWindow: NSPanel {
    private static var current: ToastWindow?
    private var onClick: (() -> Void)?

    static func lines(for outcome: AutoSaveOutcome) -> (String, String) {
        switch outcome {
        case .saved: return ("Screenshot copied to clipboard", "Automatically saved to screenshots folder.")
        case .failed: return ("Screenshot wasn't automatically saved", "Your screenshot was still copied to the clipboard.")
        case .off: return ("Screenshot copied to clipboard", "Select here to mark up and share the image.")
        }
    }

    static func show(image: CGImage?, outcome: AutoSaveOutcome, onClick: (() -> Void)?) {
        let (title, detail) = lines(for: outcome)
        present(title: title, detail: detail, image: image, button: "Markup and share", onClick: onClick)
    }

    static func showText(_ title: String, detail: String) {
        present(title: title, detail: detail, image: nil, button: nil, onClick: nil)
    }
    static func showText(_ title: String, detail: String, button: String, onClick: @escaping () -> Void) {
        present(title: title, detail: detail, image: nil, button: button, onClick: onClick)
    }

    private static func present(title: String, detail: String, image: CGImage?, button: String?, onClick: (() -> Void)?) {
        current?.orderOut(nil)
        guard let screen = NSScreen.main else { return }
        let w: CGFloat = 364
        var heroH: CGFloat = 0
        if let image { heroH = min(180, w * CGFloat(image.height) / CGFloat(max(1, image.width))) }
        let h: CGFloat = heroH + 40 + 56 + (button != nil ? 48 : 8)
        let vf = screen.visibleFrame
        let t = ToastWindow(contentRect: NSRect(x: vf.maxX - w - 16, y: vf.minY + 16, width: w, height: h),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        t.isOpaque = false
        t.backgroundColor = .clear
        t.hasShadow = true
        t.level = .statusBar
        t.sharingType = .none
        t.onClick = onClick
        let v = ToastView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        v.title = title; v.detail = detail; v.image = image; v.heroH = heroH; v.button = button
        v.onClick = { [weak t] in t?.onClick?(); t?.orderOut(nil) }
        t.contentView = v
        t.alphaValue = 0
        t.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; t.animator().alphaValue = 1 }
        current = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak t] in
            guard let t, current === t else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; t.animator().alphaValue = 0 }, completionHandler: { t.orderOut(nil) })
        }
    }

    final class ToastView: NSView {
        var title = "", detail = ""
        var image: CGImage?
        var heroH: CGFloat = 0
        var button: String?
        var onClick: (() -> Void)?
        override var isFlipped: Bool { true }
        override func mouseUp(with event: NSEvent) { onClick?() }
        override func draw(_ dirtyRect: NSRect) {
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
            NSColor(hex: 0xF3F3F3).setFill(); p.fill()
            var y: CGFloat = 0
            if let image, heroH > 0 {
                // Hero image across the top (placement="hero"), described as "Snipped screen area".
                NSGraphicsContext.saveGraphicsState()
                p.addClip()
                let r = NSRect(x: 0, y: 0, width: bounds.width, height: heroH)
                NSColor(hex: 0xE5E5E5).setFill(); r.fill()
                let iw = min(bounds.width, heroH * CGFloat(image.width) / CGFloat(max(1, image.height)))
                NSImage(cgImage: image, size: NSSize(width: iw, height: heroH))
                    .draw(in: NSRect(x: (bounds.width - iw) / 2, y: 0, width: iw, height: heroH), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                NSGraphicsContext.restoreGraphicsState()
                y = heroH
            }
            AppIconArt.draw(in: NSRect(x: 16, y: y + 14, width: 16, height: 16))
            drawText(AppInfo.name, at: NSPoint(x: 40, y: y + 14), font: Fluent.caption, color: Fluent.textPrimary)
            drawText(title, at: NSPoint(x: 16, y: y + 42), font: Fluent.font(14, .semibold), color: Fluent.textPrimary)
            drawText(detail, at: NSPoint(x: 16, y: y + 64), font: Fluent.body, color: Fluent.textSecondary)
            if let button {
                let br = NSRect(x: 16, y: bounds.height - 44, width: bounds.width - 32, height: 32)
                drawStandardButton(br, hovered: false, pressed: false)
                drawText(button, in: br, font: Fluent.body, color: Fluent.textPrimary, alignment: .center)
            }
            NSColor(white: 0, alpha: 0.1).setStroke(); p.stroke()
        }
    }
}
