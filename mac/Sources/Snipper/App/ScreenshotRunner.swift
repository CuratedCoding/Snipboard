import AppKit

/// `--screenshot <file.png>`: opens the main window (or a chosen state), lets it draw ~120 frames,
/// writes the window's picture as a PNG at 1x scale and exits. Needs no Screen Recording permission.
final class ScreenshotRunner: NSObject, NSApplicationDelegate {
    private var quitQuestion: AnyObject?
    let output: String
    let state: String
    private var window: NSWindow?
    private weak var clipboard: ClipboardView?
    private var frames = 0

    init(output: String, state: String) {
        self.output = output
        self.state = state
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let win: NSWindow
        switch state {
        case "toolbar":
            win = demoWindow(size: NSSize(width: 498, height: 239)) { v in
                let c = CaptureCoordinator.shared
                c.mode = AppSettings.shared.snipMode
                c.kind = .snip
                let bar = OverlayToolbarView(coordinator: c)
                bar.frame = NSRect(x: 74, y: 7, width: bar.preferredSize.width, height: bar.preferredSize.height)
                v.addSubview(bar)
            }
        case let s where s.hasPrefix("quit"):
            let q = QuitQuestion.make()
            quitQuestion = q
            q.panel.appearance = NSAppearance(named: s.contains("dark") ? .darkAqua : .aqua)
            win = q.panel
        case "menubar-icon":
            win = demoWindow(size: NSSize(width: 160, height: 160)) { v in
                let i = NSImageView(frame: NSRect(x: 16, y: 16, width: 128, height: 128))
                i.image = MenuBarItem.icon()
                i.imageScaling = .scaleProportionallyUpOrDown
                i.contentTintColor = .white
                v.addSubview(i)
            }
        case "toast":
            let img = sampleImage()
            let (t, d) = ToastWindow.lines(for: .saved)
            let heroH = min(180, 364 * CGFloat(img.height) / CGFloat(img.width))
            let h = heroH + 40 + 56 + 48
            win = demoWindow(size: NSSize(width: 404, height: h + 40)) { v in
                let tv = ToastWindow.ToastView(frame: NSRect(x: 20, y: 20, width: 364, height: h))
                tv.title = t; tv.detail = d; tv.image = img; tv.heroH = heroH; tv.button = "Markup and share"
                v.addSubview(tv)
            }
        case "scroll-bar":
            win = demoWindow(size: NSSize(width: 600, height: 96)) { v in
                let b = ScrollBarView()
                b.status = "Picture so far: 2,340 points tall. Keep scrolling, or click Done."
                b.setFrameOrigin(NSPoint(x: 20, y: 20))
                v.addSubview(b)
            }
        case "show-capture", "show-extractor", "show-scrolling":
            let screen = NSScreen.main!
            let shot = DisplayShot(screen: screen, displayID: 0, image: ShowcaseArt.desktop(pixels: screen.frame.width * 2))
            win = demoWindow(size: ShowcaseArt.size) { v in
                let over: NSView, bar: NSView
                if state != "show-extractor" {
                    let c = CaptureCoordinator.shared
                    c.kind = .snip
                    if state == "show-scrolling" { c.mode = .scrolling }
                    let o = SelectionOverlayView(shot: shot, windows: [], coordinator: c)
                    if state == "show-capture" { o.showSample(selection: ShowcaseArt.chart) }
                    let t = OverlayToolbarView(coordinator: c)
                    over = o; bar = t; bar.setFrameSize(t.preferredSize)
                } else {
                    let o = ExtractorView(shot: shot, controller: TextExtractorController.shared)
                    o.showSample(selection: ShowcaseArt.paragraph.insetBy(dx: -8, dy: -6))
                    let t = ExtractorToolbar()
                    over = o; bar = t; bar.setFrameSize(t.preferredSize)
                }
                over.frame = v.bounds
                v.addSubview(over)
                bar.setFrameOrigin(NSPoint(x: (v.bounds.width - bar.frame.width) / 2, y: 16))
                v.addSubview(bar)
            }
        case let s where s.hasPrefix("clipboard"):
            AppSettings.shared.theme = s.contains("dark") ? .dark : .light
            ClipboardFeature.shared.testMode = true
            ClipboardFeature.shared.accessibilityNoticeDismissed = true
            ClipboardFeature.shared.pasteboardNoticeDismissed = true
            if s.contains("show") { ShowcaseArt.fillClipboard(ClipStore.shared) } else { ClipSelfTest.populateSamples(ClipStore.shared, image: sampleImage()) }
            if s.contains("formatted") { ClipSelfTest.populateFormatted(ClipStore.shared, image: sampleImage()) }
            win = demoWindow(size: NSSize(width: 400, height: 720)) { v in
                let view = ClipboardView(presentation: .floating, theme: .floating())
                clipboard = view
                let f = NSRect(x: 20, y: 20, width: 360, height: 680)
                let bg = NSView(frame: f)
                bg.wantsLayer = true
                bg.layer?.cornerRadius = 10
                bg.layer?.backgroundColor = (s.contains("dark") ? NSColor(hex: 0x202020) : NSColor(hex: 0xF3F3F3)).cgColor
                bg.layer?.borderWidth = 1
                bg.layer?.borderColor = NSColor(white: s.contains("dark") ? 1 : 0, alpha: 0.1).cgColor
                v.addSubview(bg)
                view.frame = f
                v.addSubview(view)
                view.prepareForShow()
                if s.contains("select") {
                    view.setSelectMode(true)
                    let ids = view.list.items.map { $0.id }
                    for i in [2, 0, 3] where i < ids.count { view.list.selection.toggle(ids[i]) }
                    view.list.refreshTiles()
                    view.selectionChanged()
                }
                if s.contains("search") { view.openSearch(); view.searchFor("report") }
                #if arch(x86_64) || MODEL_AI
                if s.contains("write") {
                    _ = AISettings.sampleWindow("")
                    view.prepareForShow(); view.openWrite(source: nil); view.showSampleWrite(s)
                }
                #else
                if s.contains("write") { view.openWrite(source: nil) }
                #endif
                if s.contains("show"), s.contains("write") { view.showSampleRequest("fix the spelling and make it polite", on: 1) }
                view.layoutSubtreeIfNeeded()
            }
        #if arch(x86_64) || MODEL_AI
        case let s where s.hasPrefix("ai-"):
            win = NSWindow(contentViewController: AISettings.sampleWindow(String(s.dropFirst(3))))
            win.appearance = NSAppearance(named: .aqua)
        #endif
        case "extractor", "extractor-back":
            win = demoWindow(size: NSSize(width: 700, height: 240)) { v in
                let t = ExtractorToolbar()
                t.showsBack = state == "extractor-back"
                let s = t.preferredSize
                t.frame = NSRect(x: (700 - s.width) / 2, y: 12, width: s.width, height: s.height)
                v.addSubview(t)
            }
        default:
            let c = MainWindowController.make()
            MainWindowController.shared = c
            win = c.window!
            switch state {
            case "record":
                AppSettings.shared.captureKind = .record
                c.root.setPage(.landing)
            case "settings":
                win.setContentSize(NSSize(width: 500, height: 830))
                c.showSettings()
            case "settings-tall":
                c.showSettings()
                win.setContentSize(NSSize(width: 560, height: 790))
                #if arch(x86_64) || MODEL_AI
                _ = AISettings.sampleWindow("")
                win.setContentSize(NSSize(width: 560, height: 790))
                c.root.settings.scrollToCard(titled: AISettings.firstCard)
                #else
                c.root.settings.scrollToCard(titled: "AI button (Apple Intelligence)")
                #endif
            case "mainclip":
                ClipboardFeature.shared.testMode = true
                ClipboardFeature.shared.accessibilityNoticeDismissed = true
                ClipboardFeature.shared.pasteboardNoticeDismissed = true
                ClipSelfTest.populateSamples(ClipStore.shared, image: sampleImage())
                win.setContentSize(NSSize(width: 620, height: 700))
                c.toggleClipboard()
                win.setContentSize(NSSize(width: 620, height: 700))
            case "permissions":
                c.showSettings()
                win.setContentSize(NSSize(width: 560, height: 790))
                c.root.settings.scrollToPermissions()
            case "editor":
                win.setContentSize(NSSize(width: 1000, height: 640))
                c.root.editor.load(image: sampleImage(), pointScale: 2)
                c.root.setPage(.editor)
                c.root.editor.selectTool(.pen)
            case "editor-tall":
                // A scrolling capture's shape: the sample stacked eight times.
                let one = sampleImage()
                let ctx = CGContext(data: nil, width: one.width, height: one.height * 8, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                for i in 0..<8 { ctx.draw(one, in: CGRect(x: 0, y: i * one.height, width: one.width, height: one.height)) }
                win.setContentSize(NSSize(width: 1000, height: 640))
                c.root.editor.load(image: ctx.makeImage()!, pointScale: 2)
                c.root.setPage(.editor)
            case "show-editor":
                AppSettings.shared.autoCopyScreenshots = false     // the real clipboard isn't touched
                win.setContentSize(NSSize(width: 1000, height: 640))
                c.root.editor.load(image: ShowcaseArt.chartSnip(), pointScale: 2)
                c.root.setPage(.editor)
                c.root.editor.selectTool(.pen)
                ShowcaseArt.markups.forEach { c.root.editor.add($0) }
            default:
                AppSettings.shared.captureKind = .snip
                c.showLanding()
            }
            if ["modemenu", "delaymenu", "moremenu"].contains(state) {
                win.setContentSize(NSSize(width: 518, height: 260))
                c.root.layoutSubtreeIfNeeded()
                let tb = c.root.toolbar
                let items: [FluentMenuItem]
                let anchor: NSView
                switch state {
                case "modemenu":
                    anchor = tb.snipModeButton
                    items = SnipMode.allCases.map { FluentMenuItem(glyph: $0.glyph, title: $0.title, selected: $0 == AppSettings.shared.snipMode) }
                case "delaymenu":
                    anchor = tb.delayButton
                    items = snipDelays.map { FluentMenuItem(glyph: delayGlyph($0), title: delayTitle($0), selected: $0 == AppSettings.shared.snipDelay) }
                default:
                    anchor = tb.moreButton
                    items = [FluentMenuItem(glyph: .folderOpen, title: "Open file", shortcut: "Ctrl+O"), FluentMenuItem(glyph: .settings, title: "Settings")]
                }
                let m = FluentMenu.MenuView(items: items)
                let size = m.fittingSize
                let a = c.root.convert(anchor.bounds, from: anchor)
                let x = state == "moremenu" ? a.maxX - size.width + 6 : a.minX - 2
                m.frame = NSRect(x: x, y: a.maxY + 4, width: size.width, height: size.height)
                c.root.addSubview(m)
            }
        }
        window = win
        win.setFrameOrigin(NSPoint(x: 80, y: 80))
        win.orderFront(nil)
        // ~120 frames at 60 Hz.
        Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] t in
            guard let self else { return }
            self.frames += 1
            win.contentView?.needsDisplay = true
            // A live AI request is waited for, up to 20 seconds.
            if self.frames >= 120, self.frames >= 1200 || self.clipboard?.isWriting != true { t.invalidate(); self.save() }
        }
    }

    private func demoWindow(size: NSSize, build: (NSView) -> Void) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        let v = DemoBackground(frame: NSRect(origin: .zero, size: size))
        w.contentView = v
        build(v)
        return w
    }

    private func save() {
        guard let view = window?.contentView else { exit(1) }
        view.layoutSubtreeIfNeeded()
        let b = view.bounds
        let scale = CGFloat(Double(argValue("--scale") ?? "") ?? 1)     // 2 makes pictures as sharp as a Retina screen
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * scale), pixelsHigh: Int(b.height * scale), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
        rep.size = b.size
        view.cacheDisplay(in: b, to: rep)
        let url = URL(fileURLWithPath: output)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = rep.representation(using: .png, properties: [:]), (try? data.write(to: url)) != nil else {
            FileHandle.standardError.write("could not write \(output)\n".data(using: .utf8)!)
            exit(1)
        }
        print("saved \(output) (\(Int(b.width))x\(Int(b.height)))")
        if let suite = AppSettings.ephemeralSuite { UserDefaults.standard.removePersistentDomain(forName: suite) }
        if let tmp = ClipStore.rootOverride, tmp.path.hasPrefix(FileManager.default.temporaryDirectory.path) { try? FileManager.default.removeItem(at: tmp) }
        exit(0)
    }

    /// A made-up capture (a small text editor window) for showing the editor state.
    private func sampleImage() -> CGImage {
        let w = 1200, h = 760
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let g = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = g
        NSGradient(starting: NSColor(hex: 0x5B8DB8), ending: NSColor(hex: 0xB9D3E6))!.draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: 90)
        let card = NSRect(x: 120, y: 90, width: 960, height: 580)
        NSColor.white.setFill(); NSBezierPath(roundedRect: card, xRadius: 16, yRadius: 16).fill()
        NSColor(hex: 0xF3F3F3).setFill(); NSBezierPath(rect: NSRect(x: card.minX, y: card.maxY - 64, width: card.width, height: 48)).fill()
        let code = ["func greet(name: String) -> String {", "    return \"Hello, \\(name)!\"", "}", "", "let path = \"/Users/demo/Documents/report-2026.txt\""]
        for (i, l) in code.enumerated() {
            (l as NSString).draw(at: NSPoint(x: card.minX + 48, y: card.maxY - 130 - CGFloat(i) * 44),
                                 withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 28, weight: .regular), .foregroundColor: NSColor(hex: 0x1A1A1A)])
        }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    /// Dark blurred-desktop look behind the overlay toolbar.
    private final class DemoBackground: NSView {
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            NSGradient(colors: [NSColor(hex: 0x2A3440), NSColor(hex: 0x3A4652), NSColor(hex: 0x262E36)])!.draw(in: bounds, angle: 70)
        }
    }
}
