import AppKit

enum CaptureOrigin { case hotkey, mainWindow }

/// Orchestrates a snip: freeze the screens, show the overlay and toolbar, take the selection,
/// then copy / save / notify / open the editor.
final class CaptureCoordinator {
    static let shared = CaptureCoordinator()
    private(set) var overlays: [SelectionOverlayWindow] = []
    private var toolbar: OverlayToolbarWindow?
    private var shots: [DisplayShot] = []
    private var origin: CaptureOrigin = .hotkey
    private var hiddenMainWindow = false
    var isActive: Bool { !overlays.isEmpty }
    var mode: SnipMode = .rectangle
    /// Recording area: rectangle or window (a click on the desktop records the whole screen).
    var recordMode: SnipMode = .rectangle
    var kind: CaptureKind = .snip
    var quickMarkup = false
    var colorPicker = false
    /// True while Text Extractor is the active tool: the floating bar stays up with its button lit.
    var extractorMode = false

    /// ⌥ Shift S: opens the capture toolbar straight away (no delay, like Win + Shift + S).
    func startFromHotkey(kind: CaptureKind = .snip) {
        begin(origin: .hotkey, kind: kind, delay: 0)
    }

    /// The main window's "New" button: honours the delay setting and opens the editor afterwards.
    func startFromMainWindow() {
        let s = AppSettings.shared
        begin(origin: .mainWindow, kind: s.captureKind, delay: s.captureKind == .snip ? s.snipDelay : 0)
    }

    func begin(origin: CaptureOrigin, kind: CaptureKind, delay: Int) {
        guard !isActive, ScreenRecorder.shared.state == .idle, ScrollCaptureSession.current == nil else { return }
        // A shortcut pressed while Text Extractor is open switches the bar over to that tool.
        if TextExtractorController.shared.isActive {
            if origin == .hotkey { TextExtractorController.shared.switchToSnip(kind) }
            return
        }
        guard Permissions.ensureScreenRecording() else { return }
        extractorMode = false
        self.origin = origin
        self.kind = kind
        mode = AppSettings.shared.snipMode
        recordMode = AppSettings.shared.recordMode
        quickMarkup = false
        colorPicker = false
        // Hide our own window while snipping so it stays out of the picture.
        if let w = MainWindowController.shared?.window, w.isVisible {
            w.orderOut(nil)
            hiddenMainWindow = true
        } else {
            hiddenMainWindow = false
        }
        if delay > 0 {
            // A delayed snip just waits: no countdown is drawn.
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(delay)) { [weak self] in self?.freezeAndShow() }
        } else {
            // Give the hidden window a moment to leave the screen before freezing it.
            DispatchQueue.main.asyncAfter(deadline: .now() + (hiddenMainWindow ? 0.25 : 0.01)) { self.freezeAndShow() }
        }
    }

    private func freezeAndShow() {
        Task {
            do {
                let shots = try await ScreenCaptureService.captureAllDisplays()
                await MainActor.run { self.showOverlays(shots) }
            } catch {
                await MainActor.run {
                    self.restoreMainWindow()
                    if case CaptureError.noPermission = error { _ = Permissions.ensureScreenRecording() }
                    else { NSLog("Capture failed: \(error)") }
                }
            }
        }
    }

    /// Back from Text Extractor to a snip or recording on the same frozen screens, keeping the floating bar.
    func resume(withShots shots: [DisplayShot], kind k: CaptureKind, bar: OverlayToolbarWindow?, mainWasOpen: Bool) {
        guard !isActive else { return }
        origin = .hotkey
        hiddenMainWindow = mainWasOpen
        extractorMode = false
        bar?.showCaptureContent()
        kind = k
        AppSettings.shared.captureKind = k
        mode = AppSettings.shared.snipMode
        recordMode = AppSettings.shared.recordMode
        quickMarkup = false
        colorPicker = false
        showOverlays(shots, reusing: bar)
    }

    private func showOverlays(_ shots: [DisplayShot], reusing bar: OverlayToolbarWindow? = nil) {
        self.shots = shots
        let windows = ScreenCaptureService.pickableWindows()
        overlays = shots.map { SelectionOverlayWindow(shot: $0, windows: windows, coordinator: self) }
        NSApp.activate(ignoringOtherApps: true)
        for o in overlays { o.orderFrontRegardless() }
        let mouse = NSEvent.mouseLocation
        let screenWithMouse = overlays.first { $0.shot.screen.frame.contains(mouse) } ?? overlays.first
        screenWithMouse?.makeKey()
        if let bar {
            toolbar = bar
        } else {
            let tb = OverlayToolbarWindow(screen: OverlayToolbarWindow.preferredScreen(), coordinator: self)
            tb.present()
            toolbar = tb
        }
        refreshOverlays()
        // Full-screen mode captures at once.
        if kind == .snip && mode == .fullscreen { captureFullScreen() }
    }

    func refreshOverlays() {
        overlays.forEach { $0.overlayView.modeChanged() }
        toolbar?.refresh()
    }

    func setMode(_ m: SnipMode) {
        if kind == .record {
            // Recording only has Rectangle and Window; it keeps its own choice apart from the snip mode.
            recordMode = m == .window ? .window : .rectangle
            AppSettings.shared.recordMode = recordMode
            refreshOverlays()
            return
        }
        mode = m
        AppSettings.shared.snipMode = m
        refreshOverlays()
        if m == .fullscreen && kind == .snip { captureFullScreen() }
    }

    func setKind(_ k: CaptureKind) {
        kind = k
        AppSettings.shared.captureKind = k
        if k == .record { quickMarkup = false; colorPicker = false }
        refreshOverlays()
    }

    func switchToTextExtractor() {
        let s = shots
        // The floating bar stays on screen and is handed to Text Extractor.
        let bar = toolbar
        toolbar = nil
        close(animated: false)
        let hidden = hiddenMainWindow ? [MainWindowController.shared?.window].compactMap { $0 } : []
        hiddenMainWindow = false
        TextExtractorController.shared.begin(withShots: s, bar: bar, hidden: hidden)
    }

    func cancel() {
        close(animated: true)
        restoreMainWindow()
    }

    private func restoreMainWindow() {
        if hiddenMainWindow { MainWindowController.shared?.showWindow(nil) }
        hiddenMainWindow = false
    }

    func close(animated: Bool) {
        toolbar?.dismiss(animated: animated)
        toolbar = nil
        overlays.forEach { $0.orderOut(nil) }
        overlays = []
        FluentMenu.dismiss()
        ToolTipController.shared.cancel(for: nil)
    }

    // MARK: Results

    /// A rectangle (or freeform bounding box) on one display, in its local top-left points.
    func finish(shot: DisplayShot, rect: NSRect, mask: NSBezierPath? = nil, ink: [Annotation] = []) {
        if kind == .record {
            let screen = shot.screen
            close(animated: false)
            ScreenRecorder.shared.prepare(screen: screen, localRect: rect, origin: origin) { [weak self] in self?.restoreMainWindow() }
            return
        }
        guard var img = shot.crop(localRect: rect) else { cancel(); return }
        if !ink.isEmpty {
            // Quick-markup ink is drawn in the display's pixel space; shift it into the crop.
            let s = shot.scale
            let shifted = ink.map { a -> Annotation in
                guard case .stroke(var st) = a else { return a }
                st.points = st.points.map { CGPoint(x: $0.x - rect.minX * s, y: $0.y - rect.minY * s) }
                return .stroke(st)
            }
            img = AnnotationRenderer.render(base: img, items: shifted)
        }
        if let mask { img = applyMask(img, path: mask, rect: rect, scale: shot.scale) ?? img }
        let overlay = overlays.first { $0.shot.displayID == shot.displayID }
        overlay?.overlayView.flash(rect: rect) { [weak self] in
            self?.close(animated: true)
            self?.deliver(img, scale: shot.scale)
        }
        if overlay == nil { close(animated: true); deliver(img, scale: shot.scale) }
    }

    /// Scrolling: the frozen screen goes away and SnipBoard keeps picturing this area while the page scrolls.
    func finishScrolling(shot: DisplayShot, rect: NSRect) {
        let screen = shot.screen, scale = shot.scale
        close(animated: false)
        ScrollCaptureSession.start(screen: screen, localRect: rect, scale: scale) { [weak self] img in
            if let img { self?.deliver(img, scale: scale) } else { self?.restoreMainWindow() }
        }
    }

    func finishWindow(_ w: PickableWindow, shot: DisplayShot, localRect: NSRect) {
        if kind == .record {
            // Record this window (it is followed if it moves).
            let screen = shot.screen
            close(animated: false)
            ScreenRecorder.shared.prepare(screen: screen, localRect: localRect, origin: origin, window: w) { [weak self] in self?.restoreMainWindow() }
            return
        }
        let fallback = shot.crop(localRect: localRect)
        overlays.first { $0.shot.displayID == shot.displayID }?.overlayView.flash(rect: localRect) { [weak self] in
            self?.close(animated: true)
            Task {
                let img = (try? await ScreenCaptureService.captureWindow(w.id)) ?? fallback
                await MainActor.run { if let img { self?.deliver(img, scale: shot.scale) } else { self?.restoreMainWindow() } }
            }
        }
    }

    /// Full screen: every display combined into one image, laid out as arranged in macOS.
    func captureFullScreen() {
        guard !shots.isEmpty else { return }
        let union = shots.reduce(NSRect.null) { $0.union($1.screen.frame) }
        let scale = shots.map { $0.scale }.max() ?? 2
        let w = Int(union.width * scale), h = Int(union.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.interpolationQuality = .high
        for s in shots {
            let f = s.screen.frame
            ctx.draw(s.image, in: CGRect(x: (f.minX - union.minX) * scale, y: (f.minY - union.minY) * scale, width: f.width * scale, height: f.height * scale))
        }
        guard let img = ctx.makeImage() else { return }
        let done = shots.count
        var flashed = 0
        for o in overlays {
            o.overlayView.flash(rect: o.overlayView.bounds) { [weak self] in
                flashed += 1
                if flashed == done { self?.close(animated: true); self?.deliver(img, scale: scale) }
            }
        }
    }

    private func applyMask(_ img: CGImage, path: NSBezierPath, rect: NSRect, scale: CGFloat) -> CGImage? {
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Path is in flipped local points; convert into the crop's bottom-left pixel space.
        let t = AffineTransform(translationByX: -rect.minX, byY: -rect.minY)
        let p = path.copy() as! NSBezierPath
        p.transform(using: t)
        let flip = NSAffineTransform()
        flip.translateX(by: 0, yBy: CGFloat(h))
        flip.scaleX(by: scale, yBy: -scale)
        p.transform(using: flip as AffineTransform)
        ctx.addPath(p.cgPathCompat)
        ctx.clip()
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// What happens immediately after a snip: clipboard, auto-save, then editor or notification.
    func deliver(_ raw: CGImage, scale: CGFloat) {
        let img = OutputService.applyBorderIfNeeded(raw)
        OutputService.copy(image: img)
        var saved: URL?
        if AppSettings.shared.autoSaveScreenshots { saved = OutputService.autoSave(image: img) }
        let openEditor = origin == .mainWindow || hiddenMainWindow
        hiddenMainWindow = false
        if openEditor {
            EditorWindows.open(image: img, scale: scale)
        } else if AppSettings.shared.snipThenClose {
            // Setting: copy and save, then go away (no notification, no editor).
        } else {
            ToastWindow.show(image: img, outcome: !AppSettings.shared.autoSaveScreenshots ? .off : (saved != nil ? .saved : .failed)) {
                EditorWindows.open(image: img, scale: scale)
            }
        }
    }
}

enum EditorWindows {
    /// Opens a capture in the main window, or in a new window when "Multiple windows" is on
    /// (off by default: new captures go into the window that is already open).
    static func open(image: CGImage, scale: CGFloat) {
        if AppSettings.shared.multipleWindows, let main = MainWindowController.shared, case .editor = main.page {
            let c = MainWindowController.make()
            MainWindowController.extraWindows.append(c)
            c.window?.setFrameTopLeftPoint(NSPoint(x: (main.window?.frame.minX ?? 100) + 24, y: (main.window?.frame.maxY ?? 800) - 24))
            c.showEditor(image: image, scale: scale)
            return
        }
        let c = MainWindowController.shared ?? MainWindowController.make()
        MainWindowController.shared = c
        c.showEditor(image: image, scale: scale)
    }
}

extension NSBezierPath {
    var cgPathCompat: CGPath {
        let path = CGMutablePath()
        var pts = [NSPoint](repeating: .zero, count: 3)
        for i in 0..<elementCount {
            switch element(at: i, associatedPoints: &pts) {
            case .moveTo: path.move(to: pts[0])
            case .lineTo: path.addLine(to: pts[0])
            case .curveTo, .cubicCurveTo: path.addCurve(to: pts[2], control1: pts[0], control2: pts[1])
            case .quadraticCurveTo: path.addQuadCurve(to: pts[1], control: pts[0])
            case .closePath: path.closeSubpath()
            @unknown default: break
            }
        }
        return path
    }
}

/// Countdown shown before a delayed snip.
final class CountdownWindow {
    private static var window: NSPanel?
    static func run(seconds: Int, then done: @escaping () -> Void) {
        guard let screen = NSScreen.main else { done(); return }
        let size = NSSize(width: 96, height: 96)
        let p = NSPanel(contentRect: NSRect(x: screen.frame.midX - 48, y: screen.frame.midY - 48, width: size.width, height: size.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.level = .screenSaver; p.ignoresMouseEvents = true
        p.sharingType = .none
        let v = CountView(frame: NSRect(origin: .zero, size: size))
        p.contentView = v
        window = p
        var left = seconds
        v.value = left
        p.orderFrontRegardless()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
            left -= 1
            if left <= 0 {
                t.invalidate()
                p.orderOut(nil)
                window = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: done)
            } else {
                v.value = left
                v.needsDisplay = true
            }
        }
    }
    private final class CountView: NSView {
        var value = 0
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            NSColor(white: 0.1, alpha: 0.72).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
            drawText("\(value)", in: bounds, font: Fluent.font(44, .semibold), color: .white, alignment: .center)
        }
    }
}
