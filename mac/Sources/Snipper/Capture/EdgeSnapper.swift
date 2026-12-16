import CoreGraphics
import Foundation

/// Snaps the sides of a box drawn on a screen picture to the nearest long straight line: the edge of a browser's
/// page area, a panel or a window. Used by Scrolling capture, where a box that sticks out past the part that scrolls
/// picks up window corners and borders. Everything here is in the picture's pixels, top row first.
struct EdgeSnapper {
    let width: Int
    let height: Int
    private let px: [UInt32]

    /// How far (pixels) a side looks for a line.
    var reach = 20
    /// Two neighbouring pixels count as different when a colour channel differs by more than this.
    var threshold = 14
    /// A line has to run along at least this share of the side.
    var share = 0.6
    /// Lines up to this thick (pixels) are stepped over, so the box ends up inside a border, not on it.
    var lineWidth = 3

    init?(image: CGImage) {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        var buf = [UInt32](repeating: 0, count: w * h)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        self.init(width: w, height: h, pixels: buf)
    }

    /// For tests: one UInt32 per pixel (any byte order; all four bytes are compared).
    init(width: Int, height: Int, pixels: [UInt32]) {
        self.width = width; self.height = height; px = pixels
    }

    struct Result {
        var minX: Int, minY: Int, maxX: Int, maxY: Int   // maxX/maxY exclusive
        /// Which sides moved onto a line: top, left, bottom, right.
        var snapped: (top: Bool, left: Bool, bottom: Bool, right: Bool)
    }

    /// The box with each side moved onto the nearest line within reach (sides with no line nearby stay put).
    func snap(minX: Int, minY: Int, maxX: Int, maxY: Int) -> Result {
        let x0 = clamp(minX, 0, width), x1 = clamp(maxX, 0, width)
        let y0 = clamp(minY, 0, height), y1 = clamp(maxY, 0, height)
        var r = Result(minX: x0, minY: y0, maxX: x1, maxY: y1, snapped: (false, false, false, false))
        guard x1 - x0 >= 8, y1 - y0 >= 8 else { return r }
        if let b = side(at: y0, inward: 1, along: x0..<x1, horizontal: true) { r.minY = b; r.snapped.top = true }
        if let b = side(at: y1, inward: -1, along: x0..<x1, horizontal: true) { r.maxY = b; r.snapped.bottom = true }
        if let b = side(at: x0, inward: 1, along: y0..<y1, horizontal: false) { r.minX = b; r.snapped.left = true }
        if let b = side(at: x1, inward: -1, along: y0..<y1, horizontal: false) { r.maxX = b; r.snapped.right = true }
        // Two sides that snapped onto each other (a box drawn over a thin strip): keep what was drawn.
        if r.maxY - r.minY < 8 { r.minY = y0; r.maxY = y1; r.snapped.top = false; r.snapped.bottom = false }
        if r.maxX - r.minX < 8 { r.minX = x0; r.maxX = x1; r.snapped.left = false; r.snapped.right = false }
        return r
    }

    /// A side drawn at boundary `at` (between pixel at-1 and at). Returns the boundary it snaps to, if any.
    /// `inward` is +1 when the inside of the box is at larger coordinates (top and left sides), -1 otherwise.
    private func side(at: Int, inward: Int, along: Range<Int>, horizontal: Bool) -> Int? {
        let limit = horizontal ? height : width
        let lo = max(1, at - reach), hi = min(limit - 1, at + reach)
        guard lo <= hi else { return nil }
        var strong: Set<Int> = []
        for b in lo...hi where isLine(b, along: along, horizontal: horizontal) { strong.insert(b) }
        // The nearest line; when two are as near, the one further inside.
        guard var best = strong.min(by: { (abs($0 - at), -$0 * inward) < (abs($1 - at), -$1 * inward) }) else { return nil }
        // Step over a thin line (a border, maybe with soft edges): its far side is a line too, a few pixels further in.
        for _ in 0..<2 {
            var moved = false
            for k in stride(from: lineWidth, through: 1, by: -1) {
                let next = best + k * inward
                guard next > 0 && next < limit else { continue }
                if (lo...hi).contains(next) ? strong.contains(next) : isLine(next, along: along, horizontal: horizontal) {
                    best = next; moved = true; break
                }
            }
            if !moved { break }
        }
        return best
    }

    /// Whether pixels on either side of boundary b differ along most of the side.
    private func isLine(_ b: Int, along: Range<Int>, horizontal: Bool) -> Bool {
        var differ = 0
        let need = Int((Double(along.count) * share).rounded(.up))
        var left = along.count
        px.withUnsafeBufferPointer { p in
            for i in along {
                let a = horizontal ? p[(b - 1) * width + i] : p[i * width + b - 1]
                let c = horizontal ? p[b * width + i] : p[i * width + b]
                if a != c && Self.channelsDiffer(a, c, threshold) { differ += 1 }
                left -= 1
                if differ >= need || differ + left < need { break }
            }
        }
        return differ >= need
    }

    private static func channelsDiffer(_ a: UInt32, _ b: UInt32, _ t: Int) -> Bool {
        for s in stride(from: 0, to: 32, by: 8) {
            if abs(Int((a >> UInt32(s)) & 0xff) - Int((b >> UInt32(s)) & 0xff)) > t { return true }
        }
        return false
    }

    private func clamp(_ v: Int, _ a: Int, _ b: Int) -> Int { min(max(v, a), b) }
}
