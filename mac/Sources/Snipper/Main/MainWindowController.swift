import AppKit
import AVKit

/// What the main window is showing.
enum MainPage {
    case landing
    case editor
    case video(URL)
    case settings
    /// Clipboard history in the content area (the screenshot editor keeps its state underneath).
    case clipboard
}

/// The main window: Windows 11 title bar, top toolbar, and the canvas/settings area.
final class MainWindowController: NSWindowController, NSWindowDelegate {
    static var shared: MainWindowController?
    static var extraWindows: [MainWindowController] = []
    static var allWindows: [NSWindow] { ([shared] + extraWindows).compactMap { $0?.window } }

    let root = MainRootView()
    private(set) var page: MainPage = .landing {
        didSet {
            // The version shows in the title bar while Settings is open.
            if case .settings = page { window?.title = "\(AppInfo.name) \(AppInfo.version)" } else { window?.title = AppInfo.name }
            root.titleBar.needsDisplay = true
        }
    }

    static func make() -> MainWindowController {
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: Fluent.windowSize),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.title = AppInfo.name
        for b: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] { win.standardWindowButton(b)?.isHidden = true }
        win.minSize = NSSize(width: 400, height: 200)
        win.backgroundColor = Fluent.windowBackground
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .aqua)
        win.sharingType = .readOnly
        let c = MainWindowController(window: win)
        win.delegate = c
        win.contentView = c.root
        c.root.controller = c
        win.center()
        return c
    }

    func showLanding() {
        page = .landing
        root.setPage(.landing)
    }

    /// Window frame before Settings opened, restored by the back arrow.
    private var frameBeforeSettings: NSRect?

    /// Where Settings goes back to (back arrow, Esc or the window's X): the page it was opened from, the floating
    /// clipboard, or nothing (opened from the menu bar or Text Extractor with no window open: the window closes).
    struct SettingsReturn {
        /// The page to show again; nil closes the window.
        var page: MainPage?
        /// Opened from the floating clipboard: it comes back too.
        var reopenPanel = false
    }
    private var settingsReturn = SettingsReturn(page: .landing)

    /// Settings: the window grows (long and narrow) to show every snipping setting, then shrinks back on "back".
    /// `returnTo` nil: back to the page showing now if the window is open, otherwise the window closes.
    func showSettings(returnTo: SettingsReturn? = nil) {
        if case .settings = page {} else {
            frameBeforeSettings = window?.frame
            settingsReturn = returnTo ?? SettingsReturn(page: window?.isVisible == true ? page : nil)
        }
        page = .settings
        root.setPage(.settings)
        window?.makeFirstResponder(root.settings)
        guard let win = window, let vf = (win.screen ?? NSScreen.main)?.visibleFrame else { return }
        let width: CGFloat = 560
        let contentH = Fluent.titleBarHeight + root.settings.heightThroughSnipping(width: width)
        let frameH = win.frameRect(forContentRect: NSRect(x: 0, y: 0, width: width, height: contentH)).height
        var f = win.frame
        let top = f.maxY
        f.size = NSSize(width: width, height: min(frameH, vf.height))
        f.origin.y = top - f.size.height
        if f.minY < vf.minY { f.origin.y = vf.minY }
        if f.maxY > vf.maxY { f.origin.y = vf.maxY - f.size.height }
        if f.maxX > vf.maxX { f.origin.x = vf.maxX - f.size.width }
        if f.minX < vf.minX { f.origin.x = vf.minX }
        win.setFrame(f, display: true, animate: win.isVisible)
    }

    /// Back arrow, Esc or X in Settings: back to where Settings was opened from, at the earlier window size.
    func closeSettings() {
        guard case .settings = page else { return }
        let back = settingsReturn
        settingsReturn = SettingsReturn(page: .landing)
        switch back.page {
        case nil:
            showLanding()
            frameBeforeSettings = nil
            window?.close()
        case .some(let p):
            switch p {
            case .editor: page = .editor; root.setPage(.editor)
            case .video(let u): page = .video(u); root.setPage(.video(u))
            case .clipboard:
                page = .clipboard
                root.setPage(.clipboard)
                root.clipboard.prepareForShow()
                window?.makeFirstResponder(root.clipboard)
            case .landing, .settings: showLanding()
            }
            if let f = frameBeforeSettings, let win = window {
                win.setFrame(f, display: true, animate: win.isVisible)
            }
            frameBeforeSettings = nil
        }
        if back.reopenPanel { ClipboardPanelController.shared.show() }
    }

    /// Page to return to when the clipboard is closed (editor keeps its image and edits meanwhile).
    private var pageBeforeClipboard: MainPage = .landing

    /// Shows clipboard history in the main window, or goes back to the previous page if it's already shown.
    func toggleClipboard() {
        if case .clipboard = page { closeClipboard(); return }
        guard ClipboardFeature.shared.isOn else { return }
        pageBeforeClipboard = page
        page = .clipboard
        root.setPage(.clipboard)
        root.clipboard.prepareForShow()
        if let win = window, win.frame.height < 520 || win.frame.width < 520 {
            var f = win.frame
            let size = NSSize(width: max(f.width, 560), height: max(f.height, 640))
            f.origin.y -= size.height - f.height
            f.size = size
            if let vf = win.screen?.visibleFrame, !vf.contains(f) { f.origin = NSPoint(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2) }
            win.setFrame(f, display: true)
        }
        window?.makeFirstResponder(root.clipboard)
    }

    func closeClipboard() {
        guard case .clipboard = page else { return }
        switch pageBeforeClipboard {
        case .editor: page = .editor; root.setPage(.editor)
        case .video(let u): showVideo(url: u)
        default: showLanding()
        }
    }

    /// Opens a capture in the editor and grows the window to fit it.
    func showEditor(image: CGImage, scale: CGFloat) {
        frameBeforeSettings = nil
        page = .editor
        root.editor.load(image: image, pointScale: scale)
        root.setPage(.editor)
        fitWindow(toContent: NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func showVideo(url: URL) {
        page = .video(url)
        root.setPage(.video(url))
        fitWindow(toContent: NSSize(width: 800, height: 450))
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func fitWindow(toContent content: NSSize) {
        guard let win = window, let screen = win.screen ?? NSScreen.main else { return }
        let chrome = Fluent.titleBarHeight + Fluent.toolbarRowHeight
        let vf = screen.visibleFrame
        var w = max(Fluent.editorMinSize.width, min(content.width + 48, vf.width * 0.85))
        var h = max(Fluent.editorMinSize.height, min(content.height + chrome + 48 + (content.width + 48 < Fluent.expandedWindowMinWidth ? 48 : 0), vf.height * 0.85))
        w = round(w); h = round(h)
        var f = win.frame
        f.origin.y += f.height - h
        f.size = NSSize(width: w, height: h)
        if !vf.contains(f) { f.origin = NSPoint(x: vf.midX - w / 2, y: vf.midY - h / 2) }
        win.setFrame(f, display: true, animate: false)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // The X in Settings goes back to where Settings was opened from, like the back arrow.
        if case .settings = page, MainWindowController.shared === self {
            closeSettings()
            return false
        }
        if case .editor = page, root.editor.hasUnsavedEdits, AppSettings.shared.askToSaveScreenshots {
            let a = NSAlert()
            a.messageText = "Do you want to save your work?"
            a.informativeText = "There are unsaved changes."
            a.addButton(withTitle: "Save")
            a.addButton(withTitle: "Don't save")
            a.addButton(withTitle: "Cancel")
            switch a.runModal() {
            case .alertFirstButtonReturn: root.editor.saveAs(); return false
            case .alertThirdButtonReturn: return false
            default: break
            }
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        MainWindowController.extraWindows.removeAll { $0 === self }
        if MainWindowController.shared === self {
            // Closing resets the window to its start page.
            showLanding()
            frameBeforeSettings = nil
            window?.setContentSize(Fluent.windowSize)
        }
        // With no window left the app goes back to being invisible (no Dock icon) but keeps its shortcuts.
        (NSApp.delegate as? AppDelegate)?.windowsDidClose()
    }
}

/// Root content view: title bar + toolbar row + page content.
final class MainRootView: FluentView {
    weak var controller: MainWindowController?
    let titleBar = TitleBarView()
    let toolbar = MainToolbar()
    let landing = LandingView()
    let editor = EditorView()
    let bottomBar = BottomBarView()
    lazy var settings = SettingsView()
    lazy var clipboard: ClipboardView = {
        let v = ClipboardView(presentation: .embedded, theme: .light)
        v.onPaste = { items, plain in
            // From the main window, paste into the app you were using before SnipBoard.
            ClipPaster.paste(items, plainText: plain, into: ClipboardFeature.shared.lastExternalApp, activate: true)
        }
        v.onOpenInEditor = { [weak self] item in
            guard let img = ClipStore.shared.image(of: item) else { return }
            self?.controller?.showEditor(image: img, scale: self?.window?.backingScaleFactor ?? 2)
        }
        v.onOpenSettings = { [weak self] in self?.controller?.showSettings() }
        v.onClose = { [weak self] in self?.controller?.closeClipboard() }
        v.onEmoji = { ClipNative.showEmojiAndSymbols(returningTo: ClipboardFeature.shared.lastExternalApp) }
        v.onImagePlayground = { item in ClipNative.showImagePlayground(idea: item.flatMap { ClipStore.shared.plainText(of: $0) }) { _ in } }
        return v
    }()
    private var videoView: AVPlayerView?
    private(set) var page: MainPage = .landing

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(landing)
        addSubview(editor)
        addSubview(bottomBar)
        addSubview(toolbar)
        addSubview(titleBar)
        editor.isHidden = true
        toolbar.root = self
        editor.toolbar = toolbar
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged), name: .settingsChanged, object: nil)
        // Back from System Settings: what's allowed may have changed.
        NotificationCenter.default.addObserver(self, selector: #selector(appActivated), name: NSApplication.didBecomeActiveNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func appActivated() {
        toolbar.refresh()
        if case .settings = page { settings.refreshPermissions() }
    }

    @objc private func settingsChanged() {
        toolbar.refresh()
        landing.needsDisplay = true
        // Clipboard turned off while shown: go back.
        if case .clipboard = page, !ClipboardFeature.shared.isOn { controller?.closeClipboard() }
    }

    func setPage(_ p: MainPage) {
        page = p
        landing.isHidden = true
        editor.isHidden = true
        videoView?.removeFromSuperview(); videoView = nil
        settings.removeFromSuperview()
        clipboard.removeFromSuperview()
        toolbar.isHidden = false
        switch p {
        case .landing:
            landing.isHidden = false
        case .editor:
            editor.isHidden = false
        case .video(let url):
            let v = AVPlayerView()
            v.player = AVPlayer(url: url)
            v.controlsStyle = .floating
            addSubview(v, positioned: .below, relativeTo: toolbar)
            videoView = v
        case .settings:
            toolbar.isHidden = true
            settings.reload()
            addSubview(settings, positioned: .below, relativeTo: titleBar)
        case .clipboard:
            addSubview(clipboard, positioned: .below, relativeTo: toolbar)
        }
        toolbar.mode = {
            switch p {
            case .editor: return .editor
            case .video: return .video
            default: return .landing
            }
        }()
        needsLayout = true
        layoutSubtreeIfNeeded()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        titleBar.frame = NSRect(x: 0, y: 0, width: w, height: Fluent.titleBarHeight)
        let compact = w < Fluent.expandedWindowMinWidth
        let bottomRow: CGFloat = (toolbar.mode == .editor && compact) ? 48 : 0
        toolbar.compact = compact
        toolbar.frame = NSRect(x: 0, y: Fluent.titleBarHeight, width: w, height: Fluent.toolbarRowHeight)
        let contentTop = Fluent.titleBarHeight + Fluent.toolbarRowHeight
        let content = NSRect(x: 0, y: contentTop, width: w, height: max(0, bounds.height - contentTop - bottomRow))
        landing.frame = content
        editor.frame = content
        videoView?.frame = content
        clipboard.frame = content
        toolbar.bottomRowFrame = NSRect(x: 0, y: bounds.height - bottomRow, width: w, height: bottomRow)
        bottomBar.frame = toolbar.bottomRowFrame
        bottomBar.isHidden = bottomRow == 0
        settings.frame = NSRect(x: 0, y: Fluent.titleBarHeight, width: w, height: bounds.height - Fluent.titleBarHeight)
        toolbar.layoutButtons()
    }

    override func draw(_ dirtyRect: NSRect) {
        Fluent.windowBackground.setFill()
        bounds.fill()
        if case .settings = page { return }
        // Canvas top border (CanvasRootGrid BorderThickness="0,1,0,0").
        Fluent.dividerStroke.setFill()
        NSRect(x: 0, y: Fluent.titleBarHeight + Fluent.toolbarRowHeight - 1, width: bounds.width, height: 1).fill()
    }
}

/// Bottom tool row used by a compact editor window.
final class BottomBarView: FluentView {
    override func draw(_ dirtyRect: NSRect) {
        Fluent.windowBackground.setFill(); bounds.fill()
        Fluent.dividerStroke.setFill(); NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }
}

/// Windows 11 caption area: app icon, title, minimise / maximise / close buttons.
final class TitleBarView: FluentView {
    private let minButton = FluentButton(style: .caption, glyph: .minimize)
    private let maxButton = FluentButton(style: .caption, glyph: .maximize)
    private let closeButton = FluentButton(style: .captionClose, glyph: .close)

    override init(frame: NSRect) {
        super.init(frame: frame)
        minButton.action = { [weak self] in self?.window?.miniaturize(nil) }
        maxButton.action = { [weak self] in self?.window?.zoom(nil) }
        closeButton.action = { [weak self] in self?.window?.performClose(nil) }
        [minButton, maxButton, closeButton].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = Fluent.captionButtonWidth, h = Fluent.titleBarHeight
        closeButton.frame = NSRect(x: bounds.width - w, y: 0, width: w, height: h)
        maxButton.frame = NSRect(x: bounds.width - 2 * w, y: 0, width: w, height: h)
        minButton.frame = NSRect(x: bounds.width - 3 * w, y: 0, width: w, height: h)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.zoom(nil); return }
        window?.performDrag(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        AppIconArt.draw(in: NSRect(x: 12, y: 8, width: 16, height: 16))
        drawText(window?.title ?? AppInfo.name, in: NSRect(x: 38, y: 0, width: 300, height: Fluent.titleBarHeight), font: Fluent.title, color: Fluent.textPrimary)
    }
}

/// The app's own icon: a dashed selection edge and a pair of blades on a pale tan clipboard, with a chrome clip
/// gripping the board's top edge right above the blades (original artwork). Designed on a 16-unit grid with a
/// top-left origin.
enum AppIconArt {
    /// Full-size app icon: a light rounded tile with the mark (flipped context).
    static func drawTile(in r: NSRect) {
        let inset = r.width * 0.1
        let tile = r.insetBy(dx: inset, dy: inset)
        let radius = tile.width * 0.225
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowBlurRadius = r.width * 0.03
        sh.shadowOffset = NSSize(width: 0, height: -r.width * 0.01)
        sh.shadowColor = NSColor(white: 0, alpha: 0.3)
        sh.set()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: tile, xRadius: radius, yRadius: radius).fill()
        NSGraphicsContext.restoreGraphicsState()
        let clip = NSBezierPath(roundedRect: tile, xRadius: radius, yRadius: radius)
        NSGradient(starting: NSColor(hex: 0xFFFFFF), ending: NSColor(hex: 0xE6EEF7))!.draw(in: clip, angle: 90)
        let box = tile.insetBy(dx: tile.width * 0.16, dy: tile.width * 0.16)
        drawMark(origin: box.origin, unit: box.width / 16)
    }

    /// The mark alone (title bar, toolbar), fitted inside `r` (flipped context).
    static func draw(in r: NSRect) {
        let unit = min(r.width / bounds.width, r.height / bounds.height)
        drawMark(origin: NSPoint(x: r.midX - bounds.midX * unit, y: r.midY - bounds.midY * unit), unit: unit)
    }

    /// Where the clip sits: centred over the blades, gripping the top edge across the middle of its lip.
    private static let clipX: CGFloat = 9.0
    private static let edgeY: CGFloat = 1.8
    /// The whole mark is moved to stay centred in the tile with the clip on top.
    private static let shift = NSPoint(x: -0.6, y: 1.6)
    /// The mark's extent in grid units, after `shift` (dashes on the left, the board on the right, the clip head at
    /// the top, the blade rings at the bottom).
    private static let bounds = NSRect(x: 0.1, y: -2.2, width: 16.6, height: 18.95)

    private static func drawMark(origin: NSPoint, unit s: CGFloat) {
        func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: origin.x + (x + shift.x) * s, y: origin.y + (y + shift.y) * s) }
        // A pale tan clipboard behind everything: its top edge is where the clip grips, its left edge runs along
        // the dashed line, and it spreads right and down behind the blades. A hint, not the subject.
        let bo = pt(1.5, edgeY), bf = pt(2 * clipX - 1.5, 15.8)
        let boardRect = NSRect(x: min(bo.x, bf.x), y: min(bo.y, bf.y), width: abs(bf.x - bo.x), height: abs(bf.y - bo.y))
        let board = NSBezierPath(roundedRect: boardRect, xRadius: 1.1 * s, yRadius: 1.1 * s)
        NSGradient(starting: NSColor(hex: 0xF6ECD8), ending: NSColor(hex: 0xEFE1C6))!.draw(in: board, angle: -90)
        board.lineWidth = 0.14 * s
        NSColor(hex: 0xDCC8A4).setStroke(); board.stroke()
        // Dashed selection edge, as squares down the left side, the first one's top level with the board's top.
        NSColor(hex: 0xE0533C).setFill()
        let d: CGFloat = 1.6
        var dashes: [(CGFloat, CGFloat)] = []
        for k in 0...3 { dashes.append((1.5, edgeY + d / 2 + CGFloat(k) * 2.86)) }
        for c in dashes {
            let o = pt(c.0 - d / 2, c.1 - d / 2)
            NSBezierPath(rect: NSRect(x: o.x, y: o.y, width: d * s, height: d * s)).fill()
        }
        // Blades.
        let blade = NSBezierPath()
        blade.move(to: pt(6, 5)); blade.line(to: pt(11.5, 11.5))
        blade.move(to: pt(11.5, 5)); blade.line(to: pt(6, 11.5))
        blade.lineWidth = 1.4 * s
        NSColor(hex: 0x1E6FC9).setStroke(); blade.stroke()
        NSColor(hex: 0x2CA8D8).setStroke()
        for o in [pt(10.5, 10.5), pt(3.5, 10.5)] {
            let ring = NSBezierPath(ovalIn: NSRect(x: o.x, y: o.y, width: 4 * s, height: 4 * s))
            ring.lineWidth = 1.3 * s
            ring.stroke()
        }
        drawClip(unit: s, pt: pt)
    }

    /// A chrome clipboard clip: a raised body with scalloped shoulders running up a long neck to a round head with
    /// a hole, in front of it a hard-edged lip across the top edge.
    private static func drawClip(unit s: CGFloat, pt: (CGFloat, CGFloat) -> NSPoint) {
        let cx = clipX
        let outline = NSColor(hex: 0x3E4A5A)
        let ow: CGFloat = 0.13
        let chrome = NSGradient(colors: [NSColor(hex: 0xF4F7FA), NSColor(hex: 0xC2CAD4), NSColor(hex: 0x86929F), NSColor(hex: 0xD3DAE2)],
                                atLocations: [0, 0.4, 0.8, 1], colorSpace: .sRGB)!
        // Body, neck and head (with its hole) as one piece.
        let neck: CGFloat = 0.7, bodyHalf: CGFloat = 2.05, bodyTop: CGFloat = -0.1, scallopEnd: CGFloat = -0.95
        let neckTop: CGFloat = -1.55, headR: CGFloat = 1.2
        let headY = neckTop - sqrt(headR * headR - neck * neck)
        let c = pt(cx, headY)
        let a0 = asin(neck / headR) * 180 / .pi
        let body = NSBezierPath()
        body.move(to: pt(cx - bodyHalf, edgeY))
        body.line(to: pt(cx - bodyHalf, bodyTop))
        body.curve(to: pt(cx - neck, scallopEnd), controlPoint1: pt(cx - 1.15, bodyTop), controlPoint2: pt(cx - neck, bodyTop - 0.35))
        body.line(to: pt(cx - neck, neckTop))
        // Over the top of the head (y grows downwards, so increasing angles go over the top).
        body.appendArc(withCenter: c, radius: headR * s, startAngle: 90 + a0, endAngle: 450 - a0, clockwise: false)
        body.line(to: pt(cx + neck, scallopEnd))
        body.curve(to: pt(cx + bodyHalf, bodyTop), controlPoint1: pt(cx + neck, bodyTop - 0.35), controlPoint2: pt(cx + 1.15, bodyTop))
        body.line(to: pt(cx + bodyHalf, edgeY))
        body.close()
        let hole: CGFloat = 0.5
        body.append(NSBezierPath(ovalIn: NSRect(x: c.x - hole * s, y: c.y - hole * s, width: 2 * hole * s, height: 2 * hole * s)))
        body.windingRule = .evenOdd
        chrome.draw(in: body, angle: -90)
        body.lineWidth = ow * s; outline.setStroke(); body.stroke()
        // Polished rim around the hole.
        let rim = NSBezierPath(ovalIn: NSRect(x: c.x - 0.8 * s, y: c.y - 0.8 * s, width: 1.6 * s, height: 1.6 * s))
        rim.lineWidth = 0.18 * s
        NSColor(white: 1, alpha: 0.75).setStroke(); rim.stroke()
        // Lip: flat top, ends cut back at an angle, a crisp bottom edge that bows slightly, with hard chrome bands.
        let top = edgeY - 0.8, bottom = edgeY + 0.8
        let half: CGFloat = 3.8, cut: CGFloat = 0.3
        let lip = NSBezierPath()
        lip.move(to: pt(cx - half + cut, top))
        lip.line(to: pt(cx + half - cut, top))
        lip.line(to: pt(cx + half, bottom - 0.12))
        lip.curve(to: pt(cx - half, bottom - 0.12), controlPoint1: pt(cx + 1.6, bottom + 0.12), controlPoint2: pt(cx - 1.6, bottom + 0.12))
        lip.close()
        NSGradient(colors: [NSColor(hex: 0xFFFFFF), NSColor(hex: 0xDCE2E9), NSColor(hex: 0x5E6A79), NSColor(hex: 0x9BA6B3), NSColor(hex: 0xF6F8FA)],
                   atLocations: [0, 0.3, 0.55, 0.78, 1], colorSpace: .sRGB)!.draw(in: lip, angle: -90)
        lip.lineWidth = ow * s; outline.setStroke(); lip.stroke()
        // Glint along the top of the lip.
        let glint = NSBezierPath()
        glint.move(to: pt(cx - half + cut + 0.35, top + 0.16)); glint.line(to: pt(cx + half - cut - 0.35, top + 0.16))
        glint.lineWidth = 0.1 * s
        NSColor(white: 1, alpha: 0.95).setStroke(); glint.stroke()
    }
}

/// The landing tip: "Press ⌥ + Shift + S to start a snip" (WinShiftSTipTextBlock).
final class LandingView: FluentView {
    override func draw(_ dirtyRect: NSRect) {
        Fluent.canvasBackground.setFill()
        bounds.fill()
        let s = AppSettings.shared
        let isRecord = s.captureKind == .record
        let combo = s.shortcut(for: isRecord ? .record : .snip)
        let start = "Press ", end = isRecord ? " to start a recording" : " to start a snip"
        let regular = Fluent.font(Fluent.tipFontSize)
        let bold = Fluent.font(Fluent.tipFontSize, .semibold)
        let str = NSMutableAttributedString(string: start, attributes: [.font: regular, .foregroundColor: Fluent.textPrimary])
        str.append(NSAttributedString(string: combo.display, attributes: [.font: bold, .foregroundColor: Fluent.textPrimary]))
        str.append(NSAttributedString(string: end, attributes: [.font: regular, .foregroundColor: Fluent.textPrimary]))
        // Centred, at most 840 pt wide with 20 pt padding (wraps if longer), lifted by the
        // style's 30 pt bottom margin (half of it shifts the centre).
        let ps = NSMutableParagraphStyle()
        ps.alignment = .center
        str.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: str.length))
        let maxW = min(Fluent.tipMaxWidth, bounds.width) - Fluent.tipPadding * 2
        let size = str.boundingRect(with: NSSize(width: max(40, maxW), height: 1000), options: [.usesLineFragmentOrigin]).size
        let y = bounds.midY - size.height / 2 - Fluent.tipMarginBottom / 2
        let w = ceil(size.width) + 2
        str.draw(with: NSRect(x: round(bounds.midX - w / 2), y: round(y), width: w, height: ceil(size.height) + 2), options: [.usesLineFragmentOrigin])
    }
}
