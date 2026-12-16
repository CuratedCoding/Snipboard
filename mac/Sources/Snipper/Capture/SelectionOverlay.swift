import AppKit

/// Full-screen, borderless overlay for one display. It shows the frozen screen, dimmed,
/// and is excluded from captures (sharingType = .none).
final class SelectionOverlayWindow: NSWindow {
    let shot: DisplayShot
    let overlayView: SelectionOverlayView

    init(shot: DisplayShot, windows: [PickableWindow], coordinator: CaptureCoordinator) {
        self.shot = shot
        overlayView = SelectionOverlayView(shot: shot, windows: windows, coordinator: coordinator)
        super.init(contentRect: shot.screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        setFrame(shot.screen.frame, display: false)
        level = .screenSaver
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        contentView = overlayView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class SelectionOverlayView: NSView {
    override var isFlipped: Bool { true }
    let shot: DisplayShot
    private let allWindows: [PickableWindow]
    private unowned let coordinator: CaptureCoordinator
    private let frozen: NSImage

    private var dragStart: NSPoint?
    private var selection: NSRect?
    private var lasso: NSBezierPath?
    private var hoverWindow: (PickableWindow, NSRect)?
    /// Recording in Window mode with the pointer over bare desktop: a click records the whole screen.
    private var hoverDesktop = false
    private var ink: [Annotation] = []
    private var liveInk: InkStroke?
    private var flashRect: NSRect?
    private var flashOpacity: CGFloat = 0
    private var pickerPoint: NSPoint?
    /// Scrolling mode: the box's sides snap to nearby lines (made on first use; Option held turns it off).
    private lazy var snapper: EdgeSnapper? = EdgeSnapper(image: shot.image).map { var e = $0; e.reach = Int(12 * shot.scale); e.lineWidth = Int(3 * shot.scale); return e }
    private var snapped: (top: Bool, left: Bool, bottom: Bool, right: Bool) = (false, false, false, false)

    init(shot: DisplayShot, windows: [PickableWindow], coordinator: CaptureCoordinator) {
        self.shot = shot
        self.allWindows = windows
        self.coordinator = coordinator
        frozen = NSImage(cgImage: shot.image, size: shot.screen.frame.size)
        super.init(frame: NSRect(origin: .zero, size: shot.screen.frame.size))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() {
        window?.makeFirstResponder(self)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .cursorUpdate, .inVisibleRect], owner: self))
    }

    /// A finished-looking selection, for pictures.
    func showSample(selection: NSRect) { self.selection = selection }

    func modeChanged() {
        selection = nil; lasso = nil; hoverWindow = nil; hoverDesktop = false; dragStart = nil
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private var effectiveMode: SnipMode { coordinator.kind == .record ? coordinator.recordMode : coordinator.mode }

    override func resetCursorRects() {
        if coordinator.colorPicker || coordinator.quickMarkup || effectiveMode == .rectangle || effectiveMode == .freeform || effectiveMode == .scrolling {
            addCursorRect(bounds, cursor: .crosshair)
        } else {
            addCursorRect(bounds, cursor: .arrow)
        }
    }

    // MARK: Coordinates

    /// Global AppKit point -> this screen's local top-left points.
    private func local(_ global: NSPoint) -> NSPoint {
        let f = shot.screen.frame
        return NSPoint(x: global.x - f.minX, y: f.maxY - global.y)
    }
    private func localRect(_ global: NSRect) -> NSRect {
        let f = shot.screen.frame
        return NSRect(x: global.minX - f.minX, y: f.maxY - global.maxY, width: global.width, height: global.height)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        frozen.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        drawInk()
        // Smoke (dim) everywhere except the area being selected.
        let smoke = NSBezierPath(rect: bounds)
        var clear: NSBezierPath?
        if let s = selection, s.width > 0, s.height > 0 { clear = NSBezierPath(rect: s) }
        if let l = lasso { clear = l }
        if let (_, r) = hoverWindow { clear = NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10) }
        if hoverDesktop { clear = NSBezierPath(rect: bounds) }
        if let c = clear { smoke.append(c); smoke.windingRule = .evenOdd }
        NSColor(white: 0, alpha: Fluent.smokeOpacity).setFill()
        smoke.fill()

        if let s = selection, s.width > 0, s.height > 0 {
            NSColor.white.withAlphaComponent(0.9).setStroke()
            let b = NSBezierPath(rect: s.insetBy(dx: -0.5, dy: -0.5)); b.lineWidth = 1; b.stroke()
            // Sides that snapped to a line are drawn in the accent colour.
            let o = s.insetBy(dx: -1, dy: -1)
            Fluent.accent.setStroke()
            for (on, a, z) in [(snapped.top, NSPoint(x: o.minX, y: o.minY), NSPoint(x: o.maxX, y: o.minY)),
                               (snapped.bottom, NSPoint(x: o.minX, y: o.maxY), NSPoint(x: o.maxX, y: o.maxY)),
                               (snapped.left, NSPoint(x: o.minX, y: o.minY), NSPoint(x: o.minX, y: o.maxY)),
                               (snapped.right, NSPoint(x: o.maxX, y: o.minY), NSPoint(x: o.maxX, y: o.maxY))] where on {
                let l = NSBezierPath(); l.move(to: a); l.line(to: z); l.lineWidth = 2; l.stroke()
            }
            drawSizeLabel(for: s)
        }
        if let l = lasso {
            NSColor.white.setStroke()
            l.lineWidth = 2
            l.stroke()
        }
        if let (_, r) = hoverWindow {
            Fluent.accent.setStroke()
            let b = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10); b.lineWidth = 2; b.stroke()
        }
        if hoverDesktop {
            Fluent.accent.setStroke()
            let b = NSBezierPath(rect: bounds.insetBy(dx: 2, dy: 2)); b.lineWidth = 4; b.stroke()
            let text = "Click to record the whole screen"
            let ts = textSize(text, font: Fluent.caption)
            let r = NSRect(x: bounds.midX - ts.width / 2 - 12, y: bounds.midY - 14, width: ts.width + 24, height: 28)
            let p = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
            Fluent.tooltipBackground.setFill(); p.fill()
            NSColor(white: 0, alpha: 0.1).setStroke(); p.stroke()
            drawText(text, in: r, font: Fluent.caption, color: Fluent.textPrimary, alignment: .center)
        }
        if effectiveMode == .scrolling && coordinator.kind == .snip && !coordinator.quickMarkup && !coordinator.colorPicker
            && (selection?.width ?? 0) < 2 && flashRect == nil {
            drawHint("Drag a box around the part that scrolls, or click a window. The box snaps to edges; hold Option to stop that.")
        }
        if coordinator.colorPicker, let p = pickerPoint { drawMagnifier(at: p) }
        if let f = flashRect, flashOpacity > 0 {
            // SnapshotTakenAnimation: accent fill up to 0.4 opacity and a 4 px white outline.
            Fluent.accent.withAlphaComponent(Fluent.flashPeakOpacity * flashOpacity).setFill()
            f.fill()
            NSColor.white.withAlphaComponent(flashOpacity).setStroke()
            let o = NSBezierPath(rect: f.insetBy(dx: 2, dy: 2)); o.lineWidth = Fluent.flashOutlineWidth; o.stroke()
        }
    }

    private func drawInk() {
        guard !ink.isEmpty || liveInk != nil else { return }
        NSGraphicsContext.saveGraphicsState()
        let t = NSAffineTransform(); t.scale(by: 1 / shot.scale); t.concat()
        AnnotationRenderer.draw(ink)
        if let l = liveInk { AnnotationRenderer.draw(.stroke(l)) }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A short instruction near the top of the screen, under the toolbar.
    private func drawHint(_ text: String) {
        let ts = textSize(text, font: Fluent.body)
        let r = NSRect(x: bounds.midX - ts.width / 2 - 16, y: Fluent.overlayToolbarTopMargin + Fluent.overlayToolbarHeight + 16, width: ts.width + 32, height: 34)
        let p = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        Fluent.tooltipBackground.setFill(); p.fill()
        NSColor(white: 0, alpha: 0.1).setStroke(); p.stroke()
        drawText(text, in: r, font: Fluent.body, color: Fluent.textPrimary, alignment: .center)
    }

    private func drawSizeLabel(for s: NSRect) {
        let text = "\(Int((s.width * shot.scale).rounded())) x \(Int((s.height * shot.scale).rounded()))"
        let ts = textSize(text, font: Fluent.caption)
        var r = NSRect(x: s.maxX - ts.width - 16, y: s.maxY + 6, width: ts.width + 16, height: 24)
        if r.maxY > bounds.maxY - 4 { r.origin.y = s.maxY - 30 }
        r.origin.x = max(4, r.minX)
        let p = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
        Fluent.tooltipBackground.setFill(); p.fill()
        NSColor(white: 0, alpha: 0.1).setStroke(); p.stroke()
        drawText(text, in: r, font: Fluent.caption, color: Fluent.textPrimary, alignment: .center)
    }

    private func drawMagnifier(at p: NSPoint) {
        let size: CGFloat = 120, zoom: CGFloat = 8
        var r = NSRect(x: p.x + 20, y: p.y + 20, width: size, height: size + 28)
        if r.maxX > bounds.maxX { r.origin.x = p.x - 20 - size }
        if r.maxY > bounds.maxY { r.origin.y = p.y - 20 - r.height }
        let src = NSRect(x: p.x - size / zoom / 2, y: p.y - size / zoom / 2, width: size / zoom, height: size / zoom)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.imageInterpolation = .none
        let lens = NSRect(x: r.minX, y: r.minY, width: size, height: size)
        NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).addClip()
        Fluent.flyoutBackground.setFill(); r.fill()
        let fs = NSRect(x: src.minX, y: frozen.size.height - src.maxY, width: src.width, height: src.height)
        frozen.draw(in: lens, from: fs, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        NSColor.white.setStroke()
        NSBezierPath(rect: lens.centered(size: NSSize(width: zoom, height: zoom))).stroke()
        drawText(hexAt(p) ?? "", in: NSRect(x: r.minX, y: lens.maxY, width: size, height: 28), font: Fluent.caption, color: Fluent.textPrimary, alignment: .center)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func hexAt(_ p: NSPoint) -> String? {
        let x = Int(p.x * shot.scale), y = Int(p.y * shot.scale)
        guard x >= 0, y >= 0, x < shot.image.width, y < shot.image.height,
              let px = shot.image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
        var data = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(px, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return String(format: "#%02X%02X%02X", data[0], data[1], data[2])
    }

    // MARK: Flash then finish

    func flash(rect: NSRect, completion: @escaping () -> Void) {
        flashRect = rect
        selection = rect
        let start = Date()
        Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            let e = Date().timeIntervalSince(start)
            let peak = 0.167
            self.flashOpacity = CGFloat(e < peak ? e / peak : max(0, 1 - (e - peak) / (Fluent.flashDuration - peak)))
            self.needsDisplay = true
            if e >= Fluent.flashDuration { t.invalidate(); completion() }
        }
    }

    // MARK: Input

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { coordinator.cancel(); return }  // Esc cancels the snip
        super.keyDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) { coordinator.cancel() }

    override func mouseMoved(with event: NSEvent) {
        let p = local(NSEvent.mouseLocation)
        if coordinator.colorPicker { pickerPoint = p; needsDisplay = true; return }
        guard effectiveMode == .window || effectiveMode == .scrolling, !coordinator.quickMarkup else { return }
        if effectiveMode == .scrolling && dragStart != nil { return }
        let global = NSEvent.mouseLocation
        let w = allWindows.first { $0.frame.contains(global) }
        let r = w.map { localRect($0.frame) }
        if w?.id != hoverWindow?.0.id {
            hoverWindow = w.map { ($0, r!) }
            needsDisplay = true
        }
        let desktop = w == nil && coordinator.kind == .record
        if desktop != hoverDesktop { hoverDesktop = desktop; needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        let p = convert(event.locationInWindow, from: nil)
        if coordinator.colorPicker {
            if let hex = hexAt(p) { OutputService.copy(text: hex); ToastWindow.showText("Color copied", detail: hex) }
            coordinator.cancel()
            return
        }
        if coordinator.quickMarkup && coordinator.kind == .snip {
            liveInk = InkStroke(points: [CGPoint(x: p.x * shot.scale, y: p.y * shot.scale)], color: NSColor(hex: 0xE81123), width: 4 * shot.scale, highlighter: false)
            return
        }
        switch effectiveMode {
        case .rectangle, .scrolling:
            dragStart = p
            selection = NSRect(origin: p, size: .zero)
            snapped = (false, false, false, false)
        case .freeform:
            let l = NSBezierPath(); l.move(to: p)
            lasso = l
            dragStart = p
        case .window, .fullscreen:
            break
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let c = NSPoint(x: min(max(0, p.x), bounds.width), y: min(max(0, p.y), bounds.height))
        if var l = liveInk { l.points.append(CGPoint(x: c.x * shot.scale, y: c.y * shot.scale)); liveInk = l; needsDisplay = true; return }
        guard let s = dragStart else { return }
        if effectiveMode == .rectangle || effectiveMode == .scrolling {
            selection = NSRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(c.x - s.x), height: abs(c.y - s.y))
            if effectiveMode == .scrolling { snapSelection(event) }
            // Dragging a box: stop offering the window under the pointer.
            if effectiveMode == .scrolling, hoverWindow != nil, hypot(c.x - s.x, c.y - s.y) > 4 { hoverWindow = nil }
        } else if effectiveMode == .freeform {
            lasso?.line(to: c)
        }
        needsDisplay = true
    }

    /// Scrolling mode: moves the box's sides onto nearby lines (the edges of a browser's page area, a panel, a
    /// window), so the box fits the part that scrolls. Holding Option drags freely.
    private func snapSelection(_ event: NSEvent) {
        snapped = (false, false, false, false)
        guard let s = selection, !event.modifierFlags.contains(.option), let snapper else { return }
        let k = shot.scale
        let r = snapper.snap(minX: Int((s.minX * k).rounded()), minY: Int((s.minY * k).rounded()),
                             maxX: Int((s.maxX * k).rounded()), maxY: Int((s.maxY * k).rounded()))
        selection = NSRect(x: CGFloat(r.minX) / k, y: CGFloat(r.minY) / k, width: CGFloat(r.maxX - r.minX) / k, height: CGFloat(r.maxY - r.minY) / k)
        snapped = r.snapped
    }

    override func mouseUp(with event: NSEvent) {
        if let l = liveInk { ink.append(.stroke(l)); liveInk = nil; needsDisplay = true; return }
        switch effectiveMode {
        case .rectangle:
            dragStart = nil
            guard let s = selection, s.width >= 2, s.height >= 2 else { selection = nil; needsDisplay = true; return }
            coordinator.finish(shot: shot, rect: s.integral, ink: ink)
        case .scrolling:
            dragStart = nil
            if let s = selection, s.width >= 40, s.height >= 40 {
                // Snapped sides sit on screen pixels (half points on a Retina screen); others are rounded out.
                let k = shot.scale
                let x0 = (s.minX * k).rounded(.down) / k, y0 = (s.minY * k).rounded(.down) / k
                let x1 = (s.maxX * k).rounded(.up) / k, y1 = (s.maxY * k).rounded(.up) / k
                coordinator.finishScrolling(shot: shot, rect: NSRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
            } else if let (_, r) = hoverWindow {
                // A click on a window: capture the whole window as it scrolls.
                coordinator.finishScrolling(shot: shot, rect: r.intersection(bounds).integral)
            } else {
                selection = nil; needsDisplay = true
            }
        case .freeform:
            dragStart = nil
            guard let l = lasso else { return }
            l.close()
            let b = l.bounds.intersection(bounds)
            guard b.width >= 2, b.height >= 2 else { lasso = nil; needsDisplay = true; return }
            coordinator.finish(shot: shot, rect: b.integral, mask: l, ink: ink)
        case .window:
            if let (w, r) = hoverWindow {
                coordinator.finishWindow(w, shot: shot, localRect: r.intersection(bounds))
            } else if coordinator.kind == .record {
                // Clicked bare desktop: record this whole screen.
                coordinator.finish(shot: shot, rect: bounds)
            }
        case .fullscreen:
            coordinator.captureFullScreen()
        }
    }
}
