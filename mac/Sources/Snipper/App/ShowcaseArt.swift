import AppKit

/// Made-up screen contents for the pictures in the README (`--screenshot <file> --state show-…`).
enum ShowcaseArt {
    static let size = NSSize(width: 1200, height: 720)
    /// Where things are on the made-up desktop (top-left points).
    static let chart = NSRect(x: 648, y: 188, width: 400, height: 292)
    static let paragraph = NSRect(x: 142, y: 224, width: 452, height: 72)

    /// A desktop with one document window, `pixels` wide.
    static func desktop(pixels: CGFloat) -> CGImage {
        let scale = pixels / size.width
        let ctx = CGContext(data: nil, width: Int(pixels), height: Int((size.height * scale).rounded()), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: size.height * scale)
        ctx.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    /// The chart alone, as a snip of it at Retina sharpness.
    static func chartSnip() -> CGImage {
        desktop(pixels: size.width * 3).cropping(to: CGRect(x: chart.minX * 3, y: chart.minY * 3, width: chart.width * 3, height: chart.height * 3))!
    }

    private static func put(_ s: String, _ r: NSRect, _ size: CGFloat, _ weight: NSFont.Weight = .regular, _ color: UInt32 = 0x1F2933, align: NSTextAlignment = .left) {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 4; p.alignment = align
        (s as NSString).draw(with: r, options: [.usesLineFragmentOrigin], attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(hex: color), .paragraphStyle: p])
    }

    private static func draw() {
        NSGradient(colors: [NSColor(hex: 0x1F6F8B), NSColor(hex: 0x5AA9B8), NSColor(hex: 0xF2C9A1)])!.draw(in: NSRect(origin: .zero, size: size), angle: 60)
        let win = NSRect(x: 96, y: 84, width: 1008, height: 572)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor(white: 0, alpha: 0.35); sh.shadowBlurRadius = 30; sh.shadowOffset = NSSize(width: 0, height: -10)
        sh.set()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: win, xRadius: 12, yRadius: 12).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: win, xRadius: 12, yRadius: 12).addClip()
        NSColor(hex: 0xF1F3F5).setFill()
        NSRect(x: win.minX, y: win.minY, width: win.width, height: 40).fill()
        NSGraphicsContext.restoreGraphicsState()
        put("Spring launch notes", NSRect(x: win.minX, y: win.minY + 11, width: win.width, height: 22), 13, .medium, 0x52606D, align: .center)

        put("Spring launch", NSRect(x: 142, y: 162, width: 452, height: 44), 32, .bold)
        put("Sign-ups rose every week after the new home page went live. The tour booking form is ready, and the photos arrive on March 4. The next meeting is on March 9 at 10:00.", NSRect(x: 142, y: 224, width: 452, height: 110), 16, .regular, 0x3E4C59)
        put("To do", NSRect(x: 142, y: 344, width: 452, height: 28), 18, .semibold)
        for (i, (t, done)) in [("Book the photographer", true), ("Check the prices on the website", true), ("Send the invitations", false), ("Order the name badges", false)].enumerated() {
            let y = 380 + CGFloat(i) * 34
            let box = NSBezierPath(roundedRect: NSRect(x: 143, y: y, width: 18, height: 18), xRadius: 4, yRadius: 4)
            if done {
                NSColor(hex: 0x1F6F8B).setFill(); box.fill()
                let c = NSBezierPath(); c.move(to: NSPoint(x: 147, y: y + 9)); c.line(to: NSPoint(x: 151, y: y + 13)); c.line(to: NSPoint(x: 157, y: y + 5))
                c.lineWidth = 2; NSColor.white.setStroke(); c.stroke()
            } else { NSColor(hex: 0x9AA5B1).setStroke(); box.lineWidth = 1.5; box.stroke() }
            put(t, NSRect(x: 174, y: y - 2, width: 420, height: 24), 16, .regular, done ? 0x7B8794 : 0x3E4C59)
        }
        NSColor(hex: 0xE4E7EB).setFill()
        NSRect(x: 142, y: 540, width: 452, height: 1).fill()
        put("Questions? Write to pat@example.com", NSRect(x: 142, y: 558, width: 452, height: 24), 14, .regular, 0x7B8794)

        NSColor(hex: 0xF5F7FA).setFill()
        chart.fill()
        put("Sign-ups per week", NSRect(x: chart.minX + 24, y: chart.minY + 20, width: 300, height: 26), 17, .semibold)
        let v: [CGFloat] = [42, 58, 71, 96, 124, 168]
        let base = chart.maxY - 46
        NSColor(hex: 0xCBD2D9).setFill()
        NSRect(x: chart.minX + 24, y: base, width: chart.width - 48, height: 1).fill()
        for (i, n) in v.enumerated() {
            let x = chart.minX + 34 + CGFloat(i) * 58, h = n
            NSColor(hex: i == v.count - 1 ? 0xE07A5F : 0x1F6F8B).setFill()
            let b = NSBezierPath(); b.appendRoundedRect(NSRect(x: x, y: base - h, width: 40, height: h), xRadius: 4, yRadius: 4); b.fill()
            NSRect(x: x, y: base - 6, width: 40, height: 6).fill()
            put("\(Int(n))", NSRect(x: x - 8, y: base - h - 20, width: 56, height: 18), 12, .medium, 0x52606D, align: .center)
            put("Week \(i + 1)", NSRect(x: x - 8, y: base + 9, width: 56, height: 18), 11, .regular, 0x7B8794, align: .center)
        }
        put("Visitors who booked a tour: 1 in 5", NSRect(x: chart.minX, y: 504, width: 400, height: 24), 15, .regular, 0x3E4C59)
    }

    static func fillClipboard(_ store: ClipStore) {
        store.postsNotifications = false
        let file = store.root.appendingPathComponent("Spring launch budget.pdf")
        try? Data("%PDF-1.4".utf8).write(to: file)
        func text(_ s: String) -> ClipSnapshot { ClipSnapshot(items: [[.init(type: .string, data: Data(s.utf8))]]) }
        for s in [text("Pick up the name badges before 5 pm and email the venue about the projector"),
                  ClipSnapshot(items: [[.init(type: .fileURL, data: file.dataRepresentation)]]),
                  text("https://www.example.com/spring-launch"),
                  text("Order 48217, ready on Friday"),
                  ClipSnapshot(items: [[.init(type: .png, data: NSBitmapImageRep(cgImage: chartSnip()).representation(using: .png, properties: [:])!)]]),
                  text("hey, cant make the meeting tmrw, can we push it to friday? also teh photos are late"),
                  text("pat@example.com")] { _ = store.add(s, sourceApp: nil) }
        if let p = store.items.first(where: { $0.preview == "pat@example.com" }) { store.pin(p.id) }
        store.postsNotifications = true
    }

    /// Mark-ups for the chart snip (image pixels, 3 to a point).
    static var markups: [Annotation] {
        let red = NSColor(hex: 0xE81123)
        return [
            .stroke(InkStroke(points: stride(from: CGFloat(66), through: 560, by: 8).map { CGPoint(x: $0, y: 92 + sin($0 / 90) * 3) }, color: NSColor(hex: 0xFFF100), width: 60, highlighter: true)),
            .shape(ShapeItem(kind: .rectangle, start: CGPoint(x: 945, y: 152), end: CGPoint(x: 1119, y: 838), color: red, fill: nil, width: 9)),
            .shape(ShapeItem(kind: .arrow, start: CGPoint(x: 640, y: 244), end: CGPoint(x: 915, y: 216), color: red, fill: nil, width: 9)),
            .text(TextItem(origin: CGPoint(x: 292, y: 216), text: "Best week yet!", color: red, size: 48)),
        ]
    }
}
