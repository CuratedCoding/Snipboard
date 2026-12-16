import AppKit

/// Post-capture editor.
final class EditorView: NSView {
    override var isFlipped: Bool { true }
    weak var toolbar: MainToolbar?

    private let scroll = NSScrollView()
    private let canvas = CanvasView()
    private let shapesBar = ShapesBar()
    private let textActionsBar = TextActionsBar()
    private let banner = BannerView()

    // Document state
    private(set) var image: CGImage?
    private(set) var items: [Annotation] = []
    private var undoStack: [(CGImage, [Annotation])] = []
    private var redoStack: [(CGImage, [Annotation])] = []
    private(set) var pointScale: CGFloat = 2
    private(set) var hasUnsavedEdits = false

    // Tool state
    private(set) var tool: EditorTool = .none
    var penColor = NSColor.black
    var penSize: CGFloat = 2
    var highlighterColor = NSColor(hex: 0xFFF100)
    var highlighterSize: CGFloat = 16
    var shapeKind: ShapeKind = .rectangle
    var shapeColor = NSColor(hex: 0xE81123)
    var shapeFill: NSColor? = nil
    var textColor = NSColor.black
    var textSize: CGFloat = 20
    private(set) var isCropping = false
    var cropRect: CGRect = .zero
    private(set) var textActionsVisible = false
    var ocrLines: [OCRLine] = []

    var zoom: CGFloat = 1 { didSet { canvas.needsDisplay = true } }
    private var fitMode = true

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.contentView = CenteringClipView()
        scroll.documentView = canvas
        canvas.editor = self
        addSubview(scroll)
        shapesBar.editor = self
        shapesBar.isHidden = true
        addSubview(shapesBar)
        textActionsBar.editor = self
        textActionsBar.isHidden = true
        addSubview(textActionsBar)
        banner.isHidden = true
        addSubview(banner)
    }
    required init?(coder: NSCoder) { fatalError() }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Identifies one editing session, so its automatic copies replace each other in clipboard history.
    private var historySession = UUID()

    func load(image: CGImage, pointScale: CGFloat) {
        historySession = UUID()
        self.image = image
        self.pointScale = max(1, pointScale)
        items = []
        undoStack = []
        redoStack = []
        hasUnsavedEdits = false
        tool = .none
        isCropping = false
        textActionsVisible = false
        ocrLines = []
        fitMode = true
        needsLayout = true
        layoutSubtreeIfNeeded()
        updateToolbar()
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        shapesBar.frame = NSRect(x: round(bounds.midX - 140), y: 8, width: 280, height: 44)
        textActionsBar.frame = NSRect(x: round(bounds.midX - 150), y: bounds.height - 64, width: 300, height: 48)
        banner.frame = NSRect(x: round(bounds.midX - 160), y: bounds.height - 60, width: 320, height: 44)
        if fitMode { zoomFit() } else { updateCanvasSize() }
    }

    override func draw(_ dirtyRect: NSRect) {
        Fluent.canvasBackground.setFill()
        bounds.fill()
    }

    // MARK: Zoom (actual size Ctrl+0, in Ctrl+Plus, out Ctrl+Minus, fit Ctrl+1)

    var imageSizePixels: CGSize { CGSize(width: image?.width ?? 1, height: image?.height ?? 1) }

    func zoomFit() {
        fitMode = true
        let avail = NSSize(width: max(50, bounds.width - 48), height: max(50, bounds.height - 48))
        let s = imageSizePixels
        let actual = 1 / pointScale
        let byWidth = min(actual, avail.width / s.width)
        let whole = min(byWidth, avail.height / s.height)
        // A very tall picture (a scrolling capture) would shrink to a sliver: fit its width and scroll down it instead.
        zoom = whole < byWidth * 0.4 ? byWidth : whole
        updateCanvasSize()
    }
    func zoomActual() { fitMode = false; zoom = 1 / pointScale; updateCanvasSize() }
    func zoom(by f: CGFloat) { fitMode = false; zoom = min(8, max(0.05, zoom * f)); updateCanvasSize() }

    private func updateCanvasSize() {
        let s = imageSizePixels
        let size = NSSize(width: max(bounds.width, s.width * zoom + 48), height: max(bounds.height, s.height * zoom + 48))
        canvas.frame = NSRect(origin: .zero, size: size)
        canvas.needsDisplay = true
    }

    /// Where the image sits inside the canvas view.
    var imageRectInCanvas: NSRect {
        let s = imageSizePixels
        let w = s.width * zoom, h = s.height * zoom
        return NSRect(x: round((canvas.bounds.width - w) / 2), y: round((canvas.bounds.height - h) / 2), width: w, height: h)
    }
    func toImage(_ p: NSPoint) -> CGPoint {
        let r = imageRectInCanvas
        return CGPoint(x: (p.x - r.minX) / zoom, y: (p.y - r.minY) / zoom)
    }
    func toCanvas(_ p: CGPoint) -> NSPoint {
        let r = imageRectInCanvas
        return NSPoint(x: r.minX + p.x * zoom, y: r.minY + p.y * zoom)
    }

    // MARK: Editing

    func pushUndo() {
        guard let image else { return }
        undoStack.append((image, items))
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func add(_ a: Annotation) {
        pushUndo()
        items.append(a)
        didEdit()
    }

    func remove(at index: Int) {
        pushUndo()
        items.remove(at: index)
        didEdit()
    }

    func eraseAll() {
        guard !items.isEmpty else { return }
        pushUndo()
        items.removeAll()
        didEdit()
        showBanner("All mark-ups have been successfully erased.")
    }

    func undo() {
        guard let last = undoStack.popLast(), let image else { return }
        redoStack.append((image, items))
        self.image = last.0
        items = last.1
        didEdit(record: false)
    }

    func redo() {
        guard let next = redoStack.popLast(), let image else { return }
        undoStack.append((image, items))
        self.image = next.0
        items = next.1
        didEdit(record: false)
    }

    private func didEdit(record: Bool = true) {
        hasUnsavedEdits = true
        if fitMode { zoomFit() } else { updateCanvasSize() }
        canvas.needsDisplay = true
        updateToolbar()
        // "Automatically copy changes": edits are copied to the clipboard.
        if AppSettings.shared.autoCopyScreenshots, let img = renderedImage() { OutputService.copy(image: img, historyTag: "edit-\(historySession.uuidString)") }
    }

    func updateToolbar() {
        toolbar?.refresh()
        toolbar?.layoutButtons()
        shapesBar.isHidden = tool != .shape
        shapesBar.needsDisplay = true
        textActionsBar.isHidden = !textActionsVisible
    }

    /// Selecting the active pen/highlighter again opens its colour and size flyout (InkToolbar behaviour).
    func selectTool(_ t: EditorTool) {
        canvas.commitText()
        if isCropping { cancelCrop() }
        if tool == t {
            switch t {
            case .pen, .highlighter, .text, .shape: showInkFlyout(for: t)
            case .eraser: showEraserFlyout()
            default: break
            }
            return
        }
        tool = t
        canvas.window?.invalidateCursorRects(for: canvas)
        updateToolbar()
    }

    private func toolButton(_ t: EditorTool) -> NSView? {
        switch t {
        case .pen: return toolbar?.penButton
        case .highlighter: return toolbar?.highlighterButton
        case .eraser: return toolbar?.eraserButton
        case .shape: return toolbar?.shapesButton
        case .text: return toolbar?.textButton
        case .none: return nil
        }
    }

    func showInkFlyout(for t: EditorTool) {
        guard let anchor = toolButton(t) else { return }
        InkFlyout.show(editor: self, tool: t, below: anchor)
    }

    func showEraserFlyout() {
        guard let anchor = toolbar?.eraserButton else { return }
        FluentMenu.show([FluentMenuItem(glyph: .eraser, title: "Erase all mark-ups") { [weak self] in self?.eraseAll() }], below: anchor)
    }

    func renderedImage() -> CGImage? {
        guard let image else { return nil }
        return AnnotationRenderer.render(base: image, items: items)
    }

    // MARK: Crop (CropViewState: Apply = Enter, Cancel = Esc)

    func beginCrop() {
        guard image != nil else { return }
        canvas.commitText()
        textActionsVisible = false
        isCropping = true
        cropRect = CGRect(origin: .zero, size: imageSizePixels)
        tool = .none
        updateToolbar()
        canvas.needsDisplay = true
        window?.makeFirstResponder(canvas)
    }

    func applyCrop() {
        guard isCropping, let flat = renderedImage() else { return }
        let r = cropRect.integral.intersection(CGRect(origin: .zero, size: imageSizePixels))
        isCropping = false
        if r.width >= 1, r.height >= 1, r.size != imageSizePixels, let c = flat.cropping(to: r) {
            pushUndo()
            image = c
            items = []
            didEdit()
        } else {
            updateToolbar()
            canvas.needsDisplay = true
        }
    }

    func cancelCrop() {
        isCropping = false
        updateToolbar()
        canvas.needsDisplay = true
    }

    // MARK: Text actions (OcrOverlayButton: scan text, copy all text, quick redact)

    func toggleTextActions() {
        canvas.commitText()
        textActionsVisible.toggle()
        updateToolbar()
        canvas.needsDisplay = true
        guard textActionsVisible, let img = renderedImage() else { return }
        textActionsBar.status = "Scanning image for text."
        Task {
            let lines = (try? await OCREngine.recognize(img, sourceScale: self.pointScale)) ?? []
            await MainActor.run {
                self.ocrLines = lines
                self.textActionsBar.status = lines.isEmpty ? "No text detected." : nil
                self.canvas.needsDisplay = true
                self.textActionsBar.needsDisplay = true
            }
        }
    }

    func copyAllText() {
        let text = OCREngine.format(ocrLines, mode: .region, technical: AppSettings.shared.ocrTechnicalText)
        guard !text.isEmpty else { showBanner("There was no text detected."); return }
        OutputService.copy(text: text)
        showBanner("Text copied")
    }

    /// Quick redact: covers email addresses and phone numbers (OcrRedactEMailAddresses / PhoneNumbers).
    func quickRedact() {
        let email = try! NSRegularExpression(pattern: "[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}", options: .caseInsensitive)
        let phone = try! NSRegularExpression(pattern: "\\+?\\d[\\d ().-]{6,}\\d")
        var rects: [CGRect] = []
        var emails = 0, phones = 0
        for l in ocrLines {
            let ns = l.text as NSString
            let full = NSRange(location: 0, length: ns.length)
            let hits = email.matches(in: l.text, range: full).map { ($0.range, true) } + phone.matches(in: l.text, range: full).map { ($0.range, false) }
            for (range, isEmail) in hits {
                // Approximate the match's box from its share of the line.
                let x0 = l.box.minX + l.box.width * CGFloat(range.location) / CGFloat(max(1, ns.length))
                let w = l.box.width * CGFloat(range.length) / CGFloat(max(1, ns.length))
                rects.append(CGRect(x: x0 - 2, y: l.box.minY - 2, width: w + 4, height: l.box.height + 4))
                if isEmail { emails += 1 } else { phones += 1 }
            }
        }
        guard !rects.isEmpty else { showBanner("There was no text to quick redact"); return }
        pushUndo()
        items.append(contentsOf: rects.map { Annotation.redaction($0) })
        didEdit()
        showBanner("\(phones) phone numbers and \(emails) emails redacted.")
    }

    // MARK: Output

    func copyToClipboard(showConfirmation: Bool) {
        guard let img = renderedImage() else { return }
        OutputService.copy(image: img)
        if showConfirmation { showBanner("Copied to clipboard") }
    }

    func saveAs() {
        guard let img = renderedImage() else { return }
        OutputService.saveAs(image: img, from: window) { [weak self] url in
            if url != nil { self?.hasUnsavedEdits = false; self?.showBanner("File saved") }
        }
    }

    func share(from view: NSView?) {
        guard let img = renderedImage(), let view else { return }
        let ns = NSImage(cgImage: img, size: NSSize(width: CGFloat(img.width) / pointScale, height: CGFloat(img.height) / pointScale))
        NSSharingServicePicker(items: [ns]).show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    func printImage() {
        guard let img = renderedImage() else { return }
        let iv = NSImageView(frame: NSRect(x: 0, y: 0, width: CGFloat(img.width) / pointScale, height: CGFloat(img.height) / pointScale))
        iv.image = NSImage(cgImage: img, size: iv.frame.size)
        NSPrintOperation(view: iv).run()
    }

    func showBanner(_ text: String) {
        banner.text = text
        banner.isHidden = false
        banner.needsDisplay = true
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hideBanner), object: nil)
        perform(#selector(hideBanner), with: nil, afterDelay: 2.5)
    }
    @objc private func hideBanner() { banner.isHidden = true }

    // MARK: Keyboard accelerators (Ctrl as on Windows; ⌘ also works on the Mac)

    override var acceptsFirstResponder: Bool { true }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        handleShortcut(e) || super.performKeyEquivalent(with: e)
    }

    func handleShortcut(_ e: NSEvent) -> Bool {
        guard !isHidden, window?.isKeyWindow == true else { return false }
        let mods = e.modifierFlags.intersection([.command, .control, .shift, .option])
        guard mods.contains(.command) || mods.contains(.control) else { return false }
        let k = e.charactersIgnoringModifiers?.lowercased() ?? ""
        switch k {
        case "z": if mods.contains(.shift) { redo() } else { undo() }
        case "y": redo()
        case "c": copyToClipboard(showConfirmation: true)
        case "s": saveAs()
        case "b": selectTool(.pen)
        case "h": selectTool(.highlighter)
        case "e": selectTool(.eraser)
        case "p": printImage()
        case "=", "+": zoom(by: 1.25)
        case "-": zoom(by: 0.8)
        case "0": zoomActual()
        case "1": zoomFit()
        default: return false
        }
        return true
    }
}

/// Keeps the document centred when it is smaller than the visible area.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView else { return r }
        if doc.frame.width < r.width { r.origin.x = (doc.frame.width - r.width) / 2 }
        if doc.frame.height < r.height { r.origin.y = (doc.frame.height - r.height) / 2 }
        return r
    }
}

/// A small confirmation banner (e.g. "Text copied").
final class BannerView: NSView {
    var text = ""
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let ts = textSize(text, font: Fluent.body)
        let r = NSRect(x: bounds.midX - ts.width / 2 - 20, y: 0, width: ts.width + 40, height: bounds.height).insetBy(dx: 0.5, dy: 0.5)
        let p = NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8)
        NSColor(hex: 0xF4F4F4).setFill(); p.fill()
        NSColor(white: 0, alpha: 0.1).setStroke(); p.stroke()
        drawText(text, in: r, font: Fluent.body, color: Fluent.textPrimary, alignment: .center)
    }
}
