import AppKit

/// Base view: flipped (top-left origin, like XAML) with hover/press tracking.
class FluentView: NSView {
    override var isFlipped: Bool { true }
    var hovered = false { didSet { if hovered != oldValue { needsDisplay = true; hoverChanged() } } }
    var pressed = false { didSet { if pressed != oldValue { needsDisplay = true } } }
    var isEnabled = true { didSet { needsDisplay = true } }
    var tooltipText: String?
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }
    override func mouseEntered(with event: NSEvent) {
        if isEnabled { hovered = true }
        else if let t = tooltipText { ToolTipController.shared.schedule(t, for: self) }   // why it's greyed out
    }
    override func mouseExited(with event: NSEvent) {
        hovered = false; pressed = false
        ToolTipController.shared.cancel(for: self)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func hoverChanged() {
        if hovered, let t = tooltipText { ToolTipController.shared.schedule(t, for: self) }
        else { ToolTipController.shared.cancel(for: self) }
    }
}

enum FluentButtonStyle { case standard, subtle, accent, caption, captionClose, overlaySubtle }

/// Button in the Windows 11 styles (standard, subtle icon, accent, caption).
final class FluentButton: FluentView {
    var style: FluentButtonStyle
    var glyph: Glyph?
    var title: String?
    var showsChevron = false
    var isToggled = false { didSet { needsDisplay = true } }
    var glyphSize: CGFloat = 16
    var font = Fluent.body
    var action: (() -> Void)?
    var titleColor: NSColor?

    init(style: FluentButtonStyle, glyph: Glyph? = nil, title: String? = nil, tooltip: String? = nil, action: (() -> Void)? = nil) {
        self.style = style
        self.glyph = glyph
        self.title = title
        self.action = action
        super.init(frame: .zero)
        tooltipText = tooltip
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Natural width for the content (icon + text + chevron) with Windows paddings.
    var intrinsicWidth: CGFloat {
        var w: CGFloat = 0
        if glyph != nil { w += glyphSize }
        if let title { w += (glyph != nil ? 8 : 0) + textSize(title, font: font).width }
        if showsChevron { w += 6 + 12 }
        switch style {
        case .standard, .accent: return max(w + 24, 32)
        case .subtle, .overlaySubtle: return max(w + (title == nil ? 20 : 22), 36)
        case .caption, .captionClose: return Fluent.captionButtonWidth
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressed = true
        ToolTipController.shared.cancel(for: self)
    }
    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { action?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds
        switch style {
        case .standard:
            drawStandardButton(r, hovered: hovered, pressed: pressed)
        case .accent:
            drawStandardButton(r, hovered: hovered, pressed: pressed, accent: true)
        case .subtle, .overlaySubtle:
            if isToggled {
                let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
                NSColor(white: 0, alpha: hovered ? 0.07 : 0.055).setFill(); p.fill()
            } else if pressed || hovered {
                let p = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
                (pressed ? Fluent.subtlePressed : Fluent.subtleHover).setFill(); p.fill()
            }
        case .caption:
            if hovered { NSColor(white: 0, alpha: pressed ? 0.06 : 0.04).setFill(); r.fill() }
        case .captionClose:
            if hovered { NSColor(hex: pressed ? 0xC93F33 : 0xC42B1C).setFill(); r.fill() }
        }

        let fg: NSColor
        if !isEnabled { fg = Fluent.textDisabled }
        else if style == .accent { fg = .white }
        else if style == .captionClose && hovered { fg = .white }
        else if style == .caption || style == .captionClose { fg = Fluent.textPrimary.withAlphaComponent(0.9) }
        else { fg = titleColor ?? Fluent.textPrimary }

        // Content layout, centred.
        var contentW: CGFloat = 0
        if glyph != nil { contentW += glyphSize }
        var tw: CGFloat = 0
        if let title { tw = textSize(title, font: font).width; contentW += (glyph != nil ? 8 : 0) + tw }
        if showsChevron { contentW += 6 + 12 }
        var x = (style == .caption || style == .captionClose) ? r.midX - contentW / 2 : round(r.midX - contentW / 2)
        if let glyph {
            let gs = (style == .caption || style == .captionClose) ? 10 : glyphSize
            let gr = NSRect(x: x, y: round(r.midY - gs / 2), width: gs, height: gs)
            let color: NSColor = (glyph == .add && style == .standard && isEnabled) ? Fluent.accent.blended(withFraction: 0.15, of: .black)! : fg
            glyph.draw(in: gr, color: color)
            drawTimerBadge(glyph, in: gr, color: color)
            x += gs + (title != nil ? 8 : 0)
        }
        if let title {
            drawText(title, in: NSRect(x: x, y: r.minY, width: tw + 2, height: r.height - 1), font: font, color: fg)
            x += tw
        }
        if showsChevron {
            Glyph.chevronDown.draw(in: NSRect(x: x + 6, y: round(r.midY - 6), width: 12, height: 12), color: fg.withAlphaComponent(0.75))
        }
    }
}

/// The Photo / Video segmented toggle.
final class CaptureModeToggle: FluentView {
    var kind: CaptureKind = .snip { didSet { needsDisplay = true } }
    var onChange: ((CaptureKind) -> Void)?
    var segmentWidth: CGFloat = 38
    var overlayStyle = false
    /// Neither segment looks selected (used while Text Extractor is the active tool).
    var noSelection = false { didSet { needsDisplay = true } }
    private var hoverSegment: Int? { didSet { if hoverSegment != oldValue { needsDisplay = true; updateTip() } } }

    override func mouseMoved(with event: NSEvent) { trackHover(event) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); trackHover(event) }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); hoverSegment = nil }
    private func trackHover(_ e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        hoverSegment = bounds.contains(p) ? (p.x < bounds.midX ? 0 : 1) : nil
    }
    private func updateTip() {
        ToolTipController.shared.cancel(for: self)
        if let s = hoverSegment { ToolTipController.shared.schedule(s == 0 ? "Snip" : "Record", for: self, anchor: segmentRect(s)) }
    }
    func segmentRect(_ i: Int) -> NSRect {
        NSRect(x: CGFloat(i) * segmentWidth, y: 0, width: segmentWidth, height: bounds.height)
    }
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard bounds.contains(p) else { return }
        let k: CaptureKind = p.x < bounds.midX ? .snip : .record
        if noSelection || k != kind { kind = k; onChange?(k) }
    }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds
        // Track (unselected background).
        let track = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
        (overlayStyle ? NSColor(white: 0, alpha: 0.035) : Fluent.segmentTrack).setFill()
        track.fill()
        let sel = kind == .snip ? 0 : 1
        if let h = hoverSegment, noSelection || h != sel {
            NSColor(white: 0, alpha: 0.03).setFill()
            NSBezierPath(roundedRect: segmentRect(h).insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4).fill()
        }
        // Selected pill: white with a hairline border and the accent indicator.
        if !noSelection {
            let pill = segmentRect(sel).insetBy(dx: 0.5, dy: 0.5)
            let pp = NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4)
            NSColor.white.withAlphaComponent(0.92).setFill(); pp.fill()
            NSColor(white: 0, alpha: 0.09).setStroke(); pp.lineWidth = 1; pp.stroke()
            let ind = NSRect(x: pill.midX - 8, y: r.maxY - 6, width: 16, height: 3)
            Fluent.accent.setFill()
            NSBezierPath(roundedRect: ind, xRadius: 1.5, yRadius: 1.5).fill()
        }
        // Icons.
        for i in 0..<2 {
            let g: Glyph = i == 0 ? .camera : .video
            let gr = segmentRect(i).centered(size: NSSize(width: 16, height: 16)).offsetBy(dx: 0, dy: -1).pixelAligned()
            g.draw(in: gr, color: Fluent.textPrimary)
        }
    }
}

/// Windows 11 toggle switch (40 x 20) with "On"/"Off" label to its right.
final class FluentToggle: FluentView {
    var isOn = false { didSet { needsDisplay = true } }
    var onChange: ((Bool) -> Void)?
    override func mouseDown(with event: NSEvent) { if isEnabled { pressed = true } }
    override func mouseUp(with event: NSEvent) {
        pressed = false
        guard isEnabled else { return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) { isOn.toggle(); onChange?(isOn) }
    }
    override func draw(_ dirtyRect: NSRect) {
        // Disabled: greyed out (and clicks are ignored).
        if !isEnabled { NSGraphicsContext.current?.cgContext.setAlpha(0.4) }
        let sw = NSRect(x: 0.5, y: round(bounds.midY - 10) + 0.5, width: 39, height: 19)
        let p = NSBezierPath(roundedRect: sw, xRadius: 9.5, yRadius: 9.5)
        let knobD: CGFloat = hovered ? 14 : 12
        if isOn {
            (hovered ? Fluent.accentHover : Fluent.accent).setFill(); p.fill()
            NSColor.white.setFill()
            NSBezierPath(ovalIn: NSRect(x: sw.maxX - 5 - knobD + (12 - knobD) / 2 + 1, y: sw.midY - knobD / 2, width: knobD, height: knobD)).fill()
        } else {
            NSColor(white: 0, alpha: hovered ? 0.06 : 0.02).setFill(); p.fill()
            Fluent.toggleOffStroke.setStroke(); p.lineWidth = 1; p.stroke()
            Fluent.toggleOffKnob.setFill()
            NSBezierPath(ovalIn: NSRect(x: sw.minX + 4 - (knobD - 12) / 2, y: sw.midY - knobD / 2, width: knobD, height: knobD)).fill()
        }
        drawText(isOn ? "On" : "Off", in: NSRect(x: 52, y: bounds.minY, width: 40, height: bounds.height), font: Fluent.body, color: Fluent.textPrimary)
    }
}

/// Thin vertical separator.
final class FluentSeparator: FluentView {
    override func draw(_ dirtyRect: NSRect) {
        Fluent.separator.setFill()
        NSRect(x: floor(bounds.midX), y: bounds.midY - Fluent.separatorHeight / 2, width: 1, height: Fluent.separatorHeight).fill()
    }
}

// MARK: - Tooltips

/// Windows-style tooltip: light rounded box with a hairline border, shown below the control.
final class ToolTipController {
    static let shared = ToolTipController()
    private var window: NSPanel?
    private var timer: Timer?
    private weak var owner: NSView?

    func schedule(_ text: String, for view: NSView, anchor: NSRect? = nil) {
        cancel(for: nil)
        owner = view
        timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self, weak view] _ in
            guard let self, let view, view.window != nil else { return }
            self.show(text, for: view, anchor: anchor ?? view.bounds)
        }
    }

    func cancel(for view: NSView?) {
        if view != nil && view !== owner { return }
        timer?.invalidate(); timer = nil
        window?.orderOut(nil); window = nil
    }

    private func show(_ text: String, for view: NSView, anchor: NSRect) {
        guard let win = view.window else { return }
        let font = Fluent.caption
        let ts = textSize(text, font: font)
        let size = NSSize(width: ceil(ts.width) + 18, height: 30)
        let a = win.convertToScreen(view.convert(anchor, to: nil))
        var origin = NSPoint(x: a.midX - size.width / 2, y: a.maxY + 8)       // above (as in pictures 20-25)
        if let screen = win.screen, origin.y + size.height > screen.visibleFrame.maxY { origin.y = a.minY - 8 - size.height }
        let p = NSPanel(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = NSWindow.Level(rawValue: max(NSWindow.Level.popUpMenu.rawValue, win.level.rawValue + 1))
        p.ignoresMouseEvents = true
        p.sharingType = .none
        let v = TipView(frame: NSRect(origin: .zero, size: size))
        v.text = text
        p.contentView = v
        p.orderFront(nil)
        window = p
    }

    private final class TipView: NSView {
        var text = ""
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
            Fluent.tooltipBackground.setFill(); p.fill()
            NSColor(white: 0, alpha: 0.1).setStroke(); p.stroke()
            drawText(text, in: bounds.insetBy(dx: 9, dy: 0), font: Fluent.caption, color: Fluent.textPrimary)
        }
    }
}

// MARK: - Flyout menu

struct FluentMenuItem {
    var glyph: Glyph?
    var title: String
    var shortcut: String? = nil
    var selected = false
    var checked: Bool? = nil
    var isSeparator = false
    var action: (() -> Void)?

    static var separator: FluentMenuItem { FluentMenuItem(glyph: nil, title: "", isSeparator: true) }
}

/// Windows 11 MenuFlyout: rounded panel, 36 pt rows, accent pill beside the selected item.
final class FluentMenu {
    private static var current: FluentMenu?
    private var panel: NSPanel?
    private var monitor: Any?
    private var keyMonitor: Any?

    static func show(_ items: [FluentMenuItem], below view: NSView, alignLeft: Bool = true, offsetX: CGFloat = 0, dark: Bool = false) {
        current?.close()
        let m = FluentMenu()
        current = m
        m.open(items, below: view, alignLeft: alignLeft, offsetX: offsetX, dark: dark)
    }

    static var isOpen: Bool { current != nil }

    static func dismiss() { current?.close() }

    private func open(_ items: [FluentMenuItem], below view: NSView, alignLeft: Bool, offsetX: CGFloat, dark: Bool) {
        guard let win = view.window else { return }
        let v = MenuView(items: items)
        v.dark = dark
        v.onPick = { [weak self] item in self?.close(); item.action?() }
        let size = v.fittingSize
        let a = win.convertToScreen(view.convert(view.bounds, to: nil))
        var x = alignLeft ? a.minX + offsetX : a.maxX - size.width + offsetX
        if let s = win.screen { x = min(max(x, s.visibleFrame.minX + 4), s.visibleFrame.maxX - size.width - 4) }
        var origin = NSPoint(x: x, y: a.minY - 4 - size.height)
        // Open upwards when there isn't room below.
        if let s = win.screen, origin.y < s.visibleFrame.minY + 4 { origin.y = min(a.maxY + 4, s.visibleFrame.maxY - size.height - 4) }
        let p = NSPanel(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = NSWindow.Level(rawValue: max(NSWindow.Level.popUpMenu.rawValue, win.level.rawValue + 1))
        p.sharingType = .none
        v.frame = NSRect(origin: .zero, size: size)
        p.contentView = v
        p.orderFront(nil)
        panel = p
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            if e.window !== self?.panel { self?.close() }
            return e
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == 53 { self?.close(); return nil }
            return e
        }
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        monitor = nil; keyMonitor = nil
        panel?.orderOut(nil); panel = nil
        if FluentMenu.current === self { FluentMenu.current = nil }
    }

    final class MenuView: NSView {
        let items: [FluentMenuItem]
        var onPick: ((FluentMenuItem) -> Void)?
        var dark = false
        private var fg: NSColor { dark ? .white : Fluent.textPrimary }
        private var hoverIndex: Int? { didSet { needsDisplay = true } }
        private let rowH: CGFloat = 36, pad: CGFloat = 4
        override var isFlipped: Bool { true }

        init(items: [FluentMenuItem]) { self.items = items; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }

        override var fittingSize: NSSize {
            var w: CGFloat = 0
            var h: CGFloat = pad * 2
            for it in items {
                if it.isSeparator { h += 9; continue }
                var iw: CGFloat = 12 + (it.glyph != nil ? 28 : 0) + (it.checked != nil ? 28 : 0) + textSize(it.title, font: Fluent.body).width + 12
                if let s = it.shortcut { iw += 30 + textSize(s, font: Fluent.caption).width }
                w = max(w, iw)
                h += rowH
            }
            return NSSize(width: max(120, ceil(w) + pad * 2 + 8), height: h)
        }
        private func rowRect(_ i: Int) -> NSRect? {
            var y = pad
            for (j, it) in items.enumerated() {
                let h = it.isSeparator ? 9 : rowH
                if j == i { return it.isSeparator ? nil : NSRect(x: pad, y: y, width: bounds.width - pad * 2, height: h) }
                y += h
            }
            return nil
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach { removeTrackingArea($0) }
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways], owner: self))
        }
        override func mouseMoved(with event: NSEvent) {
            let p = convert(event.locationInWindow, from: nil)
            hoverIndex = items.indices.first { rowRect($0)?.contains(p) ?? false }
        }
        override func mouseExited(with event: NSEvent) { hoverIndex = nil }
        override func mouseUp(with event: NSEvent) {
            let p = convert(event.locationInWindow, from: nil)
            if let i = items.indices.first(where: { rowRect($0)?.contains(p) ?? false }) { onPick?(items[i]) }
        }
        override func draw(_ dirtyRect: NSRect) {
            let bg = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
            (dark ? NSColor(hex: 0x2C2C2C) : Fluent.flyoutBackground).setFill(); bg.fill()
            (dark ? NSColor(white: 1, alpha: 0.1) : Fluent.flyoutStroke).setStroke(); bg.lineWidth = 1; bg.stroke()
            var y = pad
            for (i, it) in items.enumerated() {
                if it.isSeparator {
                    NSColor(white: dark ? 1 : 0, alpha: 0.08).setFill()
                    NSRect(x: 0, y: y + 4, width: bounds.width, height: 1).fill()
                    y += 9; continue
                }
                let row = NSRect(x: pad, y: y, width: bounds.width - pad * 2, height: rowH)
                if hoverIndex == i || (it.selected && hoverIndex == nil) {
                    NSColor(white: dark ? 1 : 0, alpha: dark ? 0.07 : 0.037).setFill()
                    NSBezierPath(roundedRect: row.insetBy(dx: 0, dy: 2), xRadius: 4, yRadius: 4).fill()
                }
                if it.selected {
                    Fluent.accent.setFill()
                    NSBezierPath(roundedRect: NSRect(x: row.minX, y: row.midY - 8, width: 3, height: 16), xRadius: 1.5, yRadius: 1.5).fill()
                }
                var x = row.minX + 12
                if let c = it.checked {
                    if c { Glyph.check.draw(in: NSRect(x: x, y: row.midY - 7, width: 14, height: 14), color: fg) }
                    x += 28
                }
                if let g = it.glyph {
                    let gr = NSRect(x: x, y: round(row.midY - 8), width: 16, height: 16)
                    g.draw(in: gr, color: fg)
                    drawTimerBadge(g, in: gr, color: fg)
                    x += 28
                }
                drawText(it.title, in: NSRect(x: x, y: row.minY, width: row.maxX - x, height: row.height - 1), font: Fluent.body, color: fg)
                if let s = it.shortcut {
                    drawText(s, in: NSRect(x: row.minX, y: row.minY, width: row.width - 12, height: row.height - 1), font: Fluent.caption, color: dark ? NSColor(white: 1, alpha: 0.6) : Fluent.textSecondary, alignment: .right)
                }
                y += rowH
            }
        }
    }
}
