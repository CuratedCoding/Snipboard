import AppKit
import WebKit
import ScreenCaptureKit
import Foundation

/// `--scroll-selftest`: feeds made-up "pages" to the scrolling-capture stitcher, picture by picture, the way a
/// person scrolling would (small and big steps, pauses, scrolling back up, scrolling too far, a scroll bar
/// that moves), and checks the joined picture row by row against the page it came from.
enum ScrollSelfTest {
    private static var passed = 0, failed = 0

    static func run() -> Bool {
        passed = 0; failed = 0
        let w = 400, ignore = 16

        // A page with a menu bar at the top and a notice at the bottom that stay put while it scrolls.
        let header = rows(width: w, count: 70, seed: 99)
        let footer = rows(width: w, count: 50, seed: 77)
        let body = page(width: w, height: 5000)
        let view = 900 - 70 - 50
        func frame(_ off: Int, header: [UInt8] = header, footer: [UInt8] = footer, view: Int = view) -> ScrollFrame {
            var px = header
            px += body[(off * w * 4)..<((off + view) * w * 4)]
            px += footer
            let h = px.count / (w * 4)
            scrollBar(&px, width: w, height: h, at: off)
            return ScrollFrame(width: w, height: h, pixels: px, ignoreRight: ignore)
        }

        let s = ScrollStitcher()
        let script: [(Int, ScrollStitcher.Step?)] = [
            (0, .started), (0, .still), (37, nil), (400, nil), (1000, nil),
            (700, .upward),               // scrolled back up: ignored
            (1300, nil),
            (3500, .noMatch),             // jumped too far: no overlap, ignored
            (1800, nil), (2400, nil), (2401, nil), (3000, nil), (3600, nil), (4220, nil), (4220, .still),
        ]
        var lastAccepted = 0
        for (off, want) in script {
            let got = s.add(frame(off))
            if let want { check(got == want, "offset \(off): \(got), expected \(want)") }
            else { check({ if case .added = got { return true }; return false }(), "offset \(off): \(got), expected rows added") }
            if case .added = got { lastAccepted = off }
        }
        var expected = header
        expected += body[0..<((lastAccepted + view) * w * 4)]
        expected += footer
        compare(s.makeImage(), expected, width: w, ignoreRight: ignore, "page with a fixed top and bottom")

        // No fixed parts, steps of different sizes, ending on a step of one row.
        let plain = ScrollStitcher()
        let plainView = 600
        var off = 0
        for step in [0, 250, 560, 120, 480, 333, 1] {
            off += step
            _ = plain.add(frame(off, header: [], footer: [], view: plainView))
        }
        compare(plain.makeImage(), Array(body[0..<((off + plainView) * w * 4)]), width: w, ignoreRight: ignore, "page without fixed parts")

        // A page beside menus that stay put (a side menu on the left, a panel on the right), under a fixed
        // header. The menus are kept as they were in the first picture and not repeated further down.
        for (leftW, rightW) in [(100, 0), (60, 50)] {
            let pageW = w - leftW - rightW
            let pageBody = page(width: pageW, height: 3000)
            let sideView = 600
            let fillRow: [UInt8] = { var r = [UInt8](repeating: 255, count: w * 4)
                if leftW > 0 { put(&r, (leftW - 1) * 4, 200, 200, 200) }
                if rightW > 0 { put(&r, (w - rightW) * 4, 200, 200, 200) }
                return r }()
            // Menu text down to 40 rows above the bottom, then plain rows (background and a border line).
            let menuText = rows(width: w, count: sideView - 40, seed: 555)
            func menuRow(_ y: Int) -> [UInt8] {
                y < sideView - 40 ? Array(menuText[(y * w * 4)..<((y + 1) * w * 4)]) : fillRow
            }
            func sideRow(_ y: Int, _ off: Int, menu: Bool) -> [UInt8] {
                var r = menu ? menuRow(y) : fillRow
                if leftW > 0 { put(&r, (leftW - 1) * 4, 200, 200, 200) }
                if rightW > 0 { put(&r, (w - rightW) * 4, 200, 200, 200) }
                let src = ((off + y) * pageW) * 4
                r.replaceSubrange((leftW * 4)..<((leftW + pageW) * 4), with: pageBody[src..<(src + pageW * 4)])
                return r
            }
            // A window's rounded corners at the bottom edge of the box: they belong at the bottom only.
            func corners(_ px: inout [UInt8], height h: Int) {
                for y in (h - 10)..<h { for x in [0, 1, 2, w - 14, w - 13, w - 12] { put(&px, (y * w + x) * 4, 20, 20, 20) } }
            }
            func sideFrame(_ off: Int) -> ScrollFrame {
                var px = header
                for y in 0..<sideView { px += sideRow(y, off, menu: true) }
                let h = px.count / (w * 4)
                corners(&px, height: h)
                scrollBar(&px, width: w, height: h, at: off)
                return ScrollFrame(width: w, height: h, pixels: px, ignoreRight: ignore)
            }
            let side = ScrollStitcher()
            var o = 0, steps: [ScrollStitcher.Step] = []
            for step in [0, 0, 200, 300, -150, 120, 450, 1, 333, 0] {
                o += step
                steps.append(side.add(sideFrame(o)))
                if step < 0 { o -= step }   // came back down to where it was
                if step < 0 { steps.append(side.add(sideFrame(o))) }
            }
            check(steps.filter { if case .added = $0 { return true }; return false }.count == 6, "menus \(leftW)/\(rightW): every step down joined (\(steps))")
            var want = header
            for y in 0..<(o + sideView) { want += sideRow(y, 0, menu: y < sideView) }
            corners(&want, height: want.count / (w * 4))
            // Only the scroll bar thumb (the last 10 columns) is left out of this comparison.
            compare(side.makeImage(), want, width: w, ignoreRight: 10, "page beside menus \(leftW)/\(rightW) that stay put, corners at the bottom only")
        }

        // A screen that adds faint noise depending on where each pixel is (dithering): rows that scrolled up never
        // match exactly, only nearly.
        func noisy(_ f: ScrollFrame) -> ScrollFrame {
            var px = f.pixels
            for y in 0..<f.height { for x in 0..<f.width {
                var r = Random(s: UInt64(y * 7919 + x * 104729 + 1))
                let n = Int(r.next() % 7) - 3
                for c in 0..<3 { let i = (y * f.width + x) * 4 + c; px[i] = UInt8(max(0, min(255, Int(px[i]) + n))) }
            } }
            return ScrollFrame(width: f.width, height: f.height, pixels: px, ignoreRight: ignore)
        }
        let dith = ScrollStitcher()
        var dOff = 0, dSteps: [ScrollStitcher.Step] = []
        for step in [0, 250, 400, 120, 333, 1] {
            dOff += step
            dSteps.append(dith.add(noisy(frame(dOff, header: [], footer: [], view: plainView))))
        }
        check(dSteps.dropFirst().allSatisfy { if case .added = $0 { return true }; return false }, "noisy screen: every step joined (\(dSteps))")
        nearlyCompare(dith.makeImage(), Array(body[0..<((dOff + plainView) * w * 4)]), width: w, ignoreRight: ignore, "noisy screen")

        // A browser that shows newly scrolled-in rows blank for a moment, then fills them in.
        let late = ScrollStitcher()
        var lateSteps: [ScrollStitcher.Step] = []
        for o in [0, 450, 900, 1350] {
            if o > 0 {
                var px = frame(o, header: [], footer: [], view: plainView).pixels
                for i in ((plainView - 300) * w * 4)..<(plainView * w * 4) { px[i] = 255 }     // bottom 300 rows not drawn yet
                lateSteps.append(late.add(ScrollFrame(width: w, height: plainView, pixels: px, ignoreRight: ignore)))
            }
            lateSteps.append(late.add(frame(o, header: [], footer: [], view: plainView)))
        }
        check(!lateSteps.contains(.noMatch), "rows filled in late: no picture refused (\(lateSteps))")
        compare(late.makeImage(), Array(body[0..<((1350 + plainView) * w * 4)]), width: w, ignoreRight: ignore, "rows filled in late")

        // Only one picture: the result is that picture.
        let one = ScrollStitcher()
        one.add(frame(0))
        check(one.makeImage()?.height == 900, "a single picture keeps its height")

        // The length limit stops it, and the bottom notice is still at the bottom.
        let capped = ScrollStitcher(maxHeight: 2000)
        var last: ScrollStitcher.Step = .started
        for o in stride(from: 0, through: 4200, by: 500) { last = capped.add(frame(o)) }
        check(last == .full, "length limit reported (\(last))")
        let img = capped.makeImage()
        check(img?.height == 2000, "length limit respected (\(img?.height ?? 0) rows)")
        if let img, let f = ScrollFrame(image: img, ignoreRight: ignore) {
            let tail = ScrollFrame(width: w, height: 50, pixels: footer, ignoreRight: ignore)
            check(Array(f.hashes.suffix(50)) == tail.hashes, "bottom notice kept at the bottom after the limit")
        }

        snapTests()

        print("\(passed) passed, \(failed) failed")
        return failed == 0
    }

    /// A made-up browser window: a toolbar with a 2-pixel border under it, a side menu with a 1-pixel border, the page
    /// (text), a 2-pixel border on its right, and the desktop beyond the window's right and bottom edges.
    /// A box drawn a little too big (and a little into the menu) should snap to just inside the page.
    private static func snapTests() {
        let w = 400, h = 300
        func rgb(_ v: UInt32) -> UInt32 { (v << 8) | 0xff }
        var px = [UInt32](repeating: rgb(0x202020), count: w * h)           // desktop
        var r = Random(s: 5)
        for y in 0..<271 {
            for x in 0..<382 {
                let v: UInt32
                if y < 60 { v = 0xdddddd }                                    // toolbar
                else if y < 62 { v = 0x999999 }                               // its border
                else if y == 270 { v = 0x999999 }                             // the page's bottom border
                else if x < 80 { v = 0xeeeeee }                               // side menu
                else if x == 80 || x >= 380 { v = 0x999999 }                  // borders
                else { v = r.next() % 5 == 0 ? 0x1e1e46 : 0xffffff }          // text
                px[y * w + x] = rgb(v)
            }
        }
        let e = EdgeSnapper(width: w, height: h, pixels: px)
        let got = e.snap(minX: 74, minY: 52, maxX: 390, maxY: 280)
        check((got.minX, got.minY, got.maxX, got.maxY) == (81, 62, 380, 270),
              "box snaps to just inside the page: \((got.minX, got.minY, got.maxX, got.maxY)), expected (81, 62, 380, 270)")
        let far = e.snap(minX: 150, minY: 120, maxX: 300, maxY: 200)
        check((far.minX, far.minY, far.maxX, far.maxY) == (150, 120, 300, 200), "a box in the middle of the text stays as drawn")
    }

    // MARK: Checks

    private static func check(_ ok: Bool, _ what: String) {
        if ok { passed += 1 } else { failed += 1; print("FAIL: \(what)") }
    }

    private static func compare(_ img: CGImage?, _ expected: [UInt8], width w: Int, ignoreRight: Int, _ what: String) {
        guard let img, let got = ScrollFrame(image: img, ignoreRight: ignoreRight) else { check(false, "\(what): no picture"); return }
        let want = ScrollFrame(width: w, height: expected.count / (w * 4), pixels: expected, ignoreRight: ignoreRight)
        guard got.height == want.height else { check(false, "\(what): \(got.height) rows, expected \(want.height)"); return }
        let bad = zip(got.hashes, want.hashes).enumerated().first { $0.element.0 != $0.element.1 }?.offset
        check(bad == nil, "\(what): first wrong row \(bad ?? -1)")
    }

    /// Like compare, but allows faint noise (a few levels per colour).
    private static func nearlyCompare(_ img: CGImage?, _ expected: [UInt8], width w: Int, ignoreRight: Int, _ what: String) {
        guard let img, let got = ScrollFrame(image: img, ignoreRight: ignoreRight) else { check(false, "\(what): no picture"); return }
        let h = expected.count / (w * 4)
        guard got.height == h else { check(false, "\(what): \(got.height) rows, expected \(h)"); return }
        var bad: Int?
        outer: for y in 0..<h { for x in 0..<(w - ignoreRight) { for c in 0..<3 {
            let i = (y * w + x) * 4 + c
            if abs(Int(got.pixels[i]) - Int(expected[i])) > 4 { bad = y; break outer }
        } } }
        check(bad == nil, "\(what): first wrong row \(bad ?? -1)")
    }

    // MARK: Made-up pages

    private struct Random {
        var s: UInt64
        mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s >> 33 }
    }

    private static func put(_ px: inout [UInt8], _ i: Int, _ r: UInt8, _ g: UInt8, _ b: UInt8) {
        px[i] = r; px[i + 1] = g; px[i + 2] = b; px[i + 3] = 255
    }

    /// Rows of "text": dark specks on white, different on every row.
    private static func rows(width w: Int, count: Int, seed: UInt64) -> [UInt8] {
        var px = [UInt8](repeating: 255, count: w * count * 4)
        var r = Random(s: seed)
        for y in 0..<count {
            for x in 0..<w where r.next() % 5 == 0 { put(&px, (y * w + x) * 4, 30, 30, UInt8(40 + r.next() % 60)) }
        }
        return px
    }

    /// A long page: lines of text with gaps, a blank stretch, a big coloured box, and a run of identical lines.
    private static func page(width w: Int, height h: Int) -> [UInt8] {
        var px = [UInt8](repeating: 255, count: w * h * 4)
        var y = 0, line: UInt64 = 1
        while y < h {
            if (2000..<2400).contains(y) { y += 1; continue }            // blank stretch
            if (1500..<1700).contains(y) {                                // coloured box with margins
                for x in 40..<(w - 40) { put(&px, (y * w + x) * 4, 30, 110, 200) }
                y += 1; continue
            }
            // A line of text is 18 rows of specks then 10 blank rows. From 3000 to 3300 every line is the same.
            let seed = (3000..<3300).contains(y) ? 424242 : line &* 7919
            let t = rows(width: w, count: 18, seed: seed)
            for ry in 0..<18 where y + ry < h { px.replaceSubrange(((y + ry) * w * 4)..<((y + ry + 1) * w * 4), with: t[(ry * w * 4)..<((ry + 1) * w * 4)]) }
            y += 28; line += 1
        }
        return px
    }

    /// A grey scroll bar thumb in the rightmost 10 pixels whose position follows the scroll offset.
    private static func scrollBar(_ px: inout [UInt8], width w: Int, height h: Int, at off: Int) {
        let thumb = h / 6, top = min(h - thumb, off * (h - thumb) / 4220)
        for y in top..<(top + thumb) { for x in (w - 10)..<(w - 2) { put(&px, (y * w + x) * 4, 140, 140, 140) } }
    }
}

/// `--scroll-livetest [--events]`: a real scrolling capture of a test window SnipBoard opens itself. The window
/// has a fixed header over a long list of numbered rows (each also carries its number in black and white cells). Auto-scroll runs to the end, and the joined
/// picture is checked: the header once at the top, then every row in order, none missing or repeated.
/// It scrolls the window directly (with --lag a quarter second after being asked, like a browser); with --events it
/// sends real scroll-wheel events (needs Accessibility).
/// With --offscreen the window draws its own pictures instead of the screen being captured (for a Mac whose
/// display is asleep); that checks everything except the screen capture itself. --probe only reports whether
/// screen capture works right now.
/// Nothing goes to the clipboard.
final class ScrollLiveTest: NSObject, NSApplicationDelegate {
    static let rows = 150, rowH: CGFloat = 40, headerH: CGFloat = 60
    private var window: NSWindow!
    private var scroll: NSScrollView!

    func applicationDidFinishLaunching(_ n: Notification) {
        let offscreen = CommandLine.arguments.contains("--offscreen")
        guard offscreen || Permissions.hasScreenRecording else { print("FAIL: no Screen Recording permission for this copy"); exit(1) }
        if CommandLine.arguments.contains("--probe") {
            Task {
                let c = try? await SCShareableContent.current
                print("preflight=\(CGPreflightScreenCaptureAccess()) displays=\(c?.displays.count ?? -1) windows=\(c?.windows.count ?? -1)")
                do { let s = try await ScreenCaptureService.captureAllDisplays(); print("snip path ok: \(s.count) displays") }
                catch { print("snip path failed: \(error)") }
                exit(0)
            }
            return
        }
        let events = CommandLine.arguments.contains("--events")
        if events && !AXIsProcessTrusted() { print("SKIP: --events needs Accessibility permission for this copy"); exit(2) }
        guard let screen = NSScreen.main else { exit(1) }
        let size = NSSize(width: 520, height: 600)
        let vf = screen.visibleFrame
        window = NSWindow(contentRect: NSRect(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2, width: size.width, height: size.height),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "SnipBoard scrolling test"
        window.level = .floating
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        let header = HeaderView(frame: NSRect(x: 0, y: size.height - Self.headerH, width: size.width, height: Self.headerH))
        scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: size.width, height: size.height - Self.headerH))
        scroll.hasVerticalScroller = true
        scroll.documentView = ListView(frame: NSRect(x: 0, y: 0, width: size.width - 20, height: CGFloat(Self.rows) * Self.rowH))
        content.addSubview(header)
        content.addSubview(scroll)
        window.contentView = content
        window.orderFrontRegardless()

        // The window's content area in the screen's top-left points.
        let c = window.contentRect(forFrameRect: window.frame)
        let f = screen.frame
        let local = NSRect(x: c.minX - f.minX, y: f.maxY - c.maxY, width: c.width, height: c.height)
        let started = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            let s = ScrollCaptureSession.start(screen: screen, localRect: local, scale: screen.backingScaleFactor, configure: { s in
                s.includeOwnWindows = true
                if offscreen {
                    // The window draws itself into a picture (works with the display asleep); the screen isn't used.
                    s.frameSource = { [weak self] in
                        guard let v = self?.window.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
                        v.cacheDisplay(in: v.bounds, to: rep)
                        return rep.cgImage
                    }
                }
                if !events {
                    // --lag: the window starts scrolling a quarter second after being asked, like a browser does.
                    let lag = CommandLine.arguments.contains("--lag") ? 0.25 : 0
                    s.scroller = { [weak self] pts in
                        DispatchQueue.main.asyncAfter(deadline: .now() + lag) {
                            guard let clip = self?.scroll.contentView, let doc = self?.scroll.documentView else { return }
                            let maxY = max(0, doc.frame.height - clip.bounds.height)
                            clip.scroll(to: NSPoint(x: 0, y: min(maxY, max(0, clip.bounds.origin.y + pts))))
                            self?.scroll.reflectScrolledClipView(clip)
                        }
                    }
                }
            }) { img in
                print(String(format: "finished in %.1f s", Date().timeIntervalSince(started)))
                exit(Self.verify(img, scale: screen.backingScaleFactor) ? 0 : 1)
            }
            var counts: [String: Int] = [:]
            s.onStep = { step in
                if CommandLine.arguments.contains("--manual") { counts["\(step)".components(separatedBy: "(")[0], default: 0] += 1 }
                else if step != .still { print("step: \(step)") }
            }
            if CommandLine.arguments.contains("--manual") {
                self.scrollByHand(s) { print("steps: \(counts.sorted { $0.key < $1.key })"); s.finish(keep: true) }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { s.startAuto() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 120) { print("FAIL: still running after 120 s"); exit(1) }
        }
    }

    /// --manual: scrolls the way a hand on a trackpad does: steady movement of a few points every frame, with
    /// pauses, bursts of different speeds and a short scroll back up, then stops at the bottom.
    private func scrollByHand(_ s: ScrollCaptureSession, done: @escaping () -> Void) {
        let plan: [(speed: CGFloat, seconds: Double)] = [(0, 0.5), (4, 2), (0, 0.4), (9, 1.5), (-6, 0.6), (3, 1), (0, 0.2), (12, 3), (0, 0.3), (7, 6)]
        var t = 0.0
        for (speed, seconds) in plan {
            var e = 0.0
            while e < seconds {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + t + e) { s.scroller?(speed) }
                e += 1.0 / 60
            }
            t += seconds
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + t + 1.5, execute: done)
    }

    /// The colour of row i's square: one of 216 (6 levels per channel).
    static func color(_ i: Int) -> (Int, Int, Int) { (i % 6 * 51, i / 6 % 6 * 51, i / 36 % 6 * 51) }

    static func verify(_ img: CGImage?, scale: CGFloat) -> Bool {
        guard let img, let f = ScrollFrame(image: img) else { print("FAIL: no picture"); return false }
        if let path = ProcessInfo.processInfo.environment["SNIPBOARD_SCROLL_SAVE"],
           let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)     // the joined picture, to look at
        }
        print("picture: \(f.width) x \(f.height) pixels")
        var ok = true
        let wantH = Int(((headerH + CGFloat(rows) * rowH) * scale).rounded())
        if abs(f.height - wantH) > Int(2 * scale) { print("FAIL: height \(f.height), expected about \(wantH)"); ok = false }
        // Walk down the picture reading each row's number from its black and white cells.
        var seen: [Int] = [], runs: [Int] = []
        var headerRows = 0
        let hx = Int(26 * scale)
        for y in 0..<f.height {
            let h = (y * f.width + hx) * 4
            if f.pixels[h] < 60 && f.pixels[h + 1] < 70 && f.pixels[h + 2] > 80 && f.pixels[h + 2] < 150 && y < Int(headerH * scale) + 4 { headerRows += 1; continue }
            var v = 0, clear = true
            for k in 0..<8 {
                let x = Int((barX + CGFloat(k) * 10 + 4) * scale)
                let i = (y * f.width + x) * 4
                let l = (Int(f.pixels[i]) * 3 + Int(f.pixels[i + 1]) * 6 + Int(f.pixels[i + 2])) / 10
                if l < 90 { v |= 1 << k } else if l < 170 { clear = false }       // grey: a cell's soft edge
            }
            guard clear, v > 0, v <= rows else { continue }          // (all dark: the header's edge)
            let idx = v - 1
            if seen.last == idx { runs[runs.count - 1] += 1 } else { seen.append(idx); runs.append(1) }
        }
        let expected = Array(0..<rows)
        if seen != expected {
            let firstBad = zip(seen, expected).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(seen.count, expected.count)
            print("FAIL: rows read \(seen.count), first out of order at position \(firstBad): \(Array(seen[max(0, firstBad - 2)..<min(seen.count, firstBad + 3)]))")
            ok = false
        }
        let cellH = Int(barH * scale)
        if let bad = runs.firstIndex(where: { abs($0 - cellH) > 2 }) { print("FAIL: row \(bad) number cells are \(runs[bad]) pixels tall, expected \(cellH)"); ok = false }
        if headerRows < Int((headerH - 4) * scale) { print("FAIL: header only \(headerRows) pixel rows at the top"); ok = false }
        print(ok ? "PASS: header once, \(seen.count) rows in order, none repeated or missing" : "live test failed")
        return ok
    }

    private final class HeaderView: NSView {
        override func draw(_ dirtyRect: NSRect) {
            NSColor(srgbRed: 0.1, green: 0.15, blue: 0.43, alpha: 1).setFill(); bounds.fill()
            drawText("Fixed header: stays put while the list scrolls", at: NSPoint(x: 70, y: 20), font: Fluent.body, color: .white)
        }
    }

    static let barX: CGFloat = 410, barH: CGFloat = 12
    private final class ListView: NSView {
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.white.setFill(); dirtyRect.fill()
            let first = max(0, Int(dirtyRect.minY / rowH)), last = min(rows - 1, Int(dirtyRect.maxY / rowH))
            guard first <= last else { return }
            for i in first...last {
                let y = CGFloat(i) * rowH
                let (r, g, b) = color(i)
                NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1).setFill()
                NSRect(x: 10, y: y + 4, width: 32, height: 32).fill()
                drawText("Row \(i + 1): the quick brown fox jumps over the lazy dog", at: NSPoint(x: 54, y: y + 11), font: Fluent.body, color: .black)
                // The row number as 8 black or white cells (read back by verify; survives any display's colours).
                NSColor.black.setFill()
                for k in 0..<8 where (i + 1) >> k & 1 == 1 { NSRect(x: barX + CGFloat(k) * 10, y: y + 14, width: 8, height: barH).fill() }
            }
        }
    }
}

/// `--scroll-areatest`: a real scrolling capture of any part of the screen while someone (or a test tool) scrolls it,
/// for trying real apps. `--rect x,y,w,h` (points, top-left of the main screen) picks the area; the capture stops when
/// the file given by `--stop-file` appears (or after 120 s) and the joined picture is written to `--out`.
/// With `--screen-out <file>` instead, it only saves a picture of the whole main screen (to find the area).
/// Nothing goes to the clipboard.
final class ScrollAreaTest: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        guard let screen = NSScreen.main else { exit(1) }
        if let out = argValue("--screen-out") {
            Task {
                do {
                    let shots = try await ScreenCaptureService.captureAllDisplays()
                    let id = ScreenCaptureService.displayID(of: screen)
                    guard let s = shots.first(where: { $0.displayID == id }) ?? shots.first else { print("FAIL: no display"); exit(1) }
                    Self.write(s.image, to: out)
                    print("screen \(screen.frame.width)x\(screen.frame.height) points, picture \(s.image.width)x\(s.image.height)")
                    exit(0)
                } catch { print("FAIL: \(error)"); exit(1) }
            }
            return
        }
        let v = (argValue("--rect") ?? "").split(separator: ",").compactMap { Double($0) }
        guard v.count == 4, let out = argValue("--out"), let stop = argValue("--stop-file") else {
            print("usage: --scroll-areatest --rect x,y,w,h --stop-file f --out f.png"); exit(2)
        }
        let rect = NSRect(x: v[0], y: v[1], width: v[2], height: v[3])
        let started = Date()
        let s = ScrollCaptureSession.start(screen: screen, localRect: rect, scale: screen.backingScaleFactor) { img in
            guard let img else { print("FAIL: no picture"); exit(1) }
            Self.write(img, to: out)
            print(String(format: "picture %dx%d after %.1f s", img.width, img.height, Date().timeIntervalSince(started)))
            exit(0)
        }
        var counts: [String: Int] = [:]
        s.onStep = { step in counts["\(step)".components(separatedBy: "(")[0], default: 0] += 1 }
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            if FileManager.default.fileExists(atPath: stop) || Date().timeIntervalSince(started) > 120 {
                print("steps: \(counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
                s.finish(keep: true)
            }
        }
    }

    static func write(_ img: CGImage, to path: String) {
        guard let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d)
    }
}

/// `--scroll-webtest <url> --out <file> [--manual]`: a real scrolling capture of a web page shown by SnipBoard in a
/// web view (the browser engine Safari uses), scrolled by script: Auto-scroll, or with --manual small steps like
/// a person scrolling. The joined picture is written to --out, to look at. Nothing goes to the clipboard.
final class WebScrollTest: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var web: WKWebView!

    func applicationDidFinishLaunching(_ n: Notification) {
        guard let screen = NSScreen.main, let u = argValue("--scroll-webtest"), let url = URL(string: u), let out = argValue("--out") else {
            print("usage: --scroll-webtest <url> --out f.png [--manual]"); exit(2)
        }
        let size = NSSize(width: 960, height: 700)
        let vf = screen.visibleFrame
        window = NSWindow(contentRect: NSRect(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2, width: size.width, height: size.height),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "SnipBoard scrolling test (web page)"
        window.level = .floating
        web = WKWebView(frame: NSRect(origin: .zero, size: size))
        window.contentView = web
        window.orderFrontRegardless()
        web.load(URLRequest(url: url))
        let manual = CommandLine.arguments.contains("--manual")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [self] in
            let c = window.contentRect(forFrameRect: window.frame), f = screen.frame
            let local = NSRect(x: c.minX - f.minX, y: f.maxY - c.maxY, width: c.width, height: c.height)
            let started = Date()
            var counts: [String: Int] = [:]
            let s = ScrollCaptureSession.start(screen: screen, localRect: local, scale: screen.backingScaleFactor, configure: { s in
                s.includeOwnWindows = true
                s.scroller = { [weak self] pts in self?.web.evaluateJavaScript("window.scrollBy(0, \(pts))") }
            }) { img in
                print("steps: \(counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
                guard let img else { print("FAIL: no picture"); exit(1) }
                ScrollAreaTest.write(img, to: out)
                print(String(format: "picture %dx%d after %.1f s", img.width, img.height, Date().timeIntervalSince(started)))
                exit(0)
            }
            s.onStep = { step in counts["\(step)".components(separatedBy: "(")[0], default: 0] += 1 }
            if manual {
                // Small uneven steps with short pauses, like a person turning a scroll wheel, until the page stops moving.
                var lastY = -1.0, still = 0, i = 0
                Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] t in
                    i += 1
                    self?.web.evaluateJavaScript("window.scrollBy(0, \([23, 61, 40, 0, 88, 17][i % 6])); window.scrollY") { v, _ in
                        let y = (v as? Double) ?? 0
                        if y == lastY { still += 1 } else { still = 0 }
                        lastY = y
                        if still > 12 { t.invalidate(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { s.finish(keep: true) } }
                    }
                }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { s.startAuto() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 150) { print("FAIL: still running after 150 s"); exit(1) }
        }
    }
}
