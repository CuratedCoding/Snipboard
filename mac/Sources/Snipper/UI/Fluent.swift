import AppKit

/// Design tokens for the Windows 11 look this app reproduces.
enum Fluent {
    // MARK: Main window
    static let windowSize = NSSize(width: 518, height: 229)
    static let editorMinSize = NSSize(width: 660, height: 420)
    static let titleBarHeight: CGFloat = 32
    static let toolbarRowHeight: CGFloat = 46          // title bar bottom (32) to canvas border (78)
    static let captionButtonWidth: CGFloat = 46
    static let leftToolsPadding: CGFloat = 16
    static let newButtonMaxWidth: CGFloat = 104
    static let newButtonMarginRight: CGFloat = 16
    static let modeToggleMarginRight: CGFloat = 12
    static let separatorHeight: CGFloat = 24
    static let separatorMargin: CGFloat = 4
    static let buttonHeight: CGFloat = 32
    static let expandedWindowMinWidth: CGFloat = 896
    static let tipFontSize: CGFloat = 14
    static let tipMarginBottom: CGFloat = 30
    static let tipMaxWidth: CGFloat = 840
    static let tipPadding: CGFloat = 20
    static let controlCornerRadius: CGFloat = 4
    static let overlayCornerRadius: CGFloat = 8

    // MARK: Floating capture toolbar
    static let overlayToolbarHeight: CGFloat = 48
    static let overlayToolbarTopMargin: CGFloat = 8
    static let overlayToolbarHideOffset: CGFloat = -72
    static let overlayToolbarHideDuration = 0.167
    static let flashPeakOpacity: CGFloat = 0.4
    static let flashDuration = 0.3
    static let flashOutlineWidth: CGFloat = 4
    static let smokeOpacity: CGFloat = 0.3

    // MARK: Text Extractor (PowerToys OverlayPage.xaml)
    static let extractorMaskOpacity: CGFloat = 0.4
    static let extractorBorderWidth: CGFloat = 2
    static let extractorToolbarMargin: CGFloat = 12
    static let extractorClickThreshold: CGFloat = 3
    static let extractorUpscale: CGFloat = 1.5

    // MARK: Colours (light theme)
    static let windowBackground = NSColor(hex: 0xF3F3F3)
    static let canvasBackground = NSColor(hex: 0xF9F9F9)
    static let dividerStroke = NSColor(hex: 0xE1E1E1)
    static let accent = NSColor(hex: 0x0067BF)   // Windows 11 accent blue
    static let accentHover = NSColor(hex: 0x1975C8)  // estimated: accent lightened ~10%
    static let textPrimary = NSColor(hex: 0x1A1A1A)
    static let textSecondary = NSColor(hex: 0x5D5D5D)
    static let textDisabled = NSColor(hex: 0xA0A0A0)
    static let controlFill = NSColor(hex: 0xFBFBFB)
    static let controlFillHover = NSColor(hex: 0xF6F6F6)
    static let controlFillPressed = NSColor(hex: 0xF5F5F5)
    static let controlStroke = NSColor(hex: 0xE5E5E5)
    static let controlStrokeBottom = NSColor(hex: 0xCCCCCC)
    static let subtleHover = NSColor(white: 0, alpha: 0.037)
    static let subtlePressed = NSColor(white: 0, alpha: 0.024)
    static let segmentTrack = NSColor(hex: 0xEDEDED)
    static let cardBackground = NSColor(hex: 0xFBFBFB)
    static let cardStroke = NSColor(hex: 0xE5E5E5)
    static let cardExpandedBackground = NSColor(hex: 0xF6F6F6)
    static let flyoutBackground = NSColor(hex: 0xF9F9F9)
    static let flyoutStroke = NSColor(white: 0, alpha: 0.10)
    static let tooltipBackground = NSColor(hex: 0xF9F9F9)
    static let toggleOffStroke = NSColor(hex: 0x8A8A8A)
    static let toggleOffKnob = NSColor(hex: 0x5D5D5D)
    static let hyperlink = NSColor(hex: 0x003E92)
    static let overlayToolbarFill = NSColor(hex: 0xF3F3F3, alpha: 0.96)
    static let separator = NSColor(white: 0, alpha: 0.12)

    // MARK: Fonts (Segoe UI Variable is not on macOS; the system font is the closest native face)
    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: weight)
    }
    static let body = font(14)
    static let caption = font(12)
    static let title = font(12)
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}

extension NSRect {
    var center: NSPoint { NSPoint(x: midX, y: midY) }
    func centered(size: NSSize) -> NSRect {
        NSRect(x: midX - size.width / 2, y: midY - size.height / 2, width: size.width, height: size.height)
    }
    func pixelAligned() -> NSRect {
        NSRect(x: round(origin.x), y: round(origin.y), width: round(size.width), height: round(size.height))
    }
}

/// Draws a standard Windows 11 button background: light fill, 1px stroke, darker bottom edge.
func drawStandardButton(_ rect: NSRect, hovered: Bool, pressed: Bool, accent: Bool = false) {
    let r = rect.insetBy(dx: 0.5, dy: 0.5)
    let path = NSBezierPath(roundedRect: r, xRadius: Fluent.controlCornerRadius, yRadius: Fluent.controlCornerRadius)
    if accent {
        (hovered ? Fluent.accentHover : Fluent.accent).setFill()
        path.fill()
        return
    }
    (pressed ? Fluent.controlFillPressed : hovered ? Fluent.controlFillHover : Fluent.controlFill).setFill()
    path.fill()
    Fluent.controlStroke.setStroke()
    path.lineWidth = 1
    path.stroke()
    if !pressed {
        // Bottom edge is darker (ControlStrokeColorSecondary).
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: rect.minX, y: rect.maxY - 3, width: rect.width, height: 3)).addClip()
        Fluent.controlStrokeBottom.setStroke()
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
}

func drawText(_ text: String, at point: NSPoint, font: NSFont, color: NSColor) {
    (text as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: color])
}

func textSize(_ text: String, font: NSFont) -> NSSize {
    (text as NSString).size(withAttributes: [.font: font])
}

/// Draws text vertically centred in a rect (flipped coordinates).
func drawText(_ text: String, in rect: NSRect, font: NSFont, color: NSColor, alignment: NSTextAlignment = .left) {
    let size = textSize(text, font: font)
    var x = rect.minX
    if alignment == .center { x = rect.midX - size.width / 2 }
    if alignment == .right { x = rect.maxX - size.width }
    drawText(text, at: NSPoint(x: x, y: rect.midY - size.height / 2), font: font, color: color)
}
