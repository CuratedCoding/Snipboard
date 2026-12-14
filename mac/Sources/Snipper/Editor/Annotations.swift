import AppKit

enum EditorTool { case none, pen, highlighter, eraser, shape, text }
enum ShapeKind: CaseIterable { case line, arrow, rectangle, oval
    var title: String {
        switch self { case .line: return "Straight line"; case .arrow: return "Arrow"; case .rectangle: return "Square"; case .oval: return "Oval" }
    }
    var glyph: Glyph {
        switch self { case .line: return .line; case .arrow: return .arrow; case .rectangle: return .rectangle; case .oval: return .oval }
    }
}

/// Shape colours.
let annotationPalette: [(String, UInt32)] = [
    ("Black", 0x000000), ("White", 0xFFFFFF), ("Silver", 0xC0C0C0), ("Gray", 0x808080), ("Iron gray", 0x4C4A48), ("Dark gray", 0x3B3A39),
    ("Red", 0xE81123), ("Red-orange", 0xF7630C), ("Orange", 0xFF8C00), ("Gold", 0xFFB900), ("Yellow", 0xFFF100), ("Beige", 0xF0E6D2),
    ("Grass green", 0x8CBD18), ("Green", 0x107C10), ("Dark green", 0x004B1C), ("Teal", 0x00B7C3), ("Blue", 0x0078D4), ("Indigo", 0x3A0CA3),
    ("Violet", 0x8764B8), ("Purple", 0x5C2D91), ("Magenta", 0xE3008C), ("Light brown", 0xC19C6F), ("Brown", 0x8E562E), ("Dark brown", 0x4D2E14),
    ("Pastel pink", 0xF4B7D5), ("Pastel orange", 0xFFC89A), ("Pastel yellow", 0xFFF3A3), ("Pastel green", 0xB8E6B0), ("Pastel blue", 0xA9D3F5), ("Pastel purple", 0xD2B8F0),
]

/// Stroke sizes offered for the pen and highlighter.
let penSizes: [CGFloat] = [1, 2, 4, 8, 12]
let highlighterSizes: [CGFloat] = [8, 12, 16, 24, 32]

struct InkStroke {
    var points: [CGPoint]      // image pixels
    var color: NSColor
    var width: CGFloat         // image pixels
    var highlighter: Bool
}

struct ShapeItem {
    var kind: ShapeKind
    var start: CGPoint
    var end: CGPoint
    var color: NSColor
    var fill: NSColor?
    var width: CGFloat
}

struct TextItem {
    var origin: CGPoint        // image pixels (top-left of text)
    var text: String
    var color: NSColor
    var size: CGFloat          // image pixels
}

enum Annotation {
    case stroke(InkStroke)
    case shape(ShapeItem)
    case text(TextItem)
    case redaction(CGRect)

    /// Rough hit test (image pixels) used by the stroke eraser.
    func hit(_ p: CGPoint, tolerance t: CGFloat) -> Bool {
        switch self {
        case .stroke(let s):
            for i in 0..<max(1, s.points.count) {
                let a = s.points[i]
                let b = i + 1 < s.points.count ? s.points[i + 1] : a
                if distance(p, a, b) <= t + s.width / 2 { return true }
            }
            return false
        case .shape(let sh):
            let r = CGRect(x: min(sh.start.x, sh.end.x), y: min(sh.start.y, sh.end.y), width: abs(sh.end.x - sh.start.x), height: abs(sh.end.y - sh.start.y))
            switch sh.kind {
            case .line, .arrow: return distance(p, sh.start, sh.end) <= t + sh.width
            case .rectangle, .oval:
                if sh.fill != nil { return r.insetBy(dx: -t, dy: -t).contains(p) }
                return r.insetBy(dx: -t, dy: -t).contains(p) && !r.insetBy(dx: t + sh.width, dy: t + sh.width).contains(p)
            }
        case .text(let tx):
            let size = (tx.text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: tx.size)])
            return CGRect(origin: tx.origin, size: size).insetBy(dx: -t, dy: -t).contains(p)
        case .redaction(let r):
            return r.contains(p)
        }
    }
}

private func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x, dy = b.y - a.y
    let len2 = dx * dx + dy * dy
    if len2 == 0 { return hypot(p.x - a.x, p.y - a.y) }
    let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
    return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
}

/// Draws annotations into the current (flipped, image-pixel) graphics context.
enum AnnotationRenderer {
    static func draw(_ items: [Annotation]) {
        for it in items { draw(it) }
    }

    static func draw(_ it: Annotation) {
        switch it {
        case .stroke(let s):
            let path = smoothPath(s.points)
            path.lineWidth = s.width
            path.lineCapStyle = s.highlighter ? .square : .round
            path.lineJoinStyle = .round
            if s.highlighter {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current?.compositingOperation = .multiply
                s.color.withAlphaComponent(0.55).setStroke()
                path.stroke()
                NSGraphicsContext.restoreGraphicsState()
            } else {
                s.color.setStroke()
                path.stroke()
            }
        case .shape(let sh):
            let r = NSRect(x: min(sh.start.x, sh.end.x), y: min(sh.start.y, sh.end.y), width: abs(sh.end.x - sh.start.x), height: abs(sh.end.y - sh.start.y))
            let p: NSBezierPath
            switch sh.kind {
            case .line:
                p = NSBezierPath(); p.move(to: sh.start); p.line(to: sh.end)
            case .arrow:
                p = NSBezierPath(); p.move(to: sh.start); p.line(to: sh.end)
                let ang = atan2(sh.end.y - sh.start.y, sh.end.x - sh.start.x)
                let head = max(10, sh.width * 4)
                for d in [CGFloat.pi * 0.82, -CGFloat.pi * 0.82] {
                    p.move(to: sh.end)
                    p.line(to: CGPoint(x: sh.end.x + head * cos(ang + d), y: sh.end.y + head * sin(ang + d)))
                }
            case .rectangle:
                p = NSBezierPath(rect: r)
            case .oval:
                p = NSBezierPath(ovalIn: r)
            }
            if let f = sh.fill, sh.kind == .rectangle || sh.kind == .oval { f.setFill(); p.fill() }
            p.lineWidth = sh.width
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
            sh.color.setStroke()
            p.stroke()
        case .text(let t):
            (t.text as NSString).draw(at: t.origin, withAttributes: [.font: NSFont.systemFont(ofSize: t.size), .foregroundColor: t.color])
        case .redaction(let r):
            NSColor.black.setFill()
            NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
        }
    }

    static func smoothPath(_ pts: [CGPoint]) -> NSBezierPath {
        let p = NSBezierPath()
        guard let first = pts.first else { return p }
        p.move(to: first)
        if pts.count == 1 { p.line(to: CGPoint(x: first.x + 0.01, y: first.y)); return p }
        for i in 1..<pts.count {
            let mid = CGPoint(x: (pts[i - 1].x + pts[i].x) / 2, y: (pts[i - 1].y + pts[i].y) / 2)
            p.curve(to: mid, controlPoint1: pts[i - 1], controlPoint2: pts[i - 1])
        }
        p.line(to: pts[pts.count - 1])
        return p
    }

    /// Flattens the base image and annotations into a new image (pixel size unchanged).
    static func render(base: CGImage, items: [Annotation]) -> CGImage {
        let w = base.width, h = base.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return base }
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard !items.isEmpty else { return ctx.makeImage() ?? base }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        let g = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = g
        draw(items)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage() ?? base
    }
}
