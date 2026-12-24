import AppKit

/// "Quit SnipBoard?", asked by Quit in the Dock's right-click menu and in the menu bar icon's menu. Never after a full
/// ⌘Q hold (the hold is the answer) and never when macOS logs out, restarts or shuts down.
/// Its own small window rather than a standard alert, so the icon, words and buttons can sit in the middle.
enum QuitQuestion {
    private(set) static var isAsking = false
    /// Tests only: answers instead of showing the question.
    static var testAnswer: Bool?

    static func ask() -> Bool {
        if let testAnswer { return testAnswer }
        guard !isAsking else { return false }
        isAsking = true
        defer { isAsking = false }
        NSApp.activate(ignoringOtherApps: true)
        let q = make()
        q.panel.center()
        q.panel.makeKeyAndOrderFront(nil)
        let answer = NSApp.runModal(for: q.panel)
        q.panel.orderOut(nil)
        return answer == .OK
    }

    static func make() -> Question { Question() }

    final class Question: NSObject {
        let panel: NSPanel
        /// As shown, left to right.
        private(set) var buttons: [NSButton] = []

        override init() {
            panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 260), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            super.init()
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(b)?.isHidden = true }
            panel.isMovableByWindowBackground = true
            panel.isReleasedWhenClosed = false
            panel.level = .floating
            panel.title = "Quit \(AppInfo.name)?"

            let icon = NSImageView(image: NSApp.applicationIconImage ?? NSImage())
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 64).isActive = true
            let title = NSTextField(labelWithString: "Quit \(AppInfo.name)?")
            title.font = .boldSystemFont(ofSize: 15)
            title.alignment = .center
            let words = NSTextField(labelWithAttributedString: QuitQuestion.text())
            words.alignment = .center

            let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
            cancel.keyEquivalent = "\u{1b}"
            let quit = NSButton(title: "Quit", target: self, action: #selector(quit(_:)))
            quit.keyEquivalent = "\r"
            buttons = [cancel, quit]
            for b in buttons { b.controlSize = .large; b.bezelStyle = .push }
            let row = NSStackView(views: buttons)
            row.distribution = .fillEqually
            row.spacing = 10

            let column = NSStackView(views: [icon, title, words, row])
            column.orientation = .vertical
            column.alignment = .centerX
            column.spacing = 12
            column.setCustomSpacing(14, after: icon)
            column.setCustomSpacing(20, after: words)
            column.edgeInsets = NSEdgeInsets(top: 24, left: 20, bottom: 20, right: 20)
            column.translatesAutoresizingMaskIntoConstraints = false
            let content = Back()
            content.addSubview(column)
            NSLayoutConstraint.activate([
                column.leadingAnchor.constraint(equalTo: content.leadingAnchor), column.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                column.topAnchor.constraint(equalTo: content.topAnchor), column.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                content.widthAnchor.constraint(equalToConstant: 280),
                row.widthAnchor.constraint(equalTo: column.widthAnchor, constant: -40),
            ])
            panel.contentView = content
            panel.setContentSize(content.fittingSize)
            panel.initialFirstResponder = quit
        }

        @objc private func quit(_ sender: Any?) { NSApp.stopModal(withCode: .OK) }
        @objc private func cancel(_ sender: Any?) { NSApp.stopModal(withCode: .cancel) }
    }

    /// The window's own colour, drawn by the view so it follows light and dark everywhere the question is shown.
    private final class Back: NSView {
        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() { layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor }
    }

    /// Three centred lines, with only "Shortcuts" and "history" in bold.
    static func text() -> NSAttributedString {
        let size = NSFont.systemFontSize
        let plain = NSFont.systemFont(ofSize: size), bold = NSFont.boldSystemFont(ofSize: size)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        p.alignment = .center
        let t = NSMutableAttributedString()
        for (s, f) in [("While closed no\n", plain), ("Shortcuts", bold), (" will be available\nand no clipboard ", plain),
                       ("history", bold), (" will be stored", plain)] {
            t.append(NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: NSColor.labelColor, .paragraphStyle: p]))
        }
        return t
    }
}
