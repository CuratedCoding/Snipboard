import AppKit

/// "Hold ⌘Q to quit SnipBoard": appears once ⌘Q has been held longer than a normal tap and stays up while the key
/// is held. A thin bar fills as the hold nears the quit point. If the key is let go it disappears (the app stays
/// running); if the hold completes the app quits and the popup disappears with it, which is the confirmation.
final class QuitHoldHUD: NSPanel {
    private static var current: QuitHoldHUD?

    /// `fillSeconds` is how long the bar takes to fill (the time left until the app quits).
    static func show(fillSeconds: TimeInterval) {
        dismiss()
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.screens.first ?? NSScreen.main
        guard let screen else { return }
        let size = NSSize(width: 320, height: 76)
        let f = screen.frame
        let hud = QuitHoldHUD(contentRect: NSRect(x: round(f.midX - size.width / 2), y: round(f.midY - size.height / 2 + f.height * 0.12),
                                                  width: size.width, height: size.height),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        hud.isOpaque = false
        hud.backgroundColor = .clear
        hud.hasShadow = true
        hud.ignoresMouseEvents = true
        hud.sharingType = .none
        hud.hidesOnDeactivate = false
        hud.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let v = HUDView(frame: NSRect(origin: .zero, size: size), fillSeconds: fillSeconds)
        hud.contentView = v
        hud.alphaValue = 0
        hud.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; hud.animator().alphaValue = 1 }
        current = hud
    }

    /// The hold is complete: the popup now says to let go, and the app quits on release.
    static func setArmed() {
        guard let v = current?.contentView as? HUDView else { return }
        v.armed = true
        v.needsDisplay = true
    }

    static func dismiss() {
        guard let hud = current else { return }
        current = nil
        (hud.contentView as? HUDView)?.stop()
        hud.orderOut(nil)
    }

    private final class HUDView: NSView {
        override var isFlipped: Bool { true }
        private let fillSeconds: TimeInterval
        var armed = false
        private let start = Date()
        private var timer: Timer?

        init(frame: NSRect, fillSeconds: TimeInterval) {
            self.fillSeconds = max(0.1, fillSeconds)
            super.init(frame: frame)
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.needsDisplay = true }
        }
        required init?(coder: NSCoder) { fatalError() }
        func stop() { timer?.invalidate(); timer = nil }

        override func draw(_ dirtyRect: NSRect) {
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
            NSColor(white: 0.1, alpha: 0.86).setFill(); p.fill()
            NSColor(white: 1, alpha: 0.12).setStroke(); p.stroke()
            drawText(armed ? "Release \u{2318}Q to quit \(AppInfo.name)" : "Hold \u{2318}Q to quit \(AppInfo.name)", in: NSRect(x: 0, y: 16, width: bounds.width, height: 24),
                     font: Fluent.font(16, .semibold), color: .white, alignment: .center)
            let track = NSRect(x: 28, y: 54, width: bounds.width - 56, height: 4)
            NSColor(white: 1, alpha: 0.2).setFill()
            NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
            let fraction = CGFloat(min(1, Date().timeIntervalSince(start) / fillSeconds))
            if fraction > 0 {
                NSColor.white.setFill()
                NSBezierPath(roundedRect: NSRect(x: track.minX, y: track.minY, width: track.width * fraction, height: track.height), xRadius: 2, yRadius: 2).fill()
            }
        }
    }
}
