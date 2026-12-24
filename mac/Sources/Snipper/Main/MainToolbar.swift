import AppKit

enum ToolbarMode { case landing, editor, video }

/// The main window's top tool row.
final class MainToolbar: FluentView {
    weak var root: MainRootView?
    var mode: ToolbarMode = .landing { didSet { refresh(); layoutButtons() } }
    var compact = false
    var bottomRowFrame: NSRect = .zero

    // Left tools
    let newButton = FluentButton(style: .standard, glyph: .add, title: "New")
    let modeToggle = CaptureModeToggle()
    let snipModeButton = FluentButton(style: .subtle, glyph: .rectSnip, tooltip: "Snipping area")
    let delayButton = FluentButton(style: .subtle, glyph: .timerOff, tooltip: "Delay snip")
    let leftSeparator = FluentSeparator()
    let textExtractorButton = FluentButton(style: .subtle, glyph: .ocr)
    let clipboardButton = FluentButton(style: .subtle, glyph: .clipboard)

    // Middle (editor) tools
    let penButton = FluentButton(style: .subtle, glyph: .pen, tooltip: "Ballpoint pen (Ctrl + B)")
    let highlighterButton = FluentButton(style: .subtle, glyph: .highlighter, tooltip: "Highlighter (Ctrl + H)")
    let eraserButton = FluentButton(style: .subtle, glyph: .eraser, tooltip: "Eraser (Ctrl + E)")
    let shapesButton = FluentButton(style: .subtle, glyph: .shapes, tooltip: "Shapes")
    let textButton = FluentButton(style: .subtle, glyph: .text, tooltip: "Add text")
    let midSep1 = FluentSeparator()
    let cropButton = FluentButton(style: .subtle, glyph: .crop, tooltip: "Image crop")
    let ocrButton = FluentButton(style: .subtle, glyph: .textActions, tooltip: "Scan text")
    let midSep2 = FluentSeparator()
    let undoButton = FluentButton(style: .subtle, glyph: .undo, tooltip: "Undo (Ctrl + Z)")
    let redoButton = FluentButton(style: .subtle, glyph: .redo, tooltip: "Redo (Ctrl + Y)")

    // Right tools
    let saveButton = FluentButton(style: .subtle, glyph: .save, tooltip: "Save as (Ctrl + S)")
    let copyButton = FluentButton(style: .subtle, glyph: .copy, tooltip: "Copy (Ctrl + C)")
    let shareButton = FluentButton(style: .subtle, glyph: .share, tooltip: "Share")
    let rightSep = FluentSeparator()
    let moreButton = FluentButton(style: .subtle, glyph: .more, tooltip: "See more")

    // Crop mode tools (CropToolsCommandBar)
    let applyButton = FluentButton(style: .accent, glyph: .check, title: "Apply", tooltip: "Apply (Enter)")
    let cancelCropButton = FluentButton(style: .standard, glyph: .cancel, title: "Cancel", tooltip: "Cancel (Esc)")

    private var middleTools: [NSView] { [penButton, highlighterButton, eraserButton, shapesButton, textButton, midSep1, cropButton, ocrButton, midSep2, undoButton, redoButton] }
    private var rightTools: [NSView] { [saveButton, copyButton, shareButton, rightSep] }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let all: [NSView] = [newButton, modeToggle, snipModeButton, delayButton, leftSeparator, textExtractorButton, clipboardButton] + middleTools + rightTools + [moreButton, applyButton, cancelCropButton]
        all.forEach(addSubview)
        snipModeButton.showsChevron = true
        delayButton.showsChevron = true
        newButton.action = { CaptureCoordinator.shared.startFromMainWindow() }
        modeToggle.onChange = { kind in AppSettings.shared.captureKind = kind }
        snipModeButton.action = { [weak self] in self?.showSnipModeMenu() }
        delayButton.action = { [weak self] in self?.showDelayMenu() }
        textExtractorButton.action = { TextExtractorController.shared.begin() }
        clipboardButton.action = { [weak self] in self?.root?.controller?.toggleClipboard() }
        moreButton.action = { [weak self] in self?.showMoreMenu() }

        penButton.action = { [weak self] in self?.editor?.selectTool(.pen) }
        highlighterButton.action = { [weak self] in self?.editor?.selectTool(.highlighter) }
        eraserButton.action = { [weak self] in self?.editor?.selectTool(.eraser) }
        shapesButton.action = { [weak self] in self?.editor?.selectTool(.shape) }
        textButton.action = { [weak self] in self?.editor?.selectTool(.text) }
        cropButton.action = { [weak self] in self?.editor?.beginCrop() }
        ocrButton.action = { [weak self] in self?.editor?.toggleTextActions() }
        undoButton.action = { [weak self] in self?.editor?.undo() }
        redoButton.action = { [weak self] in self?.editor?.redo() }
        saveButton.action = { [weak self] in self?.editor?.saveAs() }
        copyButton.action = { [weak self] in self?.editor?.copyToClipboard(showConfirmation: true) }
        shareButton.action = { [weak self] in self?.editor?.share(from: self?.shareButton) }
        applyButton.action = { [weak self] in self?.editor?.applyCrop() }
        cancelCropButton.action = { [weak self] in self?.editor?.cancelCrop() }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var editor: EditorView? { root?.editor }

    func refresh() {
        let s = AppSettings.shared
        let record = s.captureKind == .record
        modeToggle.kind = s.captureKind
        snipModeButton.glyph = record ? .rectSnip : s.snipMode.glyph
        snipModeButton.isEnabled = true  // picture 3: only the delay is greyed in record mode
        snipModeButton.tooltipText = record ? "Recording area" : "Snipping area"
        delayButton.glyph = delayGlyph(record ? 0 : s.snipDelay)
        delayButton.isEnabled = !record
        let canCapture = Permissions.hasScreenRecording
        newButton.isEnabled = canCapture
        textExtractorButton.isEnabled = canCapture
        newButton.tooltipText = !canCapture ? Permissions.needs(.screenRecording) : record ? "New recording (Ctrl + N)" : "New screenshot (Ctrl + N)"
        textExtractorButton.tooltipText = canCapture ? "Text extractor (\(s.shortcut(for: .textExtractor).display))" : Permissions.needs(.screenRecording)
        clipboardButton.tooltipText = "Clipboard history (\(s.shortcut(for: .clipboard).display))"
        if case .clipboard = root?.page { clipboardButton.isToggled = true } else { clipboardButton.isToggled = false }
        if let ed = editor {
            penButton.isToggled = ed.tool == .pen
            highlighterButton.isToggled = ed.tool == .highlighter
            eraserButton.isToggled = ed.tool == .eraser
            shapesButton.isToggled = ed.tool == .shape
            textButton.isToggled = ed.tool == .text
            ocrButton.isToggled = ed.textActionsVisible
            undoButton.isEnabled = ed.canUndo
            redoButton.isEnabled = ed.canRedo
        }
        needsDisplay = true
        subviews.forEach { $0.needsDisplay = true }
    }

    func layoutButtons() {
        let h = Fluent.buttonHeight
        let y = round((bounds.height - h) / 2)
        let cropping = editor?.isCropping ?? false
        let editorMode = mode == .editor

        // Left tools
        var x = Fluent.leftToolsPadding
        let showNewText = !(editorMode && bounds.width < 986) // ExpandEditTextHiddenState / CompactEditTextHiddenState
        newButton.title = showNewText ? "New" : nil
        let nw = min(Fluent.newButtonMaxWidth, newButton.intrinsicWidth + 2)
        newButton.frame = NSRect(x: x, y: y, width: showNewText ? nw : 40, height: h)
        x += newButton.frame.width + Fluent.newButtonMarginRight
        modeToggle.frame = NSRect(x: x, y: y, width: modeToggle.segmentWidth * 2, height: h)
        x += modeToggle.frame.width + Fluent.modeToggleMarginRight
        snipModeButton.frame = NSRect(x: x, y: y, width: 52, height: h)
        x += 52 + 4
        delayButton.frame = NSRect(x: x, y: y, width: 52, height: h)
        x += 52
        leftSeparator.frame = NSRect(x: x + Fluent.separatorMargin, y: y, width: 1, height: h)
        x += 1 + Fluent.separatorMargin * 2
        textExtractorButton.frame = NSRect(x: x + 4, y: y, width: 36, height: h)
        x += 4 + 36 + 4
        // Clipboard history, right after Text Extractor; hidden while clipboard history is off.
        clipboardButton.isHidden = !ClipboardFeature.shared.isOn
        if !clipboardButton.isHidden {
            clipboardButton.frame = NSRect(x: x, y: y, width: 36, height: h)
            x += 36 + 4
        }
        let leftEnd = x

        // Right tools
        var rx = bounds.width - 24
        moreButton.frame = NSRect(x: rx - 40, y: y, width: 40, height: h)
        rx -= 40
        if editorMode {
            rightSep.frame = NSRect(x: rx - 9, y: y, width: 1, height: h); rx -= 9
            for b in [shareButton, copyButton, saveButton] { b.frame = NSRect(x: rx - 40, y: y, width: 40, height: h); rx -= 40 }
        }
        rightTools.forEach { $0.isHidden = !editorMode || cropping }

        // Middle tools: centred in the row when expanded, in a bottom row when compact.
        let midW: CGFloat = 40 * 9 + 9 * 2
        let useBottom = compact && editorMode
        let host: NSView = useBottom ? (root?.bottomBar ?? self) : self
        let midRow: NSRect = useBottom ? host.bounds : NSRect(x: leftEnd, y: 0, width: max(0, rx - leftEnd), height: bounds.height)
        var mx = round(midRow.midX - midW / 2)
        if !useBottom { mx = max(mx, leftEnd + 8) }
        let my = round(midRow.midY - h / 2)
        for v in middleTools {
            if v.superview !== host { v.removeFromSuperview(); host.addSubview(v) }
            let isSep = v is FluentSeparator
            v.frame = NSRect(x: isSep ? mx + 4 : mx, y: my, width: isSep ? 1 : 40, height: h)
            mx += isSep ? 9 : 40
            v.isHidden = !editorMode || cropping
        }

        // Crop state replaces everything with Apply / Cancel in the centre.
        let cropVisible = editorMode && cropping
        [newButton, modeToggle, snipModeButton, delayButton, leftSeparator, textExtractorButton, moreButton].forEach { $0.isHidden = cropVisible }
        if cropVisible { clipboardButton.isHidden = true }
        applyButton.isHidden = !cropVisible
        cancelCropButton.isHidden = !cropVisible
        if cropVisible {
            applyButton.frame = NSRect(x: round(bounds.midX - 92), y: y, width: 88, height: h)
            cancelCropButton.frame = NSRect(x: round(bounds.midX + 4), y: y, width: 88, height: h)
        }
    }

    override func layout() { super.layout(); layoutButtons() }

    // MARK: Menus

    func showSnipModeMenu() {
        let cur = AppSettings.shared.snipMode
        let items = SnipMode.allCases.map { m in
            FluentMenuItem(glyph: m.glyph, title: m.title, selected: m == cur) {
                AppSettings.shared.snipMode = m
            }
        }
        FluentMenu.show(items, below: snipModeButton, offsetX: -2)
    }

    func showDelayMenu() {
        let cur = AppSettings.shared.snipDelay
        let items = snipDelays.map { d in
            FluentMenuItem(glyph: delayGlyph(d), title: delayTitle(d), selected: d == cur) {
                AppSettings.shared.snipDelay = d
            }
        }
        FluentMenu.show(items, below: delayButton, offsetX: -2)
    }

    func showMoreMenu() {
        var items: [FluentMenuItem] = []
        if mode == .editor {
            items.append(FluentMenuItem(glyph: .zoom, title: "Zoom in", shortcut: "Ctrl + Plus") { [weak self] in self?.editor?.zoom(by: 1.25) })
            items.append(FluentMenuItem(glyph: .zoom, title: "Zoom out", shortcut: "Ctrl + Minus") { [weak self] in self?.editor?.zoom(by: 0.8) })
            items.append(FluentMenuItem(glyph: nil, title: "100%", shortcut: "Ctrl + 0") { [weak self] in self?.editor?.zoomActual() })
            items.append(FluentMenuItem(glyph: nil, title: "Fit to window", shortcut: "Ctrl + 1") { [weak self] in self?.editor?.zoomFit() })
            items.append(.separator)
        }
        items.append(FluentMenuItem(glyph: .folderOpen, title: "Open file", shortcut: "Ctrl+O") { [weak self] in self?.openFile() })
        if mode == .editor {
            items.append(FluentMenuItem(glyph: .pictures, title: "Open screenshots folder") {
                let f = AppSettings.shared.screenshotsFolder
                try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
                NSWorkspace.shared.open(f)
            })
            items.append(FluentMenuItem(glyph: .print, title: "Print", shortcut: "Ctrl+P") { [weak self] in self?.editor?.printImage() })
        }
        items.append(FluentMenuItem(glyph: .settings, title: "Settings") { [weak self] in self?.root?.controller?.showSettings() })
        // Only while something SnipBoard uses isn't allowed.
        if !Permissions.missing.isEmpty {
            items.append(FluentMenuItem(glyph: nil, title: "Permissions…") { [weak self] in
                self?.root?.controller?.showSettings()
                self?.root?.settings.scrollToPermissions()
            })
        }
        FluentMenu.show(items, below: moreButton, alignLeft: false, offsetX: 6)
    }

    func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .gif, .bmp, .tiff, .heic]
        // Start where snips are saved (Settings > Screenshots folder), when that folder exists.
        let folder = AppSettings.shared.screenshotsFolder
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue { panel.directoryURL = folder }
        guard panel.runModal() == .OK, let url = panel.url,
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        let scale = window?.backingScaleFactor ?? 2
        root?.controller?.showEditor(image: img, scale: scale)
    }
}
