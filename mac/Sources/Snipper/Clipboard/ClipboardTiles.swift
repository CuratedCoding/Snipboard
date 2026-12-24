import AppKit
import UniformTypeIdentifiers

/// Colours for the clipboard. The floating panel follows the app theme (light / dark / system); the main
/// window's embedded clipboard is always light, like the rest of the main window.
struct ClipTheme: Equatable {
    let dark: Bool

    static let light = ClipTheme(dark: false)
    static func floating() -> ClipTheme {
        switch AppSettings.shared.theme {
        case .light: return ClipTheme(dark: false)
        case .dark: return ClipTheme(dark: true)
        case .system: return ClipTheme(dark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        }
    }

    var panelTint: NSColor { dark ? NSColor(hex: 0x202020, alpha: 0.82) : NSColor(hex: 0xF3F3F3, alpha: 0.86) }
    var embeddedBackground: NSColor { Fluent.canvasBackground }
    var panelStroke: NSColor { dark ? NSColor(white: 1, alpha: 0.10) : NSColor(white: 0, alpha: 0.10) }
    var tileFill: NSColor { dark ? NSColor(hex: 0x2D2D2D, alpha: 0.95) : NSColor(hex: 0xFFFFFF, alpha: 0.92) }
    var tileHover: NSColor { dark ? NSColor(hex: 0x363636, alpha: 0.98) : NSColor(hex: 0xFDFDFD) }
    var tileStroke: NSColor { dark ? NSColor(white: 1, alpha: 0.07) : NSColor(white: 0, alpha: 0.075) }
    var focus: NSColor { dark ? .white : NSColor(hex: 0x1A1A1A) }
    var text: NSColor { dark ? .white : Fluent.textPrimary }
    var secondary: NSColor { dark ? NSColor(white: 1, alpha: 0.62) : Fluent.textSecondary }
    var disabled: NSColor { dark ? NSColor(white: 1, alpha: 0.3) : Fluent.textDisabled }
    var hover: NSColor { dark ? NSColor(white: 1, alpha: 0.08) : NSColor(white: 0, alpha: 0.045) }
    var pressed: NSColor { dark ? NSColor(white: 1, alpha: 0.05) : NSColor(white: 0, alpha: 0.03) }
    var toggled: NSColor { dark ? NSColor(white: 1, alpha: 0.10) : NSColor(white: 0, alpha: 0.06) }
    var fieldFill: NSColor { dark ? NSColor(hex: 0x2D2D2D) : NSColor(hex: 0xFFFFFF, alpha: 0.95) }
    var accent: NSColor { dark ? NSColor(hex: 0x60CDFF) : Fluent.accent }
    var highlight: NSColor { accent.withAlphaComponent(dark ? 0.35 : 0.22) }
    var appearance: NSAppearance? { NSAppearance(named: dark ? .darkAqua : .aqua) }
}

/// Small icon button with hover, press, toggle and keyboard-focus states (Fluent subtle style).
final class ClipIconButton: NSView {
    var glyph: Glyph { didSet { needsDisplay = true } }
    var title: String? { didSet { needsDisplay = true } }
    var tooltip: String? { didSet { setAccessibilityLabel(tooltip ?? title) } }
    var action: (() -> Void)?
    var theme = ClipTheme.light { didSet { needsDisplay = true } }
    var isEnabled = true { didSet { needsDisplay = true; setAccessibilityEnabled(isEnabled) } }
    var isFocused = false { didSet { needsDisplay = true } }
    var isToggled = false { didSet { needsDisplay = true } }
    private var hovered = false { didSet { if hovered != oldValue { needsDisplay = true; updateTip() } } }
    private var pressed = false { didSet { needsDisplay = true } }

    init(glyph: Glyph, title: String? = nil, tooltip: String?, action: (() -> Void)? = nil) {
        self.glyph = glyph
        self.title = title
        self.tooltip = tooltip
        self.action = action
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(tooltip ?? title)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { if isEnabled { action?() }; return true }

    var preferredWidth: CGFloat { title.map { 16 + 8 + ceil(textSize($0, font: Fluent.font(13)).width) + 20 } ?? 36 }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) {
        if isEnabled { hovered = true }
        // A grayed-out button gets no hover highlight but still explains itself.
        else if let t = tooltip { ToolTipController.shared.schedule(t, for: self) }
    }
    override func mouseExited(with event: NSEvent) { hovered = false; pressed = false; ToolTipController.shared.cancel(for: self) }
    override func mouseDown(with event: NSEvent) { if isEnabled { pressed = true; ToolTipController.shared.cancel(for: self) } }
    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        pressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action?() }
    }
    private func updateTip() {
        if hovered, let t = tooltip { ToolTipController.shared.schedule(t, for: self) } else { ToolTipController.shared.cancel(for: self) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let bg = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5)
        if pressed { theme.pressed.setFill(); bg.fill() }
        else if isToggled { theme.toggled.setFill(); bg.fill() }
        else if hovered { theme.hover.setFill(); bg.fill() }
        let fg = isEnabled ? theme.text : theme.disabled
        if let title {
            let tw = ceil(textSize(title, font: Fluent.font(13)).width)
            var x = round(bounds.midX - (16 + 8 + tw) / 2)
            glyph.draw(in: NSRect(x: x, y: round(bounds.midY - 8), width: 16, height: 16), color: fg)
            x += 24
            drawText(title, in: NSRect(x: x, y: 0, width: tw + 2, height: bounds.height - 1), font: Fluent.font(13), color: fg)
        } else {
            glyph.draw(in: NSRect(x: round(bounds.midX - 8), y: round(bounds.midY - 8), width: 16, height: 16), color: fg)
        }
        if isFocused {
            theme.focus.setStroke()
            let f = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
            f.lineWidth = 2
            f.stroke()
        }
    }
}

// MARK: - Tiles

enum ClipTileMetrics {
    static let gap: CGFloat = 6
    static let radius: CGFloat = 8
    static let pad: CGFloat = 12
    static let rightColumn: CGFloat = 44
    static let minHeight: CGFloat = 72
    static let imageHeight: CGFloat = 92
    static let maxLines = 3
    static let font = NSFont.systemFont(ofSize: 13.5)
    static var lineHeight: CGFloat { ceil(font.ascender - font.descender + font.leading) + 1 }
    static let checkColumn: CGFloat = 34

    static func contentWidth(tileWidth: CGFloat, selectMode: Bool) -> CGFloat {
        max(40, tileWidth - pad - rightColumn - (selectMode ? checkColumn : 0))
    }

    static func paragraph() -> NSMutableParagraphStyle {
        let ps = NSMutableParagraphStyle()
        ps.lineBreakMode = .byWordWrapping
        ps.minimumLineHeight = lineHeight
        ps.maximumLineHeight = lineHeight
        return ps
    }

    /// Preview text as shown: leading/trailing blank space trimmed, tabs as spaces, at most a few hundred characters.
    static func displayText(_ item: ClipItem) -> String {
        let t = item.preview.replacingOccurrences(of: "\t", with: "    ").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "(blank text)" : String(t.prefix(400))
    }

    static func height(for item: ClipItem, tileWidth: CGFloat, selectMode: Bool) -> CGFloat {
        switch item.kind {
        case .image: return imageHeight
        case .files: return item.fileNames.count > 1 ? 84 : minHeight
        case .text, .richText, .url:
            let w = contentWidth(tileWidth: tileWidth, selectMode: selectMode)
            let lines = min(maxLines, lineCount(item, width: w))
            return max(hasPicture(item) ? imageHeight : minHeight, pad + CGFloat(lines) * lineHeight + pad + 14)
        }
    }

    /// Rich text with a picture in it: the picture is shown small beside the text.
    static func hasPicture(_ item: ClipItem) -> Bool { item.kind == .richText && item.pixelWidth != nil }
    static let pictureWidth: CGFloat = 76

    private static func lineCount(_ item: ClipItem, width: CGFloat) -> Int {
        let width = hasPicture(item) ? width - pictureWidth : width
        let h = (displayText(item) as NSString).boundingRect(with: NSSize(width: width, height: 10_000), options: [.usesLineFragmentOrigin],
                                                             attributes: [.font: font, .paragraphStyle: paragraph()]).height
        return max(1, Int(ceil(h / lineHeight - 0.05)))
    }

    /// Whether the tile only shows the start of its text.
    static func isCutOff(_ item: ClipItem, tileWidth: CGFloat, selectMode: Bool) -> Bool {
        switch item.kind {
        case .image, .files: return false
        case .text, .richText, .url: return lineCount(item, width: contentWidth(tileWidth: tileWidth, selectMode: selectMode)) > maxLines
        }
    }
}

protocol ClipTileDelegate: AnyObject {
    func tileClicked(_ tile: ClipTileView, clickCount: Int)
    func tileTogglePin(_ tile: ClipTileView)
    func tileShowMenu(_ tile: ClipTileView, anchor: NSView)
    func tilePastePlain(_ tile: ClipTileView)
    func tileToggleSelect(_ tile: ClipTileView)
    func tileDragBegan(_ tile: ClipTileView, event: NSEvent)
    func tileDragMoved(_ tile: ClipTileView, event: NSEvent)
    func tileDragEnded(_ tile: ClipTileView, event: NSEvent)
}

/// One history entry: a rounded rectangle with a text preview, thumbnail or file names. The pin and the ···
/// menu are always shown; Paste as Plain Text (T) and the drag handle appear on hover or keyboard focus.
final class ClipTileView: NSView {
    weak var delegate: ClipTileDelegate?
    var item: ClipItem { didSet { setAccessibilityLabel(accessibilityText); needsDisplay = true } }
    var theme = ClipTheme.light { didSet { needsDisplay = true } }
    var isFocused = false { didSet { needsDisplay = true } }
    var selectMode = false { didSet { needsDisplay = true } }
    var selectNumber: Int? { didSet { needsDisplay = true } }
    var highlightTerms: [String] = [] { didSet { needsDisplay = true } }
    var dragAllowed = true
    var isDragging = false { didSet { needsDisplay = true } }
    /// The tile Write is working on (accent outline).
    var isWriteSource = false { didSet { needsDisplay = true } }

    private enum Part { case more, pin, plain, handle, check, body }
    private var hovered = false { didSet { if hovered != oldValue { needsDisplay = true } } }
    private var hoverPart: Part? { didSet { if hoverPart != oldValue { needsDisplay = true; updateTip() } } }
    private let menuAnchor = NSView()

    init(item: ClipItem) {
        self.item = item
        super.init(frame: .zero)
        addSubview(menuAnchor)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(accessibilityText)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var accessibilityText: String {
        let what: String
        switch item.kind {
        case .image: what = item.preview
        case .files: what = "File: " + item.fileNames.joined(separator: ", ")
        default: what = String(item.preview.prefix(120))
        }
        return (item.pinned ? "Pinned. " : "") + what
    }
    override func accessibilityPerformPress() -> Bool { delegate?.tileClicked(self, clickCount: 2); return true }

    // Regions (flipped coordinates)
    private var moreRect: NSRect { NSRect(x: bounds.width - 38, y: 6, width: 30, height: 28) }
    private var pinRect: NSRect { NSRect(x: bounds.width - 38, y: bounds.height - 34, width: 30, height: 28) }
    private var plainRect: NSRect { NSRect(x: bounds.width - 70, y: bounds.height - 34, width: 30, height: 28) }
    private var handleRect: NSRect { NSRect(x: 0, y: round(bounds.midY - 14), width: 14, height: 28) }
    private var checkRect: NSRect { NSRect(x: 10, y: round(bounds.midY - 11), width: 22, height: 22) }
    private var showsExtras: Bool { (hovered || isFocused) && !selectMode }
    private var showsPlain: Bool { showsExtras && item.canPasteAsPlainText }
    private var showsHandle: Bool { showsExtras && dragAllowed }

    private func part(at p: NSPoint) -> Part {
        if selectMode { return checkRect.insetBy(dx: -6, dy: -6).contains(p) ? .check : .body }
        if moreRect.contains(p) { return .more }
        if pinRect.contains(p) { return .pin }
        if showsPlain && plainRect.contains(p) { return .plain }
        if showsHandle && handleRect.contains(p) { return .handle }
        return .body
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; ClipFullText.shared.hover(self) }
    override func mouseExited(with event: NSEvent) { hovered = false; hoverPart = nil; ClipFullText.shared.leave(self) }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { ClipFullText.shared.leave(self) }
    }
    override func mouseMoved(with event: NSEvent) {
        hovered = true
        ClipFullText.shared.hover(self)
        let p = part(at: convert(event.locationInWindow, from: nil))
        hoverPart = p == .body ? nil : p
    }
    override func resetCursorRects() {
        if showsHandle { addCursorRect(handleRect, cursor: .openHand) }
    }

    private func updateTip() {
        let text: String?
        let rect: NSRect
        switch hoverPart {
        case .more: text = "More options"; rect = moreRect
        case .pin: text = item.pinned ? "Unpin item" : "Pin item"; rect = pinRect
        case .plain: text = "Paste as plain text"; rect = plainRect
        case .handle: text = "Drag to reorder"; rect = handleRect
        default: text = nil; rect = .zero
        }
        if let text { ToolTipController.shared.schedule(text, for: self, anchor: rect) } else { ToolTipController.shared.cancel(for: self) }
    }

    override func mouseDown(with event: NSEvent) {
        ToolTipController.shared.cancel(for: self)
        ClipFullText.shared.close()
        let p = convert(event.locationInWindow, from: nil)
        switch part(at: p) {
        case .handle:
            // Follow the drag right here until the button is released. (The tile is moved to the front while it's
            // dragged, which can make AppKit lose the release; the tile then stayed stuck in its dragging state.)
            NSCursor.closedHand.set()
            delegate?.tileDragBegan(self, event: event)
            window?.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: NSEvent.foreverDuration, mode: .eventTracking) { [weak self] e, stop in
                guard let self, let e else { stop.pointee = true; return }
                if e.type == .leftMouseDragged {
                    self.delegate?.tileDragMoved(self, event: e)
                } else {
                    NSCursor.arrow.set()
                    self.delegate?.tileDragEnded(self, event: e)
                    stop.pointee = true
                }
            }
        default: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard bounds.contains(p) else { return }
        switch part(at: p) {
        case .check: delegate?.tileToggleSelect(self)
        case .more:
            menuAnchor.frame = moreRect
            delegate?.tileShowMenu(self, anchor: menuAnchor)
        case .pin: delegate?.tileTogglePin(self)
        case .plain: delegate?.tilePastePlain(self)
        case .handle: break
        case .body:
            if selectMode { delegate?.tileToggleSelect(self) } else { delegate?.tileClicked(self, clickCount: event.clickCount) }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        ClipFullText.shared.close()
        let p = convert(event.locationInWindow, from: nil)
        menuAnchor.frame = NSRect(x: p.x, y: p.y, width: 1, height: 1)
        delegate?.tileShowMenu(self, anchor: menuAnchor)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let m = ClipTileMetrics.self
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: m.radius, yRadius: m.radius)
        if isDragging {
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow(); sh.shadowBlurRadius = 10; sh.shadowOffset = NSSize(width: 0, height: -3)
            sh.shadowColor = NSColor(white: 0, alpha: theme.dark ? 0.6 : 0.25); sh.set()
            theme.tileHover.setFill(); card.fill()
            NSGraphicsContext.restoreGraphicsState()
        } else {
            (hovered ? theme.tileHover : theme.tileFill).setFill(); card.fill()
        }
        theme.tileStroke.setStroke(); card.lineWidth = 1; card.stroke()

        var left = m.pad
        if selectMode {
            drawCheckbox()
            left += m.checkColumn
        }
        let contentW = m.contentWidth(tileWidth: bounds.width, selectMode: selectMode)
        switch item.kind {
        case .image: drawImage(x: left, maxW: contentW)
        case .files: drawFiles(x: left, w: contentW)
        default: drawPreviewText(x: left, w: contentW)
        }

        // Right column: ··· always, pin always (filled when pinned), T on hover / focus.
        drawPartBackground(.more, moreRect)
        Glyph.more.draw(in: moreRect.centered(size: NSSize(width: 16, height: 16)), color: theme.text)
        drawPartBackground(.pin, pinRect)
        Glyph(rawPin: item.pinned).draw(in: pinRect.centered(size: NSSize(width: 15, height: 15)), color: theme.text)
        if showsPlain {
            drawPartBackground(.plain, plainRect)
            Glyph.plainText.draw(in: plainRect.centered(size: NSSize(width: 14, height: 14)), color: theme.text)
        }
        if showsHandle {
            Glyph.dragHandle.draw(in: handleRect.centered(size: NSSize(width: 12, height: 16)), color: theme.secondary)
        }
        if isWriteSource {
            theme.accent.setStroke()
            let f = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: m.radius, yRadius: m.radius)
            f.lineWidth = 3
            f.stroke()
        } else if isFocused {
            theme.focus.setStroke()
            let f = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: m.radius, yRadius: m.radius)
            f.lineWidth = 2
            f.stroke()
        }
    }

    private func drawPartBackground(_ p: Part, _ r: NSRect) {
        guard hoverPart == p else { return }
        theme.hover.setFill()
        NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
    }

    private func drawCheckbox() {
        let r = checkRect
        let box = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
        if let n = selectNumber {
            theme.accent.setFill(); box.fill()
            drawText("\(n)", in: r, font: Fluent.font(n > 99 ? 9 : 12, .semibold), color: theme.dark ? .black : .white, alignment: .center)
        } else {
            theme.secondary.setStroke(); box.lineWidth = 1.2; box.stroke()
        }
    }

    private func drawPreviewText(x: CGFloat, w full: CGFloat) {
        let m = ClipTileMetrics.self
        var w = full
        if m.hasPicture(item), let img = ClipStore.shared.thumbnail(of: item) {
            w -= m.pictureWidth
            let k = min(m.pictureWidth / max(1, img.size.width), (bounds.height - 20) / max(1, img.size.height))
            let size = NSSize(width: round(img.size.width * k), height: round(img.size.height * k))
            let r = NSRect(x: x + full - size.width, y: round((bounds.height - size.height) / 2), width: size.width, height: size.height)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).addClip()
            img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
            NSGraphicsContext.restoreGraphicsState()
            w -= 8
        }
        let styled = ClipStore.shared.styledText(of: item)
        let s = styled.map { String($0.string.prefix(400)) } ?? m.displayText(item)
        let a = NSMutableAttributedString(string: s, attributes: [.font: m.font, .foregroundColor: theme.text, .paragraphStyle: m.paragraph()])
        if let styled { addLook(of: styled, to: a) }
        let lower = s.lowercased() as NSString
        for term in highlightTerms where !term.isEmpty {
            var range = NSRange(location: 0, length: lower.length)
            while true {
                let found = lower.range(of: term, options: [], range: range)
                if found.location == NSNotFound { break }
                a.addAttribute(.backgroundColor, value: theme.highlight, range: found)
                let next = found.location + max(1, found.length)
                range = NSRange(location: next, length: lower.length - next)
            }
        }
        let maxH = CGFloat(m.maxLines) * m.lineHeight
        a.draw(with: NSRect(x: x, y: m.pad, width: w, height: maxH), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    /// The look the AI's tools gave the text, at the tile's own text size.
    private func addLook(of styled: NSAttributedString, to a: NSMutableAttributedString) {
        let fm = NSFontManager.shared
        styled.enumerateAttributes(in: NSRange(location: 0, length: min(styled.length, a.length))) { look, r, _ in
            if let f = look[.font] as? NSFont {
                let traits = fm.traits(of: f).intersection([.boldFontMask, .italicFontMask])
                // Text that was only made bold keeps the tile's font.
                let font = f.familyName == TileEditor.plainFont.familyName ? fm.convert(ClipTileMetrics.font, toHaveTrait: traits) : fm.convert(f, toSize: ClipTileMetrics.font.pointSize)
                a.addAttribute(.font, value: font, range: r)
            }
            for k in [NSAttributedString.Key.underlineStyle, .strikethroughStyle, .obliqueness] { if let v = look[k] { a.addAttribute(k, value: v, range: r) } }
            if let c = (look[.backgroundColor] as? NSColor)?.usingColorSpace(.sRGB) {
                a.addAttribute(.backgroundColor, value: c, range: r)
                a.addAttribute(.foregroundColor, value: light(c) ? NSColor.black : NSColor.white, range: r)
            }
            // A colour that's hard to read on this tile is shown lighter (or darker); black and white follow the theme.
            if let c = (look[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB) {
                if look[.backgroundColor] != nil { a.addAttribute(.foregroundColor, value: c, range: r) }
                else if let shown = readable(c) { a.addAttribute(.foregroundColor, value: shown, range: r) }
            }
            if look[.link] != nil { a.addAttribute(.foregroundColor, value: theme.accent, range: r) }
            if let p = look[.paragraphStyle] as? NSParagraphStyle, p.alignment == .center || p.alignment == .right {
                let q = ClipTileMetrics.paragraph(); q.alignment = p.alignment
                a.addAttribute(.paragraphStyle, value: q, range: r)
            }
        }
    }
    private func brightness(_ c: NSColor) -> CGFloat { 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent }
    private func readable(_ c: NSColor) -> NSColor? {
        let far = { (c: NSColor) in abs(self.brightness(c) - (self.theme.dark ? 0.17 : 1)) > (self.theme.dark ? 0.33 : 0.25) }
        if far(c) { return c }
        guard max(c.redComponent, c.greenComponent, c.blueComponent) - min(c.redComponent, c.greenComponent, c.blueComponent) > 0.2 else { return nil }
        return stride(from: 0.1, through: 0.8, by: 0.1).lazy.compactMap { c.blended(withFraction: $0, of: self.theme.dark ? .white : .black) }.first(where: far)
    }
    private func light(_ c: NSColor) -> Bool { brightness(c) > 0.55 }

    private func drawImage(x: CGFloat, maxW: CGFloat) {
        let h = bounds.height - 16
        guard let img = ClipStore.shared.thumbnail(of: item) else {
            ClipboardDraw.text(item.preview, at: NSPoint(x: x, y: 14), color: theme.secondary)
            return
        }
        let aspect = img.size.width / max(1, img.size.height)
        var w = min(maxW * 0.62, h * aspect)
        var ih = w / max(0.01, aspect)
        if ih > h { ih = h; w = ih * aspect }
        let r = NSRect(x: x - 4, y: round((bounds.height - ih) / 2), width: round(w), height: round(ih))
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).addClip()
        img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawFiles(x: CGFloat, w: CGFloat) {
        let icon = ClipboardDraw.fileIcon(for: item)
        let ir = NSRect(x: x - 2, y: round(bounds.midY - 16), width: 32, height: 32)
        icon.draw(in: ir, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        let names = item.fileNames.prefix(2).joined(separator: "\n") + (item.fileNames.count > 2 ? "\n+\(item.fileNames.count - 2) more" : "")
        let ps = ClipTileMetrics.paragraph()
        ps.lineBreakMode = .byTruncatingMiddle
        let a = NSAttributedString(string: names, attributes: [.font: ClipTileMetrics.font, .foregroundColor: theme.text, .paragraphStyle: ps])
        let tx = ir.maxX + 8
        let th = min(CGFloat(3) * ClipTileMetrics.lineHeight, a.boundingRect(with: NSSize(width: w - 40, height: 1000), options: [.usesLineFragmentOrigin]).height)
        a.draw(with: NSRect(x: tx, y: round(bounds.midY - th / 2), width: w - 40, height: th + 2), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

extension Glyph {
    init(rawPin pinned: Bool) { self = pinned ? .pinFilled : .pin }
}

enum ClipboardDraw {
    static func text(_ s: String, at p: NSPoint, color: NSColor) {
        (s as NSString).draw(at: p, withAttributes: [.font: ClipTileMetrics.font, .foregroundColor: color])
    }

    private static var iconCache: [UUID: NSImage] = [:]
    static func fileIcon(for item: ClipItem) -> NSImage {
        if let i = iconCache[item.id] { return i }
        let urls = ClipStore.shared.snapshot(of: item).fileURLs
        let icon: NSImage
        if urls.count == 1, FileManager.default.fileExists(atPath: urls[0].path) { icon = NSWorkspace.shared.icon(forFile: urls[0].path) }
        else if urls.count > 1 { icon = NSWorkspace.shared.icon(for: .folder) }
        else { icon = NSWorkspace.shared.icon(for: .data) }
        iconCache[item.id] = icon
        return icon
    }
}

// MARK: - List

/// Scrolling list of tiles. Only the tiles in view are created, so a long history stays fast.
final class ClipListView: NSView, ClipTileDelegate {
    weak var owner: ClipboardView?
    var theme = ClipTheme.light { didSet { tiles.values.forEach { $0.theme = theme } } }
    private(set) var items: [ClipItem] = []
    var selectMode = false
    var selection = ClipSelectionOrder()
    /// The tile last checked or unchecked in Select mode: Shift-clicking another checks everything in between.
    var selectAnchor: UUID?
    var highlightTerms: [String] = []
    var dragEnabled = true
    /// Floating panel: one click pastes. Main window: one click selects, double-click pastes.
    var singleClickPastes = false
    var focusedID: UUID? { didSet { if focusedID != oldValue { refreshTiles(); owner?.listFocusMoved() } } }
    /// While Write is open: the tile it works on, and clicks choose a tile instead of pasting.
    var writeMode = false
    var writeSourceID: UUID? { didSet { if writeSourceID != oldValue { refreshTiles() } } }

    private var frames: [NSRect] = []
    private var tiles: [UUID: ClipTileView] = [:]
    private var heights: [String: CGFloat] = [:]
    private let dropLine = NSView()
    private var dragID: UUID?
    private var dragGrab: CGFloat = 0
    private var dropIndex: Int?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        dropLine.wantsLayer = true
        dropLine.isHidden = true
        addSubview(dropLine)
    }
    required init?(coder: NSCoder) { fatalError() }

    func reload(_ newItems: [ClipItem]) {
        items = newItems
        let ids = Set(items.map { $0.id })
        for (id, t) in tiles where !ids.contains(id) { t.removeFromSuperview(); tiles[id] = nil }
        relayout()
    }

    func index(of id: UUID?) -> Int? { id.flatMap { i in items.firstIndex { $0.id == i } } }

    func relayout() {
        let w = max(60, superview?.bounds.width ?? bounds.width)
        var y: CGFloat = 0
        frames = items.map { it in
            let key = "\(it.id.uuidString)|\(Int(w))|\(selectMode)|\(it.preview.count)"
            let h = heights[key] ?? {
                let v = ClipTileMetrics.height(for: it, tileWidth: w, selectMode: selectMode)
                heights[key] = v
                return v
            }()
            defer { y += h + ClipTileMetrics.gap }
            return NSRect(x: 0, y: y, width: w, height: h)
        }
        let contentH = max(0, y - ClipTileMetrics.gap)
        setFrameSize(NSSize(width: w, height: max(contentH, superview?.bounds.height ?? 0)))
        layoutVisible()
    }

    /// Creates / positions tiles for the visible part of the list and removes the rest.
    func layoutVisible() {
        let vis = visibleRect.insetBy(dx: 0, dy: -240)
        var keep = Set<UUID>()
        for (i, f) in frames.enumerated() where f.intersects(vis) {
            let it = items[i]
            keep.insert(it.id)
            let t = tiles[it.id] ?? {
                let nt = ClipTileView(item: it)
                nt.delegate = self
                addSubview(nt, positioned: .below, relativeTo: dropLine)
                tiles[it.id] = nt
                return nt
            }()
            if t.item != it { t.item = it }
            if dragID != it.id { t.frame = f }
            configure(t)
        }
        for (id, t) in tiles where !keep.contains(id) && id != dragID { t.removeFromSuperview(); tiles[id] = nil }
    }

    private func configure(_ t: ClipTileView) {
        t.theme = theme
        t.isFocused = t.item.id == focusedID
        t.selectMode = selectMode
        t.selectNumber = selection.number(of: t.item.id)
        t.highlightTerms = highlightTerms
        t.dragAllowed = dragEnabled
        t.isWriteSource = writeMode && t.item.id == writeSourceID
        t.window?.invalidateCursorRects(for: t)
    }

    func refreshTiles() { tiles.values.forEach { configure($0) } }
    /// The on-screen tile for `id`, if it's currently created (in view).
    func tileView(_ id: UUID) -> NSView? { tiles[id] }

    func scrollToFocused() {
        guard let i = index(of: focusedID) else { return }
        scrollToVisible(frames[i].insetBy(dx: 0, dy: -4))
        layoutVisible()
    }

    func frame(of id: UUID) -> NSRect? { index(of: id).map { frames[$0] } }

    // MARK: ClipTileDelegate

    func tileClicked(_ tile: ClipTileView, clickCount: Int) {
        focusedID = tile.item.id
        // While Write is open, one click picks the tile to work on and a double-click pastes it.
        if writeMode {
            if clickCount >= 2 { owner?.paste([tile.item], plain: false) } else { owner?.chooseWriteSource(tile.item) }
            return
        }
        owner?.listFocused()
        if clickCount >= 2 || (singleClickPastes && clickCount == 1) { owner?.paste([tile.item], plain: false) }
    }
    func tileTogglePin(_ tile: ClipTileView) { owner?.togglePin(tile.item) }
    func tileShowMenu(_ tile: ClipTileView, anchor: NSView) {
        focusedID = tile.item.id
        owner?.showItemMenu(tile.item, anchor: anchor)
    }
    func tilePastePlain(_ tile: ClipTileView) { owner?.paste([tile.item], plain: true) }
    func tileToggleSelect(_ tile: ClipTileView) {
        toggleSelection(tile.item.id, extend: NSEvent.modifierFlags.contains(.shift))
    }

    /// Checks or unchecks one tile; with `extend` (Shift held), checks every tile from the last one clicked to this one.
    func toggleSelection(_ id: UUID, extend: Bool) {
        if extend, let a = selectAnchor, let i = index(of: a), let j = index(of: id) {
            selection.add(items[min(i, j)...max(i, j)].map { $0.id })
        } else {
            selection.toggle(id)
        }
        selectAnchor = id
        focusedID = id
        refreshTiles()
        owner?.selectionChanged()
    }

    func tileDragBegan(_ tile: ClipTileView, event: NSEvent) {
        guard dragEnabled else { return }
        dragID = tile.item.id
        let p = convert(event.locationInWindow, from: nil)
        dragGrab = p.y - tile.frame.minY
        tile.isDragging = true
        addSubview(tile, positioned: .below, relativeTo: dropLine)
        dropLine.layer?.backgroundColor = theme.accent.cgColor
    }

    func tileDragMoved(_ tile: ClipTileView, event: NSEvent) {
        guard dragID == tile.item.id else { return }
        let p = convert(event.locationInWindow, from: nil)
        var f = tile.frame
        f.origin.y = max(0, min(bounds.height - f.height, p.y - dragGrab))
        tile.frame = f
        autoscroll(with: event)
        // Drop position among the entries of the same section (pinned or history).
        let pinned = tile.item.pinned
        let others = items.enumerated().filter { $0.element.pinned == pinned && $0.element.id != tile.item.id }
        guard !others.isEmpty else { dropLine.isHidden = true; dropIndex = 0; return }
        let mid = f.midY
        let idx = others.filter { frames[$0.offset].midY < mid }.count
        dropIndex = idx
        let lineY: CGFloat = idx < others.count ? frames[others[idx].offset].minY - ClipTileMetrics.gap / 2 : frames[others[others.count - 1].offset].maxY + ClipTileMetrics.gap / 2
        dropLine.frame = NSRect(x: 6, y: lineY - 1, width: bounds.width - 12, height: 2)
        dropLine.isHidden = false
    }

    func tileDragEnded(_ tile: ClipTileView, event: NSEvent) {
        defer {
            dragID = nil
            dropIndex = nil
            dropLine.isHidden = true
            tile.isDragging = false
        }
        guard dragID == tile.item.id else { return }
        if let idx = dropIndex { owner?.moveItem(tile.item, toSectionIndex: idx) } else { relayout() }
    }
}
