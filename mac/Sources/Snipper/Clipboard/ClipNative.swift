import AppKit
import ImagePlayground

/// Apple features reachable from the clipboard's top row, using only documented system interfaces:
/// - Emoji & Symbols: macOS's Character Viewer (inserts into the text field that has focus).
/// - Image Playground: the system Image Playground sheet (macOS 15.1+, when Apple Intelligence supports it here).
///   A created image is copied, so it lands in clipboard history and on the clipboard.
/// - Writing Tools (what the plan calls "Write with Siri"): Apple's Writing Tools on text in a SnipBoard window
///   (macOS 15.2+). AppKit has no interface for driving Siri or another app's text, so it works on a copy of the
///   text here, which can then be copied or pasted back.
enum ClipNative {
    // MARK: Emoji & Symbols

    /// Opens Apple's Emoji & Symbols picker for the app being pasted into, so a chosen emoji goes into its text.
    /// (A picker built into the clipboard panel, like Windows, is planned once reference screenshots are in.)
    static func showEmojiAndSymbols(returningTo app: NSRunningApplication?) {
        guard let app, !app.isTerminated else { NSApp.orderFrontCharacterPalette(nil); return }
        app.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            // Control-⌘-Space is the standard Edit › Emoji & Symbols shortcut; sent to the app, its own menu opens
            // the picker for its focused text field. Without Accessibility permission, ask macOS directly.
            if ClipPaster.canPostKeystrokes, let src = CGEventSource(stateID: .combinedSessionState),
               let down = CGEvent(keyboardEventSource: src, virtualKey: 49, keyDown: true),
               let up = CGEvent(keyboardEventSource: src, virtualKey: 49, keyDown: false) {
                down.flags = [.maskCommand, .maskControl]
                up.flags = [.maskCommand, .maskControl]
                down.postToPid(app.processIdentifier)
                up.postToPid(app.processIdentifier)
            } else {
                NSApp.orderFrontCharacterPalette(nil)
            }
        }
    }

    // MARK: Image Playground

    static var imagePlaygroundAvailable: Bool {
        if #available(macOS 15.1, *) { return ImagePlaygroundViewController.isAvailable }
        return false
    }

    private static var playgroundWindow: NSWindow?
    private static var playgroundDelegate: AnyObject?

    /// Opens Image Playground (optionally seeded with text). `done` gets the created image's file, or nil.
    static func showImagePlayground(idea: String?, done: @escaping (URL?) -> Void) {
        guard #available(macOS 15.1, *), ImagePlaygroundViewController.isAvailable else {
            unavailable("Image Playground isn't available on this Mac",
                        "It needs macOS 15.1 or later on a Mac that supports Apple Intelligence, with Apple Intelligence turned on.")
            done(nil)
            return
        }
        let vc = ImagePlaygroundViewController()
        if let idea, !idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            vc.concepts = [.extracted(from: String(idea.prefix(1000)), title: nil)]
        }
        let host = PlaygroundHost { url in
            playgroundWindow?.orderOut(nil)
            playgroundWindow = nil
            playgroundDelegate = nil
            if let url, let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                OutputService.copy(image: img)   // on the clipboard and in history
            }
            done(url)
        }
        vc.delegate = host
        playgroundDelegate = host
        let win = NSWindow(contentViewController: vc)
        win.title = "Image Playground"
        win.isReleasedWhenClosed = false
        win.center()
        playgroundWindow = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    @available(macOS 15.1, *)
    private final class PlaygroundHost: NSObject, ImagePlaygroundViewController.Delegate {
        let finish: (URL?) -> Void
        init(_ finish: @escaping (URL?) -> Void) { self.finish = finish }
        func imagePlaygroundViewController(_ c: ImagePlaygroundViewController, didCreateImageAt imageURL: URL) { finish(imageURL) }
        func imagePlaygroundViewControllerDidCancel(_ c: ImagePlaygroundViewController) { finish(nil) }
    }

    // MARK: Writing Tools

    static var writingToolsAvailable: Bool {
        if #available(macOS 15.2, *) { return NSWritingToolsCoordinator.isWritingToolsAvailable }
        return false
    }

    private static var writer: WritingToolsWindowController?

    static func showWritingTools(text: String?, pasteTarget: NSRunningApplication?) {
        let c = writer ?? WritingToolsWindowController()
        writer = c
        c.open(text: text ?? "", pasteTarget: pasteTarget)
    }

    private static func unavailable(_ title: String, _ detail: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = detail
        a.runModal()
    }
}

/// A small text window where Apple's Writing Tools can rewrite, proofread or summarise text. The result can be
/// copied (it then appears in clipboard history) or pasted into the app you were using.
final class WritingToolsWindowController: NSWindowController, NSWindowDelegate {
    private let textView = NSTextView()
    private let note = NSTextField(labelWithString: "")
    private var pasteTarget: NSRunningApplication?

    init() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 360), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                           backing: .buffered, defer: false)
        win.title = "Writing Tools — \(AppInfo.name)"
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 380, height: 240)
        super.init(window: win)
        win.delegate = self

        let root = NSView()
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = NSFont.systemFont(ofSize: 14)
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        if #available(macOS 15.0, *) { textView.writingToolsBehavior = .complete }
        scroll.documentView = textView
        root.addSubview(scroll)

        note.textColor = .secondaryLabelColor
        note.font = NSFont.systemFont(ofSize: 11.5)
        note.lineBreakMode = .byTruncatingTail
        note.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(note)

        let tools = NSButton(title: "Writing Tools", target: self, action: #selector(showTools))
        let copy = NSButton(title: "Copy", target: self, action: #selector(copyText))
        let paste = NSButton(title: "Paste", target: self, action: #selector(pasteText))
        paste.keyEquivalent = "\r"
        paste.keyEquivalentModifierMask = .command
        let bar = NSStackView(views: [note, NSView(), tools, copy, paste])
        bar.orientation = .horizontal
        bar.spacing = 8
        bar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(bar)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -10),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
        ])
        win.contentView = root
    }
    required init?(coder: NSCoder) { fatalError() }

    func open(text: String, pasteTarget: NSRunningApplication?) {
        self.pasteTarget = pasteTarget
        textView.string = text
        note.stringValue = ClipNative.writingToolsAvailable ? "Select text, then choose Writing Tools."
            : "Writing Tools isn't available on this Mac (needs Apple Intelligence)."
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeFirstResponder(textView)
        textView.selectAll(nil)
        if !text.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.showTools() } }
    }

    @objc private func showTools() {
        guard ClipNative.writingToolsAvailable else { NSSound.beep(); return }
        window?.makeFirstResponder(textView)
        if textView.selectedRange().length == 0 { textView.selectAll(nil) }
        if #available(macOS 15.2, *) { textView.showWritingTools(nil) }
    }

    @objc private func copyText() {
        let s = textView.string
        guard !s.isEmpty else { NSSound.beep(); return }
        OutputService.copy(text: s)
        ToastWindow.showText("Copied", detail: "The text is on the clipboard and in clipboard history.")
    }

    @objc private func pasteText() {
        let s = textView.string
        guard !s.isEmpty else { NSSound.beep(); return }
        OutputService.copy(text: s)
        let target = pasteTarget ?? ClipboardFeature.shared.lastExternalApp
        window?.orderOut(nil)
        guard let item = ClipStore.shared.items.first(where: { ClipStore.shared.plainText(of: $0) == s }) else { return }
        ClipPaster.paste([item], plainText: false, into: target, activate: true)
    }
}
