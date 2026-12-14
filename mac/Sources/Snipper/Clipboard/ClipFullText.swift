import AppKit

/// The whole text of a tile that only shows the start of it, beside the clipboard while the mouse rests on the tile
/// (Linux: FullText.qml). It never takes the keyboard or a click, and it's off to the side so it covers no tile.
final class ClipFullText {
    static let shared = ClipFullText()
    static let mostCharacters = 6000
    static let maxWidth: CGFloat = 420
    static let gap: CGFloat = 6

    private var window: NSPanel?
    private var timer: Timer?
    private weak var tile: ClipTileView?

    /// The mouse is on `t` (called again as it moves).
    func hover(_ t: ClipTileView) {
        guard t !== tile else { return }
        close()
        guard !t.isDragging, ClipTileMetrics.isCutOff(t.item, tileWidth: t.bounds.width, selectMode: t.selectMode) else { return }
        tile = t
        wait()
    }

    /// The mouse left `t`.
    func leave(_ t: ClipTileView) { if t === tile { close() } }

    /// The list is scrolling: wait until it's still again.
    func later() {
        guard tile != nil else { return }
        hide()
        wait()
    }

    func close() {
        tile = nil
        hide()
    }

    private func hide() {
        timer?.invalidate(); timer = nil
        window?.orderOut(nil); window = nil
    }

    private func wait() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in self?.show() }
    }

    private func show() {
        guard let t = tile, let win = t.window, win.isVisible, !FluentMenu.isOpen, let screen = win.screen,
              let text = ClipStore.shared.plainText(of: t.item) else { close(); return }
        let vf = screen.visibleFrame
        let (side, room) = Self.side(of: win.frame, in: vf)
        let v = ClipFullTextView(text: text, theme: t.theme, maxWidth: room, maxHeight: max(120, vf.height * 0.7))
        let top = win.convertToScreen(t.convert(t.bounds, to: nil)).maxY
        let f = Self.frame(size: v.frame.size, beside: win.frame, right: side, top: top, in: vf)
        let p = NSPanel(contentRect: f, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = NSWindow.Level(rawValue: max(NSWindow.Level.popUpMenu.rawValue, win.level.rawValue + 1))
        p.ignoresMouseEvents = true
        p.sharingType = .none
        p.contentView = v
        p.orderFront(nil)
        window = p
    }

    /// Right of the clipboard if there's room, else the side with more of it; and how wide the text may be there.
    static func side(of win: NSRect, in vf: NSRect) -> (right: Bool, width: CGFloat) {
        let right = vf.maxX - win.maxX - gap - 8, left = win.minX - vf.minX - gap - 8
        let onRight = right >= maxWidth || right >= left
        return (onRight, max(160, min(maxWidth, onRight ? right : left)))
    }

    /// Level with the tile's top, moved up as far as needed to stay on the screen.
    static func frame(size: NSSize, beside win: NSRect, right: Bool, top: CGFloat, in vf: NSRect) -> NSRect {
        let x = right ? win.maxX + gap : win.minX - gap - size.width
        let y = min(vf.maxY - 8 - size.height, max(vf.minY + 8, top - size.height))
        return NSRect(x: round(x), y: round(y), width: size.width, height: size.height)
    }
}

final class ClipFullTextView: NSView {
    private let theme: ClipTheme
    private let body: NSAttributedString
    private let note: String?
    private let bodyRect: NSRect
    static let pad: CGFloat = 12

    init(text full: String, theme: ClipTheme, maxWidth: CGFloat, maxHeight: CGFloat) {
        self.theme = theme
        let m = ClipTileMetrics.self
        let pad = Self.pad
        let text = full.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\t", with: "    ")
            .trimmingCharacters(in: .newlines)
        let shown = String(text.prefix(ClipFullText.mostCharacters))
        body = NSAttributedString(string: shown, attributes: [.font: m.font, .foregroundColor: theme.text, .paragraphStyle: m.paragraph()])
        let need = body.boundingRect(with: NSSize(width: maxWidth - 2 * pad, height: 1_000_000), options: [.usesLineFragmentOrigin]).size
        let most = max(4, floor((maxHeight - 2 * pad - 24) / m.lineHeight)) * m.lineHeight
        let partial = shown.count < text.count || need.height > most + 1
        note = partial ? "This is the start of \(NumberFormatter.localizedString(from: NSNumber(value: text.count), number: .decimal)) characters. Pasting gives all of it." : nil
        let noteW = note.map { ceil(textSize($0, font: Fluent.caption).width) } ?? 0
        let w = min(maxWidth - 2 * pad, max(96, ceil(need.width) + 1, noteW))
        let h = partial ? most : ceil(need.height)
        bodyRect = NSRect(x: pad, y: pad, width: w, height: h)
        super.init(frame: NSRect(x: 0, y: 0, width: w + 2 * pad, height: h + 2 * pad + (partial ? 24 : 0)))
    }
    required init?(coder: NSCoder) { fatalError() }

    var isPartial: Bool { note != nil }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor(hex: theme.dark ? 0x2C2C2C : 0xF9F9F9).setFill(); p.fill()
        NSColor(white: theme.dark ? 1 : 0, alpha: theme.dark ? 0.14 : 0.16).setStroke(); p.stroke()
        body.draw(with: bodyRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if let note {
            let ps = NSMutableParagraphStyle(); ps.lineBreakMode = .byTruncatingTail
            (note as NSString).draw(in: NSRect(x: Self.pad, y: bounds.height - Self.pad - 16, width: bodyRect.width, height: 16),
                                    withAttributes: [.font: Fluent.caption, .foregroundColor: theme.secondary, .paragraphStyle: ps])
        }
    }
}
