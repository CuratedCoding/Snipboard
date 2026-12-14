import AppKit
import ScreenCaptureKit

/// A frozen picture of one display, taken at the display's native pixel size.
struct DisplayShot {
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let image: CGImage          // native pixels (Retina: 2x the point size)
    var scale: CGFloat { CGFloat(image.width) / screen.frame.width }

    /// Crops a rect given in this screen's local, top-left-origin point coordinates.
    func crop(localRect r: NSRect) -> CGImage? {
        let px = CGRect(x: (r.minX * scale).rounded(), y: (r.minY * scale).rounded(),
                        width: (r.width * scale).rounded(), height: (r.height * scale).rounded())
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard px.width >= 1, px.height >= 1 else { return nil }
        return image.cropping(to: px)
    }
}

/// An on-screen window that can be picked in Window mode.
struct PickableWindow {
    let id: CGWindowID
    let frame: NSRect           // global AppKit coordinates (bottom-left origin)
    let title: String
    let app: String
}

enum CaptureError: Error { case noPermission, noDisplay, failed(String) }

enum ScreenCaptureService {
    static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    /// Captures every display at native resolution with this app's own windows excluded,
    /// so toolbars and overlays never appear in screenshots.
    static func captureAllDisplays() async throws -> [DisplayShot] {
        guard Permissions.hasScreenRecording else { throw CaptureError.noPermission }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownApps = content.applications.filter { $0.processID == ownPID }
        var shots: [DisplayShot] = []
        for screen in NSScreen.screens {
            let id = displayID(of: screen)
            guard let display = content.displays.first(where: { $0.displayID == id }) else { continue }
            let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            let config = SCStreamConfiguration()
            let scale = screen.backingScaleFactor
            config.width = Int(CGFloat(display.width) * scale)
            config.height = Int(CGFloat(display.height) * scale)
            config.showsCursor = false
            config.captureResolution = .best
            config.colorSpaceName = CGColorSpace.sRGB
            config.pixelFormat = kCVPixelFormatType_32BGRA
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            shots.append(DisplayShot(screen: screen, displayID: id, image: image))
        }
        if shots.isEmpty { throw CaptureError.noDisplay }
        return shots
    }

    /// Windows that can be selected in Window mode, front to back (CGWindowList order).
    static func pickableWindows() -> [PickableWindow] {
        let ownPID = Int(ProcessInfo.processInfo.processIdentifier)
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        var out: [PickableWindow] = []
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? Int) != ownPID,
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let wd = b["Width"], let ht = b["Height"],
                  wd > 40, ht > 40 else { continue }
            if let alpha = w[kCGWindowAlpha as String] as? CGFloat, alpha < 0.05 { continue }
            // Convert from the top-left global space of CGWindowList to AppKit's bottom-left space.
            let frame = NSRect(x: x, y: mainHeight - y - ht, width: wd, height: ht)
            out.append(PickableWindow(id: id, frame: frame,
                                      title: w[kCGWindowName as String] as? String ?? "",
                                      app: w[kCGWindowOwnerName as String] as? String ?? ""))
        }
        return out
    }

    /// Current frame of one window in global AppKit coordinates, or nil if it is gone.
    static func frame(ofWindow id: CGWindowID) -> NSRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]],
              let w = list.first, let b = w[kCGWindowBounds as String] as? [String: CGFloat],
              let x = b["X"], let y = b["Y"], let wd = b["Width"], let ht = b["Height"] else { return nil }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: x, y: mainHeight - y - ht, width: wd, height: ht)
    }

    /// Captures a single window on its own (no overlapping windows), with its rounded corners
    /// transparent, at native resolution.
    static func captureWindow(_ windowID: CGWindowID) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let w = content.windows.first(where: { $0.windowID == windowID }) else { throw CaptureError.failed("window gone") }
        let filter = SCContentFilter(desktopIndependentWindow: w)
        let config = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        config.width = Int(w.frame.width * scale)
        config.height = Int(w.frame.height * scale)
        config.showsCursor = false
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = true
        config.colorSpaceName = CGColorSpace.sRGB
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
