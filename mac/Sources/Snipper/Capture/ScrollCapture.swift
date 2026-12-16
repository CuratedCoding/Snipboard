import AppKit
import ScreenCaptureKit

/// Scrolling capture. After a box is chosen, SnipBoard keeps taking pictures of it while the page scrolls,
/// by hand or with Auto-scroll, and joins them into one tall picture (`ScrollStitcher`).
///
/// A picture is used once the screen has held still for a moment, so smooth scrolling and pages that are still
/// drawing don't get half-drawn pictures in. A blue outline marks the box, and a small bar under it shows progress
/// and has Auto-scroll, Done and Cancel. Neither appears in the pictures.
final class ScrollCaptureSession {
    static private(set) var current: ScrollCaptureSession?

    /// How often the box is pictured while capturing.
    static let tick: UInt64 = 70_000_000
    /// Auto-scroll waits this long after each scroll, so the macOS scroll bar can fade out of the picture.
    static let settle: TimeInterval = 1.3
    /// Auto-scroll: no picture is taken until this long after a step.
    static let startDelay: TimeInterval = 0.5

    let screen: NSScreen
    let localRect: NSRect           // in the screen's top-left points
    let globalRect: NSRect          // AppKit global coordinates
    let scale: CGFloat
    let stitcher: ScrollStitcher
    /// Tests: picture SnipBoard's own windows too (normally they're left out) and scroll with this instead of
    /// scroll-wheel events.
    var includeOwnWindows = false
    var scroller: ((CGFloat) -> Void)?
    /// Tests: where pictures come from instead of the screen.
    var frameSource: (() -> CGImage?)?
    var onStep: ((ScrollStitcher.Step) -> Void)?

    private let outline: ScrollOutlineWindow
    private let bar: ScrollBarWindow
    private var task: Task<Void, Never>?
    private var monitors: [Any] = []
    private var done: ((CGImage?) -> Void)?
    private(set) var auto = false
    private var autoStep: CGFloat = 0
    private var autoStill = 0
    private var cursorBefore: CGPoint?

    @discardableResult
    static func start(screen: NSScreen, localRect: NSRect, scale: CGFloat, configure: ((ScrollCaptureSession) -> Void)? = nil,
                      done: @escaping (CGImage?) -> Void) -> ScrollCaptureSession {
        current?.finish(keep: false)
        let s = ScrollCaptureSession(screen: screen, localRect: localRect, scale: scale, done: done)
        current = s
        configure?(s)
        s.begin()
        return s
    }

    private init(screen: NSScreen, localRect: NSRect, scale: CGFloat, done: @escaping (CGImage?) -> Void) {
        self.screen = screen
        self.localRect = localRect
        self.scale = scale
        self.done = done
        let f = screen.frame
        globalRect = NSRect(x: f.minX + localRect.minX, y: f.maxY - localRect.maxY, width: localRect.width, height: localRect.height)
        // About 16 points on the right are left out of the matching: macOS draws its overlay scroll bar there.
        stitcher = ScrollStitcher(maxHeight: 30_000, minOverlap: Int(16 * scale))
        outline = ScrollOutlineWindow(around: globalRect)
        bar = ScrollBarWindow(below: globalRect, on: screen)
        bar.view.onAuto = { [weak self] in self?.toggleAuto() }
        bar.view.onDone = { [weak self] in self?.finish(keep: true) }
        bar.view.onCancel = { [weak self] in self?.finish(keep: false) }
    }

    private func begin() {
        outline.orderFrontRegardless()
        bar.orderFrontRegardless()
        bar.view.status = "Scroll down slowly. SnipBoard adds to the picture as you go."
        bar.view.canAuto = scroller != nil || AXIsProcessTrusted()
        // Esc finishes, like Done. Typed keys reach SnipBoard only while it's in front; elsewhere macOS shows them to
        // SnipBoard only with Accessibility permission (the same permission Auto-scroll needs).
        let esc: (NSEvent) -> Bool = { [weak self] e in
            guard e.keyCode == 53, let self else { return false }
            DispatchQueue.main.async { self.finish(keep: true) }
            return true
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { esc($0) ? nil : $0 }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { _ = esc($0) }) { monitors.append(m) }
        // Hand the keyboard back to the app being captured, so its own keys (Space, Page Down) scroll it.
        if !includeOwnWindows { NSApp.deactivate() }
        task = Task { @MainActor [weak self] in await self?.run() }
    }

    // MARK: Capture loop

    @MainActor
    private func run() async {
        let filter = frameSource == nil ? await makeFilter() : nil
        guard filter != nil || frameSource != nil else {
            bar.view.status = "Couldn't start capturing this area."
            debug("no filter")
            return
        }
        let config = SCStreamConfiguration()
        config.sourceRect = localRect
        config.width = Int((localRect.width * scale).rounded())
        config.height = Int((localRect.height * scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best
        // Pictures come in the display's own colours: asking the capture for sRGB converts on the graphics card with
        // dithering that depends on where a pixel is on screen, so the same text scrolled up a little no longer
        // matches exactly. ScrollFrame converts to sRGB itself, the same way every time.
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let ignore = Int(16 * scale)

        var previous: ScrollFrame?
        var used = false            // `previous` has already been given to the stitcher
        var scrolledAt = Date.distantPast
        while !Task.isCancelled, ScrollCaptureSession.current === self {
            let img: CGImage
            do {
                if let frameSource { guard let i = frameSource() else { throw CaptureError.failed("no test picture") }; img = i }
                else { img = try await SCScreenshotManager.captureImage(contentFilter: filter!, configuration: config) }
            } catch { debug("capture failed: \(error)"); try? await Task.sleep(nanoseconds: Self.tick); continue }
            let frame = await Task.detached { ScrollFrame(image: img, ignoreRight: ignore) }.value
            guard !Task.isCancelled, ScrollCaptureSession.current === self, let frame else { break }
            debug("frame \(frame.width)x\(frame.height) same=\(previous?.samePixels(as: frame) ?? false)")
            if let p = previous, p.samePixels(as: frame) {
                // The screen has held still: use this picture once (Auto-scroll only uses pictures taken at rest).
                // After an Auto-scroll step, wait a moment first: apps start scrolling a little after being asked
                // (browsers then glide), and a picture from before the page moved would make the next step too long.
                if !used && (!auto || Date().timeIntervalSince(scrolledAt) >= Self.startDelay) {
                    used = true
                    let step = stitcher.add(frame)
                    dumpFrame(img, step)
                    report(step)
                    if auto && step == .full { finish(keep: true); return }
                }
                if auto, Date().timeIntervalSince(scrolledAt) >= Self.settle {
                    if !autoAdvance() { finish(keep: true); return }
                    scrolledAt = Date()
                    used = false
                }
            } else {
                previous = frame
                used = false
                if !auto {
                    // Scrolling by hand: use every new picture straight away, so steady scrolling without pauses
                    // still overlaps from one picture to the next.
                    used = true
                    let step = stitcher.add(frame)
                    dumpFrame(img, step)
                    report(step)
                }
            }
            try? await Task.sleep(nanoseconds: Self.tick)
        }
    }

    private static let debugOn = ProcessInfo.processInfo.environment["SNIPBOARD_SCROLL_DEBUG"] != nil
    /// With SNIPBOARD_SCROLL_DEBUG_DIR set, every picture given to the stitcher is saved there (for working out a bad join).
    private var dumped = 0
    private func dumpFrame(_ img: CGImage, _ step: ScrollStitcher.Step) {
        guard let dir = ProcessInfo.processInfo.environment["SNIPBOARD_SCROLL_DEBUG_DIR"] else { return }
        dumped += 1
        let url = URL(fileURLWithPath: dir).appendingPathComponent(String(format: "%03d-%@.png", dumped, "\(step)"))
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d)
    }
    private func debug(_ s: @autoclosure () -> String) { if Self.debugOn { print("scroll: \(s())") } }

    @MainActor
    private func makeFilter() async -> SCContentFilter? {
        let content: SCShareableContent
        do { content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
        catch { debug("shareable content: \(error)"); return nil }
        let id = ScreenCaptureService.displayID(of: screen)
        guard let display = content.displays.first(where: { $0.displayID == id }) else { debug("display \(id) not in \(content.displays.map { $0.displayID })"); return nil }
        if includeOwnWindows {
            let mine = [outline.windowNumber, bar.windowNumber].map { CGWindowID($0) }
            return SCContentFilter(display: display, excludingWindows: content.windows.filter { mine.contains($0.windowID) })
        }
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        return SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
    }

    private func report(_ step: ScrollStitcher.Step) {
        onStep?(step)
        if step != .still { lastStep = step }
        let size = "\(Int((CGFloat(stitcher.height) / scale).rounded())) points tall"
        switch step {
        case .started: bar.view.status = "Scroll down slowly. SnipBoard adds to the picture as you go."
        case .added: bar.view.status = "Picture so far: \(size). Keep scrolling, or click Done."
        case .still: break
        case .upward: bar.view.status = "Scroll down to keep going. Scrolling up isn't added."
        case .noMatch: bar.view.status = auto ? "Catching up…" : "That was too far to join up. Scroll back up a little."
        case .full: bar.view.status = "Reached the longest picture SnipBoard makes (\(size)). Click Done."
        }
        bar.view.needsDisplay = true
    }

    // MARK: Auto-scroll

    /// Turns Auto-scroll on (the button does the same).
    func startAuto() { if !auto { toggleAuto() } }

    private func toggleAuto() {
        if auto { stopAuto(); return }
        guard scroller != nil || AXIsProcessTrusted() else {
            // Sending scroll-wheel events to another app needs Accessibility permission; macOS asks.
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            bar.view.status = "Auto-scroll needs Accessibility permission: turn on SnipBoard in System Settings > Privacy & Security > Accessibility, then click Auto-scroll again."
            bar.view.needsDisplay = true
            return
        }
        auto = true
        autoStep = localRect.height * 0.75
        autoStill = 0
        bar.view.autoOn = true
        bar.view.status = "Scrolling… It stops at the end of the page. Click Done or press Esc to finish sooner."
        if scroller == nil {
            // Scroll-wheel events go to the window under the pointer, so it moves to the middle of the box.
            cursorBefore = CGEvent(source: nil)?.location
            let mainH = NSScreen.screens.first?.frame.height ?? 0
            CGWarpMouseCursorPosition(CGPoint(x: globalRect.midX, y: mainH - globalRect.midY))
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        bar.view.needsDisplay = true
    }

    private func stopAuto() {
        auto = false
        bar.view.autoOn = false
        bar.view.status = "Picture so far: \(Int((CGFloat(stitcher.height) / scale).rounded())) points tall. Keep scrolling, or click Done."
        bar.view.needsDisplay = true
        restoreCursor()
    }

    /// One Auto-scroll step. Returns false at the bottom of the page.
    private var lastHeight = 0
    private var lastStep: ScrollStitcher.Step = .started
    @MainActor
    private func autoAdvance() -> Bool {
        if lastStep == .noMatch {
            // The page moved further than asked and the pictures don't overlap: go back up a little, then take smaller steps.
            lastStep = .still
            scroll(by: -autoStep * 0.5)
            autoStep = max(localRect.height * 0.25, autoStep * 0.6)
            return true
        }
        let h = stitcher.height
        if lastHeight > 0 && h == lastHeight {
            // Nothing new came into view: wait once more (pages that load more as you reach the end), then stop.
            autoStill += 1
            if autoStill >= 2 { return false }
        } else {
            autoStill = 0
        }
        lastHeight = h
        scroll(by: autoStep)
        return true
    }

    private func scroll(by points: CGFloat) {
        if let scroller { scroller(points); return }
        let src = CGEventSource(stateID: .combinedSessionState)
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        let at = CGPoint(x: globalRect.midX, y: mainH - globalRect.midY)
        // A few smaller wheel events, like a trackpad swipe, rather than one big jump.
        let sign = points < 0 ? -1 : 1
        var left = Int(abs(points).rounded())
        var delay = 0.0
        while left > 0 {
            let n = min(40, left)
            left -= n
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                // Negative wheel values scroll the page down.
                guard let e = CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 1, wheel1: Int32(-n * sign), wheel2: 0, wheel3: 0) else { return }
                e.location = at
                e.post(tap: .cghidEventTap)
            }
            delay += 0.012
        }
    }

    private func restoreCursor() {
        if let p = cursorBefore { CGWarpMouseCursorPosition(p); CGAssociateMouseAndMouseCursorPosition(1) }
        cursorBefore = nil
    }

    // MARK: End

    /// Ends the capture. With `keep`, the joined picture goes on like any other snip.
    func finish(keep: Bool) {
        guard ScrollCaptureSession.current === self else { return }
        ScrollCaptureSession.current = nil
        task?.cancel()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        restoreCursor()
        outline.orderOut(nil)
        bar.orderOut(nil)
        let image = keep ? stitcher.makeImage() : nil
        let d = done
        done = nil
        d?(image)
    }
}

// MARK: - Windows

/// The blue outline around the box being captured. Clicks and scrolls pass through it.
final class ScrollOutlineWindow: NSWindow {
    init(around r: NSRect) {
        super.init(contentRect: r.insetBy(dx: -4, dy: -4), styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .floating
        sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false
        contentView = OutlineView(frame: NSRect(origin: .zero, size: frame.size))
    }
    private final class OutlineView: NSView {
        override func draw(_ dirtyRect: NSRect) {
            Fluent.accent.setStroke()
            let p = NSBezierPath(rect: bounds.insetBy(dx: 2, dy: 2)); p.lineWidth = 3
            p.setLineDash([10, 5], count: 2, phase: 0)
            p.stroke()
        }
    }
}

/// The bar under the box: progress, Auto-scroll, Done and Cancel. It never takes the keyboard.
final class ScrollBarWindow: NSPanel {
    let view = ScrollBarView()

    init(below r: NSRect, on screen: NSScreen) {
        let size = view.preferredSize
        let vf = screen.visibleFrame
        var origin = NSPoint(x: round(r.midX - size.width / 2), y: r.minY - 12 - size.height)
        if origin.y < vf.minY + 8 { origin.y = r.maxY + 12 }                       // no room under it: above
        if origin.y + size.height > vf.maxY - 8 { origin.y = r.minY + 16 }          // no room above: inside, at the bottom
        origin.x = min(max(vf.minX + 8, origin.x), vf.maxX - size.width - 8)
        super.init(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = view
    }
    override var canBecomeKey: Bool { false }
}

final class ScrollBarView: NSView {
    override var isFlipped: Bool { true }
    var status = "" { didSet { needsDisplay = true } }
    var autoOn = false { didSet { layoutButtons() } }
    var canAuto = true { didSet { autoButton.titleColor = canAuto ? nil : Fluent.textSecondary; autoButton.needsDisplay = true } }
    var onAuto: (() -> Void)?
    var onDone: (() -> Void)?
    var onCancel: (() -> Void)?
    let preferredSize = NSSize(width: 560, height: 56)
    private let autoButton = FluentButton(style: .standard, glyph: .scrollSnip, title: "Auto-scroll", tooltip: "SnipBoard scrolls down for you until the end of the page")
    private let doneButton = FluentButton(style: .accent, title: "Done", tooltip: "Finish and keep the picture")
    private let cancelButton = FluentButton(style: .overlaySubtle, glyph: .close, tooltip: "Cancel")

    init() {
        super.init(frame: NSRect(origin: .zero, size: preferredSize))
        autoButton.action = { [weak self] in self?.onAuto?() }
        doneButton.action = { [weak self] in self?.onDone?() }
        cancelButton.action = { [weak self] in self?.onCancel?() }
        [autoButton, doneButton, cancelButton].forEach(addSubview)
        layoutButtons()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func layoutButtons() {
        autoButton.title = autoOn ? "Stop" : "Auto-scroll"
        autoButton.glyph = autoOn ? .stop : .scrollSnip
        let y: CGFloat = 12, h: CGFloat = 32
        cancelButton.frame = NSRect(x: bounds.width - 44, y: y, width: 36, height: h)
        let dw = max(72, doneButton.intrinsicWidth)
        doneButton.frame = NSRect(x: cancelButton.frame.minX - 8 - dw, y: y, width: dw, height: h)
        let aw = max(120, autoButton.intrinsicWidth)
        autoButton.frame = NSRect(x: doneButton.frame.minX - 8 - aw, y: y, width: aw, height: h)
        subviews.forEach { $0.needsDisplay = true }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Fluent.overlayCornerRadius, yRadius: Fluent.overlayCornerRadius)
        Fluent.overlayToolbarFill.setFill(); p.fill()
        NSColor(white: 0, alpha: 0.1).setStroke(); p.lineWidth = 1; p.stroke()
        let textRect = NSRect(x: 16, y: 6, width: autoButton.frame.minX - 28, height: bounds.height - 12)
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byWordWrapping
        let attrs: [NSAttributedString.Key: Any] = [.font: Fluent.caption, .foregroundColor: Fluent.textPrimary, .paragraphStyle: para]
        let s = NSAttributedString(string: status, attributes: attrs)
        let h = min(textRect.height, ceil(s.boundingRect(with: textRect.size, options: [.usesLineFragmentOrigin]).height))
        s.draw(with: NSRect(x: textRect.minX, y: textRect.midY - h / 2, width: textRect.width, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
