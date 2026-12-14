import AppKit

/// A thin strip along one edge or corner of the floating clipboard. It shows the resize pointer when the mouse is
/// over it (also while another app has the keyboard) and stretches the panel when dragged.
final class ClipResizeHandle: NSView {
    struct Edges: OptionSet, Hashable {
        let rawValue: Int
        static let left = Edges(rawValue: 1), right = Edges(rawValue: 2), top = Edges(rawValue: 4), bottom = Edges(rawValue: 8)
        /// The four sides and four corners.
        static let all: [Edges] = [.left, .right, .top, .bottom, [.top, .left], [.top, .right], [.bottom, .left], [.bottom, .right]]
    }

    /// How far in from the edge the resize area reaches.
    static let band: CGFloat = 5

    let edges: Edges
    private var tracking: NSTrackingArea?

    init(edges: Edges) {
        self.edges = edges
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var cursor: NSCursor {
        if #available(macOS 15.0, *) {
            let pos: NSCursor.FrameResizePosition
            switch edges {
            case [.top, .left]: pos = .topLeft
            case [.top, .right]: pos = .topRight
            case [.bottom, .left]: pos = .bottomLeft
            case [.bottom, .right]: pos = .bottomRight
            case .left: pos = .left
            case .right: pos = .right
            case .top: pos = .top
            default: pos = .bottom
            }
            return NSCursor.frameResize(position: pos, directions: .all)
        }
        return edges.contains(.left) || edges.contains(.right) ? .resizeLeftRight : .resizeUpDown
    }

    // Cursor rects only work in the key window; the tracking area also covers the usual case where the panel shows
    // without taking the keyboard.
    override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { cursor.set() }
    override func mouseMoved(with event: NSEvent) { cursor.set() }
    override func cursorUpdate(with event: NSEvent) { cursor.set() }
    override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }

    override func mouseDown(with event: NSEvent) {
        guard let w = window else { return }
        let start = NSEvent.mouseLocation
        let f0 = w.frame
        let minS = w.minSize
        let maxS = NSSize(width: min(w.maxSize.width, w.screen?.visibleFrame.width ?? .greatestFiniteMagnitude),
                          height: min(w.maxSize.height, w.screen?.visibleFrame.height ?? .greatestFiniteMagnitude))
        let c = cursor
        while let ev = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let m = NSEvent.mouseLocation
            let dx = m.x - start.x, dy = m.y - start.y
            var f = f0
            if edges.contains(.right) { f.size.width = f0.width + dx }
            if edges.contains(.left) { f.size.width = f0.width - dx }
            if edges.contains(.top) { f.size.height = f0.height + dy }
            if edges.contains(.bottom) { f.size.height = f0.height - dy }
            f.size.width = min(max(f.width, minS.width), maxS.width)
            f.size.height = min(max(f.height, minS.height), maxS.height)
            // The opposite edge stays put.
            if edges.contains(.left) { f.origin.x = f0.maxX - f.width }
            if edges.contains(.bottom) { f.origin.y = f0.maxY - f.height }
            w.setFrame(f, display: true)
            c.set()
            if ev.type == .leftMouseUp { break }
        }
        // Same as the end of a system live resize (the stretch is remembered).
        w.delegate?.windowDidEndLiveResize?(Notification(name: NSWindow.didEndLiveResizeNotification, object: w))
        if !bounds.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil)) { NSCursor.arrow.set() }
    }
}
