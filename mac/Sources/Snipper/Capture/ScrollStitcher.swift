import CoreGraphics
import Foundation

/// One picture of the scrolling area: its pixels (RGBA, top row first) plus a hash of every row.
/// The hashes leave out the rightmost `ignoreRight` pixels, where macOS draws the overlay scroll bar,
/// so a scroll bar that moves or fades doesn't stop rows from matching.
struct ScrollFrame {
    let width: Int
    let height: Int
    let pixels: [UInt8]
    let hashes: [UInt64]
    /// Rows of a single flat colour. They match everywhere, so they don't vote on how far the page moved.
    let flat: [Bool]
    /// Columns left of the scroll bar strip (the ones that are hashed).
    let columns: Int
    var bytesPerRow: Int { width * 4 }

    init?(image: CGImage, ignoreRight: Int = 0) {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        self.init(width: w, height: h, pixels: buf, ignoreRight: ignoreRight)
    }

    init(width w: Int, height h: Int, pixels buf: [UInt8], ignoreRight: Int = 0) {
        let cols = max(1, w - max(0, min(ignoreRight, w - 1)))
        let (hs, fl) = Self.hash(buf, width: w, height: h, 0..<cols)
        width = w; height = h; pixels = buf; hashes = hs; flat = fl; columns = cols
    }

    /// A hash of every row over the given columns, and whether each row is one colour there.
    private static func hash(_ buf: [UInt8], width w: Int, height h: Int, _ xs: Range<Int>) -> ([UInt64], [Bool]) {
        var hs = [UInt64](repeating: 0, count: h)
        var fl = [Bool](repeating: false, count: h)
        guard !xs.isEmpty else { return (hs, fl) }
        buf.withUnsafeBytes { raw in
            let px = raw.bindMemory(to: UInt32.self)
            for y in 0..<h {
                let base = y * w
                let first = px[base + xs.lowerBound]
                var hash: UInt64 = 0xcbf2_9ce4_8422_2325
                var same = true
                for x in xs {
                    let v = px[base + x]
                    if v != first { same = false }
                    hash = (hash ^ UInt64(v)) &* 0x0000_0100_0000_01b3
                }
                hs[y] = hash
                fl[y] = same
            }
        }
        return (hs, fl)
    }

    /// Row hashes over some of the columns only (the part of the area that scrolls).
    func hashes(columns xs: Range<Int>) -> (hashes: [UInt64], flat: [Bool]) {
        xs == 0..<columns ? (hashes, flat) : Self.hash(pixels, width: width, height: height, xs)
    }

    /// The columns (left of the scroll bar strip) where the two pictures differ anywhere in rows lo..<hi.
    /// When a page sits beside a menu that stays put, only the page's columns differ.
    func changedColumns(from o: ScrollFrame, _ lo: Int, _ hi: Int) -> Range<Int>? {
        guard width == o.width, height == o.height, hi > lo else { return nil }
        var minX = columns, maxX = -1
        pixels.withUnsafeBytes { ra in o.pixels.withUnsafeBytes { rb in
            let a = ra.bindMemory(to: UInt32.self), b = rb.bindMemory(to: UInt32.self)
            for y in lo..<hi {
                let base = y * width
                var x = 0
                while x < minX { if a[base + x] != b[base + x] { minX = x; break }; x += 1 }
                x = columns - 1
                while x > maxX { if a[base + x] != b[base + x] { maxX = x; break }; x -= 1 }
            }
        } }
        return maxX >= minX ? minX..<(maxX + 1) : nil
    }

    /// Whether a row of this picture and a row of another are the same apart from faint noise, over columns xs.
    func nearlySame(row ya: Int, as o: ScrollFrame, row yb: Int, _ xs: Range<Int>) -> Bool {
        let allowed = max(1, xs.count / 200)
        var bad = 0
        return pixels.withUnsafeBufferPointer { a in o.pixels.withUnsafeBufferPointer { b in
            let ra = ya * width * 4, rb = yb * o.width * 4
            for x in xs {
                let i = ra + x * 4, j = rb + x * 4
                if abs(Int(a[i]) - Int(b[j])) > 24 || abs(Int(a[i + 1]) - Int(b[j + 1])) > 24 || abs(Int(a[i + 2]) - Int(b[j + 2])) > 24 {
                    bad += 1
                    if bad > allowed { return false }
                }
            }
            return true
        } }
    }

    /// Each row's brightness summed over `bands` equal bands of columns xs, rows lo..<hi; and whether the row has
    /// anything on it (not one flat colour, allowing for faint noise).
    func profile(_ xs: Range<Int>, bands: Int, _ lo: Int, _ hi: Int) -> (bands: [Int32], busy: [Bool]) {
        var out = [Int32](repeating: 0, count: (hi - lo) * bands)
        var busy = [Bool](repeating: false, count: hi - lo)
        let bw = max(1, xs.count / bands)
        pixels.withUnsafeBufferPointer { p in
            for y in lo..<hi {
                var mn = Int.max, mx = Int.min
                let r = y * width * 4
                for x in xs {
                    let i = r + x * 4
                    let l = (Int(p[i]) * 3 + Int(p[i + 1]) * 6 + Int(p[i + 2])) / 10
                    mn = min(mn, l); mx = max(mx, l)
                    out[(y - lo) * bands + min(bands - 1, (x - xs.lowerBound) / bw)] += Int32(l)
                }
                busy[y - lo] = mx - mn > 24
            }
        }
        return (out, busy)
    }

    /// True when every pixel is the same, scroll bar included.
    func samePixels(as o: ScrollFrame) -> Bool {
        guard width == o.width, height == o.height else { return false }
        return pixels.withUnsafeBytes { a in o.pixels.withUnsafeBytes { b in memcmp(a.baseAddress!, b.baseAddress!, a.count) == 0 } }
    }

    func rows(_ from: Int, _ to: Int) -> Data {
        guard to > from else { return Data() }
        return pixels.withUnsafeBytes { Data($0[(from * bytesPerRow)..<(to * bytesPerRow)]) }
    }
}

/// Joins pictures taken while a page scrolls into one tall picture.
///
/// For each new picture it finds how far the page moved since the last one (rows are matched by hash),
/// and appends only the rows that came into view. Rows that stay put at the top or bottom of the area
/// (a site's menu bar, a cookie notice, a browser toolbar) are kept once: the top ones from the first
/// picture, the bottom ones from the last. Columns that stay put beside the page (a side menu) are left
/// out of the matching; below the first picture they are filled with a plain row of that menu, so the
/// menu isn't repeated down the picture.
final class ScrollStitcher {
    enum Step: Equatable {
        case started          // first picture
        case added(Int)       // the page moved down; this many new rows were added
        case still            // nothing moved
        case noMatch          // moved too far to find the overlap (or the page changed)
        case upward           // scrolled back up; ignored until it comes back down
        case full             // the length limit was reached
    }

    let maxHeight: Int
    /// At least this many rows have to overlap between two pictures before they're joined. It's also how many rows
    /// at the bottom of each picture are held back until the end.
    let minOverlap: Int
    private(set) var frames = 0
    private var pieces: [Data] = []
    private var piecesHeight = 0
    private var last: ScrollFrame?
    /// Rows of `last` above this one are already in `pieces`.
    private var endRow = 0
    private var started = false
    /// The newest piece and which rows of `last` it came from, so it can be refreshed (a scroll bar fading out).
    private var lastPiece: (index: Int, from: Int, to: Int, fill: Fill?)?
    private var bottomBand = 0
    private(set) var isFull = false

    init(maxHeight: Int = 30_000, minOverlap: Int = 24) {
        self.maxHeight = maxHeight
        self.minOverlap = minOverlap
    }

    /// The height the finished picture would have now.
    var height: Int {
        guard let last else { return 0 }
        return started ? piecesHeight + (last.height - tailFrom) : last.height
    }
    private var tailFrom: Int { isFull ? (last?.height ?? 0) - bottomBand : endRow }

    @discardableResult
    func add(_ f: ScrollFrame) -> Step {
        if isFull { return .full }
        guard let prev = last else {
            last = f; frames = 1
            return .started
        }
        guard f.width == prev.width, f.height == prev.height else { return .noMatch }
        let H = f.height
        // Rows that stayed where they were, from the top and from the bottom.
        var top = 0
        while top < H && f.hashes[top] == prev.hashes[top] { top += 1 }
        if top == H {
            // Only the scroll bar changed: take the cleaner rows from this picture.
            refreshLastPiece(from: f)
            last = f
            return .still
        }
        var bottom = 0
        while bottom < H - top && f.hashes[H - 1 - bottom] == prev.hashes[H - 1 - bottom] { bottom += 1 }
        let lo = top, hi = H - bottom
        if hi - lo < minOverlap {
            // Only a thin strip changed (a blinking cursor, an animation): the page didn't scroll.
            return .still
        }
        // Only the columns that moved take part, so a side menu that stays put doesn't spoil the match.
        guard let xs = prev.changedColumns(from: f, lo, hi), xs.count >= 8 else { return .still }
        let ha = prev.hashes(columns: xs), hb = f.hashes(columns: xs)
        guard let d = shift(prev, f, xs, ha, hb, lo, hi) else {
            if changedInPlace(prev, f) {
                // The page didn't move but part of it was redrawn (a browser filling in what just came into view,
                // a picture that finished loading): take the newest pixels.
                refreshLastPiece(from: f)
                last = f
                return .still
            }
            return .noMatch
        }
        if d < 0 { return .upward }
        // The last rows of each picture are held back and only used from the final picture: the bottom edge of
        // the box often runs along a window's rounded corners or a frame, which would otherwise show at every join.
        // (The overlap is always at least this much, so holding these back never leaves a gap.)
        let keep = hi - minOverlap
        // Rows of the new picture from here down are new; any above `lo` would be a gap (moved further than joined so far).
        guard (started ? endRow : keep) - d >= lo else { return .noMatch }
        let fill = Fill(prev, xs, lo, keep > lo ? keep : hi)
        frames += 1
        if !started {
            append(prev.rows(0, keep), rows: keep)
            lastPiece = (pieces.count - 1, 0, keep, nil)
            endRow = keep
            started = true
        }
        bottomBand = bottom
        let start = max(lo, endRow - d)
        var end = keep
        if piecesHeight + (end - start) + bottom > maxHeight {
            end = start + max(0, maxHeight - piecesHeight - bottom)
            isFull = true
        }
        last = f
        if end > start {
            append(fill?.rows(f, start, end) ?? f.rows(start, end), rows: end - start)
            lastPiece = (pieces.count - 1, start, end, fill)
            endRow = end
        } else {
            lastPiece = nil
            endRow = start
        }
        return isFull ? .full : .added(max(0, end - start))
    }

    /// The finished picture, or nil before the first picture.
    func makeImage() -> CGImage? {
        guard let last else { return nil }
        var data = Data(capacity: height * last.bytesPerRow)
        if started {
            for p in pieces { data.append(p) }
            data.append(last.rows(tailFrom, last.height))
        } else {
            data.append(last.rows(0, last.height))
        }
        let h = data.count / last.bytesPerRow
        guard h > 0, let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: last.width, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: last.bytesPerRow,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private func append(_ d: Data, rows: Int) {
        pieces.append(d)
        piecesHeight += rows
    }

    private func refreshLastPiece(from f: ScrollFrame) {
        guard let lp = lastPiece else { return }
        pieces[lp.index] = lp.fill?.rows(f, lp.from, lp.to) ?? f.rows(lp.from, lp.to)
    }

    /// How many rows the content moved up from `a` to `b` (negative: it moved down, the page scrolled up),
    /// looking only at rows lo..<hi and columns xs. Nil when no shift explains the two pictures.
    private func shift(_ pa: ScrollFrame, _ pb: ScrollFrame, _ xs: Range<Int>,
                       _ a: (hashes: [UInt64], flat: [Bool]), _ b: (hashes: [UInt64], flat: [Bool]), _ lo: Int, _ hi: Int) -> Int? {
        var where_: [UInt64: [Int]] = [:]
        for i in lo..<hi where !a.flat[i] { where_[a.hashes[i], default: []].append(i) }
        var votes: [Int: Int] = [:]
        for j in lo..<hi where !b.flat[j] {
            // A row that appears many times (a repeated line) says little about the shift.
            guard let list = where_[b.hashes[j]], list.count <= 6 else { continue }
            for i in list where i != j { votes[i - j, default: 0] += 1 }
        }
        let ranked = votes.sorted { $0.value != $1.value ? $0.value > $1.value : abs($0.key) < abs($1.key) }
        for (d, n) in ranked.prefix(6) where n >= 3 {
            if fits(pa, pb, xs, a, b, d, lo, hi) { return d }
        }
        // Some screens add faint noise (dithering) that depends on where a pixel is, so a row that scrolled up no
        // longer matches exactly. Then the shift is found from each row's brightness instead, and checked loosely.
        for d in nearShifts(pa, pb, xs, lo, hi) where fits(pa, pb, xs, a, b, d, lo, hi) { return d }
        return nil
    }

    /// Whether moving `a` up by d rows lines up with `b` over the overlapping rows (nearly: faint noise is allowed).
    private func fits(_ pa: ScrollFrame, _ pb: ScrollFrame, _ xs: Range<Int>,
                      _ a: (hashes: [UInt64], flat: [Bool]), _ b: (hashes: [UInt64], flat: [Bool]), _ d: Int, _ lo: Int, _ hi: Int) -> Bool {
        let from = d >= 0 ? lo : lo - d
        let to = d >= 0 ? hi - d : hi
        guard to - from >= minOverlap else { return false }
        let need = Int((Double(to - from) * 0.8).rounded(.up))
        var same = 0, busySame = 0, busy = 0
        for j in from..<to {
            let ok = a.hashes[j + d] == b.hashes[j] || pa.nearlySame(row: j + d, as: pb, row: j, xs)
            if ok { same += 1 }
            if !b.flat[j] { busy += 1; if ok { busySame += 1 } }
            if same + (to - j - 1) < need { return false }
        }
        // Blank rows match anywhere, so the rows with something on them have to match too.
        return same >= need && busySame >= min(3, busy) && Double(busySame) >= Double(busy) * 0.8
    }

    /// Whether most rows with something on them are where they were: the page didn't scroll, only part of it changed.
    private func changedInPlace(_ a: ScrollFrame, _ b: ScrollFrame) -> Bool {
        var busy = 0, same = 0
        for y in 0..<a.height where !a.flat[y] {
            busy += 1
            if a.hashes[y] == b.hashes[y] { same += 1 }
        }
        return busy > 0 && same * 2 >= busy
    }

    /// The likeliest shifts going by each row's brightness in 8 bands across the columns, best first.
    private func nearShifts(_ a: ScrollFrame, _ b: ScrollFrame, _ xs: Range<Int>, _ lo: Int, _ hi: Int) -> [Int] {
        let bands = 8
        let pa = a.profile(xs, bands: bands, lo, hi), pb = b.profile(xs, bands: bands, lo, hi)
        let maxD = hi - lo - minOverlap
        guard maxD > 0 else { return [] }
        var scored: [(d: Int, cost: Double)] = []
        pa.bands.withUnsafeBufferPointer { ap in pb.bands.withUnsafeBufferPointer { bp in
            for d in -maxD...maxD where d != 0 {
                let from = d >= 0 ? lo : lo - d, to = d >= 0 ? hi - d : hi
                var cost = 0, rows = 0
                for j in from..<to where pb.busy[j - lo] {
                    let ia = (j + d - lo) * bands, ib = (j - lo) * bands
                    for k in 0..<bands { cost += abs(Int(ap[ia + k]) - Int(bp[ib + k])) }
                    rows += 1
                }
                if rows >= 3 { scored.append((d, Double(cost) / Double(rows))) }
            }
        } }
        return scored.sorted { $0.cost != $1.cost ? $0.cost < $1.cost : abs($0.d) < abs($1.d) }.prefix(4).map { $0.d }
    }
}

/// What goes in the columns that stay put beside the page (a side menu), below the first picture:
/// one plain row of them (background, maybe a border line), repeated.
private struct Fill {
    let left: Int           // columns 0..<left
    let right: Range<Int>   // and these
    let row: [UInt8]

    /// Nil when nothing beside the page stays put.
    init?(_ f: ScrollFrame, _ moving: Range<Int>, _ lo: Int, _ hi: Int) {
        // When the page stops short of the scroll bar strip, the strip is beside still things too (a side panel, a
        // window edge), so it's filled as well: the scroll bar and window corners aren't repeated down the picture.
        let left = moving.lowerBound
        let right = moving.upperBound < f.columns ? moving.upperBound..<f.width : f.columns..<f.columns
        guard left > 0 || !right.isEmpty else { return nil }
        self.left = left; self.right = right
        // The plainest row of those columns, looking up from the bottom.
        var best = hi - 1, bestCount = Int.max
        f.pixels.withUnsafeBytes { raw in
            let px = raw.bindMemory(to: UInt32.self)
            for y in stride(from: hi - 1, through: lo, by: -1) {
                let base = y * f.width
                var colours = Set<UInt32>()
                for x in 0..<left { colours.insert(px[base + x]); if colours.count > 8 { break } }
                var rightColours = Set<UInt32>()
                for x in right { rightColours.insert(px[base + x]); if rightColours.count > 8 { break } }
                let n = colours.count + rightColours.count
                if n < bestCount { best = y; bestCount = n }
                if colours.count <= 2 && rightColours.count <= 2 { break }
            }
        }
        row = Array(f.pixels[(best * f.bytesPerRow)..<((best + 1) * f.bytesPerRow)])
    }

    /// Rows from..<to of a picture, with the still columns replaced by the plain row.
    func rows(_ f: ScrollFrame, _ from: Int, _ to: Int) -> Data {
        guard to > from else { return Data() }
        var out = [UInt8](f.pixels[(from * f.bytesPerRow)..<(to * f.bytesPerRow)])
        for y in 0..<(to - from) {
            let base = y * f.bytesPerRow
            if left > 0 { out.replaceSubrange(base..<(base + left * 4), with: row[0..<(left * 4)]) }
            if !right.isEmpty { out.replaceSubrange((base + right.lowerBound * 4)..<(base + right.upperBound * 4), with: row[(right.lowerBound * 4)..<(right.upperBound * 4)]) }
        }
        return Data(out)
    }
}
