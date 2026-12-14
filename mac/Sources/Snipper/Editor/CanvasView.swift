import AppKit

/// Draws the capture with its annotations and handles pointer input for the active tool.
final class CanvasView: NSView, NSTextFieldDelegate {
    override var isFlipped: Bool { true }
    weak var editor: EditorView?
    private var liveStroke: InkStroke?
    private var liveShape: ShapeItem?
    private var cropDrag: (handle: Int, start: CGPoint, rect: CGRect)?
    private var textField: NSTextField?
    private var textOrigin: CGPoint = .zero

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        guard let ed = editor else { return }
        switch ed.tool {
        case .pen, .highlighter, .shape: addCursorRect(visibleRect, cursor: .crosshair)
        case .text: addCursorRect(visibleRect, cursor: .iBeam)
        case .eraser: addCursorRect(visibleRect, cursor: .pointingHand)
        case .none: break
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ed = editor, let img = ed.image else { return }
        Fluent.canvasBackground.setFill(); bounds.fill()
        let r = ed.imageRectInCanvas
        // Subtle shadow behind the capture.
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowBlurRadius = 8; sh.shadowColor = NSColor(white: 0, alpha: 0.14); sh.shadowOffset = NSSize(width: 0, height: -2)
        sh.set()
        NSColor.white.setFill(); r.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.current?.imageInterpolation = ed.zoom >= 1 ? .none : .high
        NSImage(cgImage: img, size: r.size).draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)

        // Annotations in image-pixel space.
        NSGraphicsContext.saveGraphicsState()
        let t = NSAffineTransform()
        t.translateX(by: r.minX, yBy: r.minY)
        t.scale(by: ed.zoom)
        t.concat()
        NSBezierPath(rect: NSRect(origin: .zero, size: ed.imageSizePixels)).addClip()
        AnnotationRenderer.draw(ed.items)
        if let s = liveStroke { AnnotationRenderer.draw(.stroke(s)) }
        if let s = liveShape { AnnotationRenderer.draw(.shape(s)) }
        if ed.textActionsVisible {
            for l in ed.ocrLines {
                let p = NSBezierPath(roundedRect: l.box.insetBy(dx: -2, dy: -2), xRadius: 2, yRadius: 2)
                Fluent.accent.withAlphaComponent(0.16).setFill(); p.fill()
                Fluent.accent.withAlphaComponent(0.7).setStroke(); p.lineWidth = 1 / ed.zoom; p.stroke()
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        if ed.isCropping { drawCrop(ed) }
    }

    private func cropCanvasRect(_ ed: EditorView) -> NSRect {
        let a = ed.toCanvas(ed.cropRect.origin), b = ed.toCanvas(CGPoint(x: ed.cropRect.maxX, y: ed.cropRect.maxY))
        return NSRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    private func handleRects(_ c: NSRect) -> [NSRect] {
        let pts = [NSPoint(x: c.minX, y: c.minY), NSPoint(x: c.midX, y: c.minY), NSPoint(x: c.maxX, y: c.minY),
                   NSPoint(x: c.maxX, y: c.midY), NSPoint(x: c.maxX, y: c.maxY), NSPoint(x: c.midX, y: c.maxY),
                   NSPoint(x: c.minX, y: c.maxY), NSPoint(x: c.minX, y: c.midY)]
        return pts.map { NSRect(x: $0.x - 10, y: $0.y - 10, width: 20, height: 20) }
    }

    private func drawCrop(_ ed: EditorView) {
        let img = ed.imageRectInCanvas
        let c = cropCanvasRect(ed)
        let dim = NSBezierPath(rect: img)
        dim.append(NSBezierPath(rect: c))
        dim.windingRule = .evenOdd
        NSColor(white: 0, alpha: 0.5).setFill(); dim.fill()
        NSColor.white.setStroke()
        let b = NSBezierPath(rect: c.insetBy(dx: 0.5, dy: 0.5)); b.lineWidth = 1; b.stroke()
        // Corner handles (CropRectangleHandle): thick white L shapes; edge handles: short bars.
        let p = NSBezierPath(); p.lineWidth = 4; p.lineCapStyle = .round
        let L: CGFloat = 16
        for (x, y, dx, dy) in [(c.minX, c.minY, 1.0, 1.0), (c.maxX, c.minY, -1.0, 1.0), (c.maxX, c.maxY, -1.0, -1.0), (c.minX, c.maxY, 1.0, -1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            p.move(to: NSPoint(x: x + dx * L, y: y)); p.line(to: NSPoint(x: x, y: y)); p.line(to: NSPoint(x: x, y: y + dy * L))
        }
        p.move(to: NSPoint(x: c.midX - 8, y: c.minY)); p.line(to: NSPoint(x: c.midX + 8, y: c.minY))
        p.move(to: NSPoint(x: c.midX - 8, y: c.maxY)); p.line(to: NSPoint(x: c.midX + 8, y: c.maxY))
        p.move(to: NSPoint(x: c.minX, y: c.midY - 8)); p.line(to: NSPoint(x: c.minX, y: c.midY + 8))
        p.move(to: NSPoint(x: c.maxX, y: c.midY - 8)); p.line(to: NSPoint(x: c.maxX, y: c.midY + 8))
        p.stroke()
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        guard let ed = editor, ed.image != nil else { return }
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        let ip = ed.toImage(p)
        if ed.isCropping {
            let c = cropCanvasRect(ed)
            if let h = handleRects(c).firstIndex(where: { $0.contains(p) }) { cropDrag = (h, ip, ed.cropRect) }
            else if c.contains(p) { cropDrag = (8, ip, ed.cropRect) }
            return
        }
        switch ed.tool {
        case .pen:
            liveStroke = InkStroke(points: [ip], color: ed.penColor, width: ed.penSize * ed.pointScale, highlighter: false)
        case .highlighter:
            liveStroke = InkStroke(points: [ip], color: ed.highlighterColor, width: ed.highlighterSize * ed.pointScale, highlighter: true)
        case .shape:
            liveShape = ShapeItem(kind: ed.shapeKind, start: ip, end: ip, color: ed.shapeColor, fill: ed.shapeFill, width: 3 * ed.pointScale)
        case .eraser:
            eraseAt(ip)
        case .text:
            if textField != nil { commitText(); return }
            beginText(at: p, imagePoint: ip)
        case .none:
            break
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let ed = editor else { return }
        let p = convert(event.locationInWindow, from: nil)
        var ip = ed.toImage(p)
        if let d = cropDrag {
            let size = ed.imageSizePixels
            ip.x = min(max(0, ip.x), size.width); ip.y = min(max(0, ip.y), size.height)
            var r = d.rect
            let dx = ip.x - d.start.x, dy = ip.y - d.start.y
            let minS: CGFloat = 10
            switch d.handle {
            case 8: r.origin.x = min(max(0, r.minX + dx), size.width - r.width); r.origin.y = min(max(0, r.minY + dy), size.height - r.height)
            default:
                var x0 = r.minX, y0 = r.minY, x1 = r.maxX, y1 = r.maxY
                if [0, 6, 7].contains(d.handle) { x0 = min(ip.x, x1 - minS) }
                if [2, 3, 4].contains(d.handle) { x1 = max(ip.x, x0 + minS) }
                if [0, 1, 2].contains(d.handle) { y0 = min(ip.y, y1 - minS) }
                if [4, 5, 6].contains(d.handle) { y1 = max(ip.y, y0 + minS) }
                r = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
            }
            ed.cropRect = r
            needsDisplay = true
            return
        }
        if var s = liveStroke {
            if event.modifierFlags.contains(.shift), let first = s.points.first {
                // Shift draws straight lines ("hold Shift key to draw straight lines").
                s.points = [first, ip]
            } else {
                s.points.append(ip)
            }
            liveStroke = s
        } else if var sh = liveShape {
            if event.modifierFlags.contains(.shift) && (sh.kind == .rectangle || sh.kind == .oval) {
                let d = max(abs(ip.x - sh.start.x), abs(ip.y - sh.start.y))
                ip = CGPoint(x: sh.start.x + (ip.x >= sh.start.x ? d : -d), y: sh.start.y + (ip.y >= sh.start.y ? d : -d))
            }
            sh.end = ip
            liveShape = sh
        } else if ed.tool == .eraser {
            eraseAt(ip)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let ed = editor else { return }
        cropDrag = nil
        if let s = liveStroke { ed.add(.stroke(s)); liveStroke = nil }
        if let s = liveShape {
            if hypot(s.end.x - s.start.x, s.end.y - s.start.y) > 3 { ed.add(.shape(s)) }
            liveShape = nil
        }
        needsDisplay = true
    }

    private func eraseAt(_ ip: CGPoint) {
        guard let ed = editor else { return }
        if let i = ed.items.lastIndex(where: { $0.hit(ip, tolerance: 6 / ed.zoom) }) { ed.remove(at: i) }
    }

    override func keyDown(with event: NSEvent) {
        guard let ed = editor else { return super.keyDown(with: event) }
        if ed.isCropping {
            if event.keyCode == 36 || event.keyCode == 76 { ed.applyCrop(); return }
            if event.keyCode == 53 { ed.cancelCrop(); return }
        }
        if ed.handleShortcut(event) { return }
        super.keyDown(with: event)
    }

    // MARK: Text tool

    private func beginText(at p: NSPoint, imagePoint: CGPoint) {
        guard let ed = editor else { return }
        let f = NSTextField(frame: NSRect(x: p.x, y: p.y, width: 240, height: ed.textSize * ed.zoom * ed.pointScale + 8))
        f.font = NSFont.systemFont(ofSize: ed.textSize * ed.zoom * ed.pointScale)
        f.textColor = ed.textColor
        f.isBordered = true
        f.drawsBackground = false
        f.focusRingType = .none
        f.placeholderString = "Add text"
        f.delegate = self
        f.target = self
        f.action = #selector(textCommitted)
        addSubview(f)
        window?.makeFirstResponder(f)
        textField = f
        textOrigin = imagePoint
    }

    @objc private func textCommitted() { commitText() }

    func controlTextDidEndEditing(_ obj: Notification) { commitText() }

    func commitText() {
        guard let f = textField, let ed = editor else { return }
        textField = nil
        let s = f.stringValue
        f.removeFromSuperview()
        if !s.isEmpty { ed.add(.text(TextItem(origin: textOrigin, text: s, color: ed.textColor, size: ed.textSize * ed.pointScale))) }
        window?.makeFirstResponder(self)
    }
}

/// Colour + size flyout for pen, highlighter, shapes and text (the InkToolbar flyout).
enum InkFlyout {
    private static var panel: NSPanel?
    private static var monitor: Any?

    static func show(editor: EditorView, tool: EditorTool, below anchor: NSView) {
        close()
        guard let win = anchor.window else { return }
        let v = FlyoutView(editor: editor, tool: tool)
        let size = NSSize(width: 6 * 32 + 24, height: 5 * 32 + 24 + (tool == .text ? 44 : 52))
        v.frame = NSRect(origin: .zero, size: size)
        let a = win.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let p = NSPanel(contentRect: NSRect(x: a.midX - size.width / 2, y: a.minY - 6 - size.height, width: size.width, height: size.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.level = .popUpMenu
        p.contentView = v
        p.orderFront(nil)
        panel = p
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { e in
            if e.type == .keyDown && e.keyCode == 53 { close(); return nil }
            if e.type == .leftMouseDown && e.window !== panel { close() }
            return e
        }
    }

    static func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel?.orderOut(nil); panel = nil
    }

    final class FlyoutView: NSView {
        let editor: EditorView
        let tool: EditorTool
        override var isFlipped: Bool { true }
        init(editor: EditorView, tool: EditorTool) { self.editor = editor; self.tool = tool; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }

        private var current: NSColor {
            switch tool {
            case .highlighter: return editor.highlighterColor
            case .shape: return editor.shapeColor
            case .text: return editor.textColor
            default: return editor.penColor
            }
        }
        private var sizes: [CGFloat] { tool == .highlighter ? highlighterSizes : tool == .text ? [12, 16, 20, 28, 40] : penSizes }
        private var currentSize: CGFloat { tool == .highlighter ? editor.highlighterSize : tool == .text ? editor.textSize : editor.penSize }

        func swatchRect(_ i: Int) -> NSRect { NSRect(x: 12 + CGFloat(i % 6) * 32 + 3, y: 12 + CGFloat(i / 6) * 32 + 3, width: 26, height: 26) }
        func sizeRect(_ i: Int) -> NSRect { NSRect(x: 12 + CGFloat(i) * 39, y: 12 + 5 * 32 + 12, width: 36, height: 32) }

        override func mouseUp(with event: NSEvent) {
            let p = convert(event.locationInWindow, from: nil)
            if let i = annotationPalette.indices.first(where: { swatchRect($0).contains(p) }) {
                let c = NSColor(hex: annotationPalette[i].1)
                switch tool {
                case .highlighter: editor.highlighterColor = c
                case .shape: editor.shapeColor = c
                case .text: editor.textColor = c
                default: editor.penColor = c
                }
            }
            if tool != .shape, let i = sizes.indices.first(where: { sizeRect($0).contains(p) }) {
                switch tool {
                case .highlighter: editor.highlighterSize = sizes[i]
                case .text: editor.textSize = sizes[i]
                default: editor.penSize = sizes[i]
                }
            }
            needsDisplay = true
            editor.toolbar?.refresh()
        }

        override func draw(_ dirtyRect: NSRect) {
            let bg = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
            Fluent.flyoutBackground.setFill(); bg.fill()
            Fluent.flyoutStroke.setStroke(); bg.stroke()
            let cur = current.usingColorSpace(.sRGB)
            for (i, item) in annotationPalette.enumerated() {
                let r = swatchRect(i)
                let c = NSColor(hex: item.1)
                c.setFill()
                let p = NSBezierPath(ovalIn: r); p.fill()
                NSColor(white: 0, alpha: 0.15).setStroke(); p.lineWidth = 1; p.stroke()
                if let cur, abs(cur.redComponent - c.redComponent) < 0.01, abs(cur.greenComponent - c.greenComponent) < 0.01, abs(cur.blueComponent - c.blueComponent) < 0.01 {
                    Fluent.accent.setStroke()
                    let q = NSBezierPath(ovalIn: r.insetBy(dx: -2.5, dy: -2.5)); q.lineWidth = 2; q.stroke()
                }
            }
            if tool == .shape {
                drawText("Choose the outline color", at: NSPoint(x: 14, y: 12 + 5 * 32 + 18), font: Fluent.caption, color: Fluent.textSecondary)
                return
            }
            for (i, s) in sizes.enumerated() {
                let r = sizeRect(i)
                if s == currentSize {
                    NSColor(white: 0, alpha: 0.06).setFill()
                    NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
                }
                if tool == .text {
                    drawText("\(Int(s))", in: r, font: Fluent.caption, color: Fluent.textPrimary, alignment: .center)
                } else {
                    let d = min(22, max(3, s * (tool == .highlighter ? 0.7 : 1.4)))
                    current.setFill()
                    NSBezierPath(ovalIn: r.centered(size: NSSize(width: d, height: d))).fill()
                }
            }
        }
    }
}

/// The shapes toolbar: line, arrow, square, oval, plus fill on/off.
final class ShapesBar: NSView {
    weak var editor: EditorView?
    override var isFlipped: Bool { true }
    private func slot(_ i: Int) -> NSRect { NSRect(x: 6 + CGFloat(i) * 44, y: 4, width: 40, height: 36) }
    override func mouseUp(with event: NSEvent) {
        guard let ed = editor else { return }
        let p = convert(event.locationInWindow, from: nil)
        for (i, k) in ShapeKind.allCases.enumerated() where slot(i).contains(p) { ed.shapeKind = k }
        if slot(4).contains(p) { ed.shapeFill = ed.shapeFill == nil ? ed.shapeColor.withAlphaComponent(1) : nil }
        if slot(5).contains(p) { ed.showInkFlyout(for: .shape) }
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ed = editor else { return }
        let bg = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        Fluent.flyoutBackground.setFill(); bg.fill()
        Fluent.flyoutStroke.setStroke(); bg.stroke()
        for (i, k) in ShapeKind.allCases.enumerated() {
            let r = slot(i)
            if ed.shapeKind == k { NSColor(white: 0, alpha: 0.06).setFill(); NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill() }
            k.glyph.draw(in: r.centered(size: NSSize(width: 16, height: 16)), color: Fluent.textPrimary)
        }
        let fr = slot(4)
        if ed.shapeFill != nil { NSColor(white: 0, alpha: 0.06).setFill(); NSBezierPath(roundedRect: fr, xRadius: 4, yRadius: 4).fill() }
        let sq = fr.centered(size: NSSize(width: 14, height: 14))
        (ed.shapeFill ?? .clear).setFill(); NSBezierPath(rect: sq).fill()
        Fluent.textPrimary.setStroke(); NSBezierPath(rect: sq).stroke()
        let cr = slot(5).centered(size: NSSize(width: 18, height: 18))
        ed.shapeColor.setFill(); NSBezierPath(ovalIn: cr).fill()
        NSColor(white: 0, alpha: 0.2).setStroke(); NSBezierPath(ovalIn: cr).stroke()
    }
}

/// Bottom bar for scan-text actions: "Copy all text" and "Quick redact".
final class TextActionsBar: NSView {
    weak var editor: EditorView?
    var status: String?
    override var isFlipped: Bool { true }
    private var copyRect: NSRect { NSRect(x: 8, y: 8, width: 136, height: 32) }
    private var redactRect: NSRect { NSRect(x: 152, y: 8, width: 140, height: 32) }
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if copyRect.contains(p) { editor?.copyAllText() }
        if redactRect.contains(p) { editor?.quickRedact() }
    }
    override func draw(_ dirtyRect: NSRect) {
        let bg = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        Fluent.flyoutBackground.setFill(); bg.fill()
        Fluent.flyoutStroke.setStroke(); bg.stroke()
        if let status {
            drawText(status, in: bounds, font: Fluent.body, color: Fluent.textSecondary, alignment: .center)
            return
        }
        drawStandardButton(copyRect, hovered: false, pressed: false)
        Glyph.copy.draw(in: NSRect(x: copyRect.minX + 12, y: copyRect.midY - 8, width: 16, height: 16), color: Fluent.textPrimary)
        drawText("Copy all text", in: copyRect.offsetBy(dx: 36, dy: 0), font: Fluent.body, color: Fluent.textPrimary)
        drawStandardButton(redactRect, hovered: false, pressed: false)
        Glyph.stop.draw(in: NSRect(x: redactRect.minX + 12, y: redactRect.midY - 8, width: 16, height: 16), color: Fluent.textPrimary)
        drawText("Quick redact", in: redactRect.offsetBy(dx: 36, dy: 0), font: Fluent.body, color: Fluent.textPrimary)
    }
}
