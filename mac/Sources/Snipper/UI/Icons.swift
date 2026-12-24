import AppKit

/// Independently drawn outline icons in the style of the Windows 11 Fluent icon set.
/// Each glyph is designed on a 16 x 16 grid (flipped: y grows downwards) with ~1 pt strokes.
enum Glyph: CaseIterable {
    case add, camera, video, rectSnip, windowSnip, fullscreenSnip, freeformSnip, scrollSnip
    case timerOff, timer3, timer5, timer10, ocr, more, folderOpen, settings, close
    case minimize, maximize, chevronDown, chevronUp, back, pen, highlighter, eraser, shapes, text
    case crop, textActions, undo, redo, save, copy, share, zoom, print, pictures
    case quickMarkup, colorPicker, mic, systemAudio, pause, stop, record, check, cancel
    case singleLine, table, language, line, arrow, rectangle, oval, touch
    case clipboard, pin, pinFilled, search, emoji, imagePlayground, writingTools, dragHandle, plainText, trash, sendToTop, selectMode, intelligence
}

private final class G {
    let p = NSBezierPath()
    let fill = NSBezierPath()
    func line(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) { p.move(to: NSPoint(x: a, y: b)); p.line(to: NSPoint(x: c, y: d)) }
    func poly(_ pts: [(CGFloat, CGFloat)], close: Bool = false) {
        guard let f = pts.first else { return }
        p.move(to: NSPoint(x: f.0, y: f.1))
        for q in pts.dropFirst() { p.line(to: NSPoint(x: q.0, y: q.1)) }
        if close { p.close() }
    }
    func rrect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) { p.append(NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)) }
    func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { p.append(NSBezierPath(ovalIn: NSRect(x: x, y: y, width: w, height: h))) }
    func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) { fill.append(NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))) }
    func arc(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, _ a0: CGFloat, _ a1: CGFloat, cw: Bool = false) {
        let b = NSBezierPath()
        b.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: r, startAngle: a0, endAngle: a1, clockwise: cw)
        p.append(b)
    }
    func curve(_ x0: CGFloat, _ y0: CGFloat, _ c1x: CGFloat, _ c1y: CGFloat, _ c2x: CGFloat, _ c2y: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        p.move(to: NSPoint(x: x0, y: y0))
        p.curve(to: NSPoint(x: x, y: y), controlPoint1: NSPoint(x: c1x, y: c1y), controlPoint2: NSPoint(x: c2x, y: c2y))
    }
}

extension Glyph {
    /// Draws an SF Symbol tinted `color` into `rect`; false if this macOS doesn't have it.
    private static func drawSystemSymbol(_ name: String, in rect: NSRect, color: NSColor) -> Bool {
        let cfg = NSImage.SymbolConfiguration(pointSize: rect.height * 0.8, weight: .light)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return false }
        let s = img.size
        let r = NSRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height)
        img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        return true
    }

    /// Draws the glyph scaled into `rect` (the rect is treated as a 16 x 16 design box).
    func draw(in rect: NSRect, color: NSColor, weight: CGFloat = 1.0) {
        guard let ctx = NSGraphicsContext.current else { return }
        // AI uses Apple's writing-tools symbol where macOS has it (the hand-drawn sparkles otherwise).
        if self == .intelligence, Self.drawSystemSymbol("apple.writing.tools", in: rect, color: color) { return }
        let g = G()
        build(g)
        ctx.saveGraphicsState()
        // The drawing's own direction, not the focused view's: an image drawn inside a view can differ from it.
        let flipped = !ctx.isFlipped
        let t = NSAffineTransform()
        if flipped {
            t.translateX(by: rect.minX, yBy: rect.maxY)
            t.scaleX(by: rect.width / 16, yBy: -rect.height / 16)
        } else {
            t.translateX(by: rect.minX, yBy: rect.minY)
            t.scaleX(by: rect.width / 16, yBy: rect.height / 16)
        }
        t.concat()
        color.setStroke()
        color.setFill()
        g.p.lineWidth = weight * 16 / max(rect.width, 1) // ~1 pt on screen regardless of icon size
        g.p.lineCapStyle = .round
        g.p.lineJoinStyle = .round
        g.p.stroke()
        g.fill.fill()
        ctx.restoreGraphicsState()
    }

    private func build(_ g: G) {
        switch self {
        case .add:
            g.line(8, 2.5, 8, 13.5); g.line(2.5, 8, 13.5, 8)
        case .camera:
            g.p.move(to: NSPoint(x: 1.5, y: 5.5))
            g.p.appendRoundedRect(NSRect(x: 1.5, y: 4, width: 13, height: 9.5), xRadius: 2, yRadius: 2)
            g.poly([(5.2, 4), (6.2, 2.5), (9.8, 2.5), (10.8, 4)])
            g.oval(5.5, 6.2, 5, 5)
        case .video:
            g.rrect(1.5, 4, 9, 8, 1.8)
            g.poly([(10.5, 7), (14.5, 4.8), (14.5, 11.2), (10.5, 9)], close: true)
        case .rectSnip:
            g.poly([(9.5, 12.5), (3.5, 12.5), (2.5, 11.5), (2.5, 4.5), (3.5, 3.5), (12.5, 3.5), (13.5, 4.5), (13.5, 9)])
            g.line(12, 10.5, 12, 15); g.line(9.8, 12.8, 14.2, 12.8)
        case .windowSnip:
            g.rrect(2.5, 3, 11, 10, 1.5); g.line(2.5, 5.8, 13.5, 5.8)
            g.line(11.5, 10, 11.5, 14.5); g.line(9.3, 12.2, 13.7, 12.2)
        case .fullscreenSnip:
            g.rrect(1.5, 3, 13, 10, 1.5)
            g.poly([(4, 7), (4, 5.5), (5.5, 5.5)]); g.poly([(10.5, 5.5), (12, 5.5), (12, 7)])
            g.poly([(4, 9), (4, 10.5), (5.5, 10.5)]); g.poly([(10.5, 10.5), (12, 10.5), (12, 9)])
        case .freeformSnip:
            g.curve(9, 12.5, 4, 14, 1, 10, 2.5, 6.5)
            g.p.curve(to: NSPoint(x: 11, y: 3), controlPoint1: NSPoint(x: 4, y: 3), controlPoint2: NSPoint(x: 8, y: 1.5))
            g.p.curve(to: NSPoint(x: 13.5, y: 9), controlPoint1: NSPoint(x: 14, y: 4.5), controlPoint2: NSPoint(x: 14.5, y: 7))
            g.line(12, 10.5, 12, 15); g.line(9.8, 12.8, 14.2, 12.8)
        case .scrollSnip:
            g.rrect(3, 1.5, 10, 13, 1.5); g.line(5.5, 5, 10.5, 5); g.line(5.5, 8, 10.5, 8); g.line(5.5, 11, 9, 11)
        case .timerOff:
            g.arc(8, 9, 5.5, 300, 250, cw: false)
            g.line(6.5, 1.5, 9.5, 1.5); g.line(8, 9, 8, 6)
            g.line(2, 2.5, 14, 15)
        case .timer3, .timer5, .timer10:
            g.arc(8, 9, 5.5, 60, 20, cw: false)
            g.line(6.5, 1.5, 9.5, 1.5); g.line(8, 9, 8, 6)
        case .ocr:
            g.poly([(2, 5), (2, 3.5), (3.5, 2), (5, 2)]); g.poly([(11, 2), (12.5, 2), (14, 3.5), (14, 5)])
            g.poly([(2, 11), (2, 12.5), (3.5, 14), (5, 14)]); g.poly([(11, 14), (12.5, 14), (14, 12.5), (14, 11)])
            g.line(5, 5.5, 11, 5.5); g.line(5, 8, 11, 8); g.line(5, 10.5, 9, 10.5)
        case .more:
            g.dot(3, 8, 1.1); g.dot(8, 8, 1.1); g.dot(13, 8, 1.1)
        case .folderOpen:
            g.poly([(1.5, 12.5), (1.5, 4), (2.5, 3), (6, 3), (7.5, 4.5), (12, 4.5), (13, 5.5), (13, 7)])
            g.poly([(1.5, 12.5), (3.6, 7.5), (4.6, 7), (14.5, 7), (12.5, 12.5), (1.5, 12.5)], close: true)
        case .settings:
            let c = NSPoint(x: 8, y: 8)
            let teeth = 8
            let b = NSBezierPath()
            for i in 0..<(teeth * 2) {
                let a = CGFloat(i) * .pi / CGFloat(teeth) + .pi / CGFloat(teeth * 2)
                let r: CGFloat = i % 2 == 0 ? 6.4 : 5.0
                let a0 = a - .pi / CGFloat(teeth * 2) * 0.62, a1 = a + .pi / CGFloat(teeth * 2) * 0.62
                let p0 = NSPoint(x: c.x + r * cos(a0), y: c.y + r * sin(a0)), p1 = NSPoint(x: c.x + r * cos(a1), y: c.y + r * sin(a1))
                if i == 0 { b.move(to: p0) } else { b.line(to: p0) }
                b.line(to: p1)
            }
            b.close(); g.p.append(b)
            g.oval(5.8, 5.8, 4.4, 4.4)
        case .close, .cancel:
            g.line(3.5, 3.5, 12.5, 12.5); g.line(12.5, 3.5, 3.5, 12.5)
        case .minimize:
            g.line(3, 8, 13, 8)
        case .maximize:
            g.rrect(3.5, 3.5, 9, 9, 1)
        case .chevronDown:
            g.poly([(3.5, 6), (8, 10.5), (12.5, 6)])
        case .chevronUp:
            g.poly([(3.5, 10), (8, 5.5), (12.5, 10)])
        case .back:
            g.line(2.5, 8, 14, 8); g.poly([(7.5, 3), (2.5, 8), (7.5, 13)])
        case .pen:
            g.poly([(2.5, 13.5), (3.2, 10.5), (11, 2.7), (13.3, 5), (5.5, 12.8), (2.5, 13.5)], close: true)
            g.line(9.6, 4.1, 11.9, 6.4)
        case .highlighter:
            g.poly([(4, 10), (10.5, 2.5), (14, 5.5), (7, 12.5), (4, 10)], close: true)
            g.poly([(4, 10), (2.5, 13.5), (5.5, 13.5), (7, 12.5)])
        case .eraser:
            g.poly([(6, 13.5), (2.5, 10), (9.5, 3), (14, 7.5), (8, 13.5), (6, 13.5)], close: true)
            g.line(5.5, 7, 10, 11.5); g.line(8, 13.5, 14, 13.5)
        case .shapes:
            g.oval(1.5, 1.5, 7.5, 7.5)
            g.rrect(6.5, 6.5, 8, 8, 1.2)
        case .text:
            g.line(3, 3, 13, 3); g.line(8, 3, 8, 13.5); g.line(6, 13.5, 10, 13.5)
            g.line(3, 3, 3, 4.5); g.line(13, 3, 13, 4.5)
        case .crop:
            g.poly([(4, 1.5), (4, 12), (14.5, 12)]); g.poly([(1.5, 4), (12, 4), (12, 14.5)])
        case .textActions:
            g.poly([(2, 5), (2, 3.5), (3.5, 2), (5, 2)]); g.poly([(11, 2), (12.5, 2), (14, 3.5), (14, 5)])
            g.poly([(2, 11), (2, 12.5), (3.5, 14), (5, 14)]); g.poly([(11, 14), (12.5, 14), (14, 12.5), (14, 11)])
            g.poly([(5.5, 11), (8, 5), (10.5, 11)]); g.line(6.4, 9, 9.6, 9)
        case .undo:
            g.poly([(5.5, 2.5), (2.5, 5.5), (5.5, 8.5)])
            g.curve(2.5, 5.5, 2.5, 5.5, 14, 4, 13.5, 9.5)
            g.p.curve(to: NSPoint(x: 8, y: 13.5), controlPoint1: NSPoint(x: 13.2, y: 12.5), controlPoint2: NSPoint(x: 10.5, y: 13.5))
        case .redo:
            g.poly([(10.5, 2.5), (13.5, 5.5), (10.5, 8.5)])
            g.curve(13.5, 5.5, 13.5, 5.5, 2, 4, 2.5, 9.5)
            g.p.curve(to: NSPoint(x: 8, y: 13.5), controlPoint1: NSPoint(x: 2.8, y: 12.5), controlPoint2: NSPoint(x: 5.5, y: 13.5))
        case .save:
            g.poly([(2.5, 13.5), (2.5, 3.5), (3.5, 2.5), (11, 2.5), (13.5, 5), (13.5, 12.5), (12.5, 13.5), (2.5, 13.5)], close: true)
            g.poly([(5, 2.5), (5, 5.5), (10, 5.5), (10, 2.5)])
            g.rrect(4.5, 8.5, 7, 5, 0.5)
        case .copy:
            g.rrect(5, 1.5, 8.5, 10.5, 1.5)
            g.poly([(3, 4.5), (2.5, 5.5), (2.5, 12.5), (4, 14.5), (10, 14.5), (11, 13.5)])
        case .share:
            g.poly([(9.5, 2), (14, 6), (9.5, 10)])
            g.curve(14, 6, 14, 6, 5, 4.5, 3.5, 13)
        case .zoom:
            g.oval(2, 2, 9, 9); g.line(9.6, 9.6, 14, 14); g.line(6.5, 4.5, 6.5, 8.5); g.line(4.5, 6.5, 8.5, 6.5)
        case .print:
            g.poly([(4, 5), (4, 2), (12, 2), (12, 5)])
            g.rrect(1.5, 5, 13, 6.5, 1.5)
            g.rrect(4, 9, 8, 5.5, 0.5)
        case .pictures:
            g.rrect(1.5, 2.5, 13, 11, 1.5)
            g.poly([(1.5, 11.5), (5.5, 7.5), (9.5, 11.5)]); g.poly([(8, 10), (10.5, 7.5), (14.5, 11.5)])
            g.oval(10, 4.5, 2, 2)
        case .quickMarkup:
            g.poly([(8, 13.5), (3, 13.5), (1.5, 12), (1.5, 3.5), (3, 2), (12.5, 2), (14, 3.5), (14, 7)])
            g.poly([(1.5, 10.5), (4.5, 7.5), (7, 10)]); g.oval(9.5, 4, 2, 2)
            g.poly([(9, 14.5), (9.4, 12.6), (13.5, 8.5), (15, 10), (10.9, 14.1), (9, 14.5)], close: true)
        case .colorPicker:
            g.poly([(2, 14), (2.5, 11.5), (8.5, 5.5), (10.5, 7.5), (4.5, 13.5), (2, 14)], close: true)
            g.poly([(7.3, 4.3), (11.7, 8.7)])
            g.curve(9.4, 6.6, 9.4, 6.6, 12, 4, 12, 4)
            g.oval(10.3, 1.8, 3.9, 3.9)
        case .mic:
            g.rrect(5.5, 1.5, 5, 8.5, 2.5)
            g.curve(3, 7.5, 3, 11, 5.5, 12.5, 8, 12.5)
            g.p.curve(to: NSPoint(x: 13, y: 7.5), controlPoint1: NSPoint(x: 10.5, y: 12.5), controlPoint2: NSPoint(x: 13, y: 11))
            g.line(8, 12.5, 8, 14.5)
        case .systemAudio:
            g.rrect(1.5, 2.5, 13, 9, 1.5); g.line(4, 14, 7, 14)
            g.poly([(9, 8), (10.5, 8), (12.5, 6), (12.5, 13.5), (10.5, 11.5), (9, 11.5)], close: true)
        case .pause:
            g.rrect(4, 3, 2.5, 10, 0.8); g.rrect(9.5, 3, 2.5, 10, 0.8)
        case .stop:
            g.rrect(3.5, 3.5, 9, 9, 1.5)
        case .record:
            g.dot(8, 8, 5)
        case .check:
            g.poly([(2.5, 8.5), (6, 12), (13.5, 4.5)])
        case .clipboard:
            g.rrect(3, 3, 10, 11.5, 1.5); g.rrect(5.5, 1.5, 5, 3, 1)
            g.line(5.5, 8, 10.5, 8); g.line(5.5, 10.5, 9, 10.5)
        case .pin, .pinFilled:
            let head: [(CGFloat, CGFloat)] = [(9.6, 1.8), (14.2, 6.4), (12.7, 7.3), (10.2, 9.8), (10.6, 12.6), (9.4, 13.6), (2.4, 6.6), (3.4, 5.4), (6.2, 5.8), (8.7, 3.3)]
            g.poly(head, close: true)
            g.line(5.9, 10.1, 1.8, 14.2)
            if self == .pinFilled {
                g.fill.move(to: NSPoint(x: head[0].0, y: head[0].1))
                for q in head.dropFirst() { g.fill.line(to: NSPoint(x: q.0, y: q.1)) }
                g.fill.close()
            }
        case .search:
            g.oval(2, 2, 8.5, 8.5); g.line(9.3, 9.3, 14, 14)
        case .emoji:
            g.oval(1.5, 1.5, 13, 13); g.dot(5.8, 6.4, 0.95); g.dot(10.2, 6.4, 0.95)
            g.curve(4.9, 9.6, 6.3, 12.2, 9.7, 12.2, 11.1, 9.6)
        case .imagePlayground:
            g.rrect(1.5, 4.5, 10, 10, 2)
            g.poly([(3, 12.5), (5.8, 9.2), (7.6, 11), (9, 9.8), (10.5, 12.5)])
            g.line(12.8, 1, 12.8, 6.2); g.line(10.2, 3.6, 15.4, 3.6)
        case .writingTools:
            g.poly([(2, 14), (2.6, 11.4), (10.4, 3.6), (12.4, 5.6), (4.6, 13.4)], close: true)
            g.line(9, 5, 11, 7)
            g.line(13.2, 9, 13.2, 13); g.line(11.2, 11, 15.2, 11)
        case .intelligence:
            // Sparkles: a large four-point star and a small one.
            g.poly([(7, 2), (8.4, 6.6), (13, 8), (8.4, 9.4), (7, 14), (5.6, 9.4), (1, 8), (5.6, 6.6)], close: true)
            g.poly([(12.5, 1), (13.1, 2.9), (15, 3.5), (13.1, 4.1), (12.5, 6), (11.9, 4.1), (10, 3.5), (11.9, 2.9)], close: true)
        case .dragHandle:
            for y in [4.0, 8.0, 12.0] as [CGFloat] { g.dot(6, y, 0.95); g.dot(10, y, 0.95) }
        case .plainText:
            g.line(3.5, 3, 12.5, 3); g.line(8, 3, 8, 13.5); g.line(6.2, 13.5, 9.8, 13.5)
        case .trash:
            g.line(2.5, 4, 13.5, 4); g.poly([(6, 4), (6, 2.3), (10, 2.3), (10, 4)])
            g.poly([(3.8, 4), (4.7, 13.7), (11.3, 13.7), (12.2, 4)])
            g.line(6.8, 6.6, 7, 11.2); g.line(9.2, 6.6, 9, 11.2)
        case .sendToTop:
            g.line(3, 2.5, 13, 2.5); g.poly([(4.5, 9), (8, 5.5), (11.5, 9)]); g.line(8, 5.5, 8, 14)
        case .selectMode:
            g.rrect(2, 2, 12, 12, 2); g.poly([(4.8, 8.2), (7, 10.4), (11.4, 6)])
        case .singleLine:
            g.line(2, 8, 14, 8); g.poly([(11.5, 5.5), (14, 8), (11.5, 10.5)]); g.line(2, 4, 2, 12)
        case .table:
            g.rrect(1.5, 2.5, 13, 11, 1.5); g.line(1.5, 6, 14.5, 6); g.line(1.5, 9.8, 14.5, 9.8); g.line(6, 2.5, 6, 13.5)
        case .language:
            g.oval(2, 2, 12, 12); g.line(2, 8, 14, 8)
            g.p.appendOval(in: NSRect(x: 5.2, y: 2, width: 5.6, height: 12))
        case .line:
            g.line(3, 13, 13, 3)
        case .arrow:
            g.line(3, 13, 13, 3); g.poly([(7, 3), (13, 3), (13, 9)])
        case .rectangle:
            g.rrect(2.5, 3.5, 11, 9, 0.5)
        case .oval:
            g.oval(2, 3.5, 12, 9)
        case .touch:
            g.rrect(5.5, 5, 3.5, 9.5, 1.75)
            g.arc(7.25, 5.8, 4.2, 200, 340, cw: false)
        }
    }
}

/// Small number badge for the timer glyphs (3 / 5 / 10), drawn as text at the lower right.
func drawTimerBadge(_ glyph: Glyph, in rect: NSRect, color: NSColor) {
    let label: String
    switch glyph {
    case .timer3: label = "3"
    case .timer5: label = "5"
    case .timer10: label = "10"
    default: return
    }
    let f = NSFont.systemFont(ofSize: rect.height * 0.45, weight: .semibold)
    let s = textSize(label, font: f)
    drawText(label, at: NSPoint(x: rect.midX - s.width / 2, y: rect.minY + rect.height * 0.56 - s.height / 2), font: f, color: color)
}
