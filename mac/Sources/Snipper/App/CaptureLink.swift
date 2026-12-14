import AppKit

/// Launch links with a `snipboard:` scheme, like the `ms-screenclip:` links on Windows.
///
/// * `capture?type=snapshot|recording|textExtractor&clippingMode=...&delayInSeconds=N`.
///   delayInSeconds is read in base 10 and only used when the whole value is a number and
///   1 <= N <= 30.
/// * clippingMode values "Rectangle" and "Freeform" (exact match).
/// * `capture/image?<mode>` with exactly one of rectangle, freeform, window, fullscreen,
///   no values on the modes, liveannotation only with rectangle; `capture/video` for recordings.
struct CaptureLink: Equatable {
    var kind: CaptureKind = .snip
    var textExtractor = false
    var mode: SnipMode?
    var delay = 0
    var liveAnnotation = false

    static let scheme = "snipboard"
    static let maxDelay = 30

    enum ParseError: Error, Equatable, CustomStringConvertible {
        case moreThanOneMode, valuesOnModes, liveAnnotationNeedsRectangle, noValidMode, unknownCommand
        var description: String {
            switch self {
            case .moreThanOneMode: return "Error: More than one mode is set. Only one mode should be set at a time."
            case .valuesOnModes: return "Error: No values should be provided with the snipping modes."
            case .liveAnnotationNeedsRectangle: return "Error: Live annotation is only supported with rectangle mode."
            case .noValidMode: return "Error: No valid snipping mode was set."
            case .unknownCommand: return "Unknown command."
            }
        }
    }

    /// The delay rule: base-10, whole string, 1...30, otherwise ignored (0).
    static func parseDelay(_ s: String?) -> Int {
        guard let s, !s.isEmpty, s.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "-" || $0 == "+") }),
              let n = Int(s), n >= 1, n <= maxDelay else { return 0 }
        return n
    }

    static func parse(_ url: URL) -> Result<CaptureLink, ParseError> {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return .failure(.unknownCommand) }
        let host = (comps.host ?? "").lowercased()
        let path = comps.path.lowercased()
        let items = comps.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value }
        var link = CaptureLink()

        switch (host, path) {
        case ("capture", ""), ("capture", "/"):
            // capture?... form
            link.delay = parseDelay(value("delayInSeconds"))
            switch value("type") {
            case "recording": link.kind = .record
            case "textExtractor": link.textExtractor = true
            default: link.kind = .snip
            }
            switch value("clippingMode") {
            case "Rectangle": link.mode = .rectangle
            case "Freeform": link.mode = .freeform
            default: break
            }
            return .success(link)
        case ("capture", "/image"):
            // capture/image?rectangle form
            let modeNames: [(String, SnipMode)] = [("rectangle", .rectangle), ("freeform", .freeform), ("window", .window), ("fullscreen", .fullscreen)]
            let present = modeNames.filter { name, _ in items.contains { $0.name.lowercased() == name } }
            if present.count > 1 { return .failure(.moreThanOneMode) }
            if let (name, m) = present.first {
                if let v = items.first(where: { $0.name.lowercased() == name })?.value, !v.isEmpty { return .failure(.valuesOnModes) }
                link.mode = m
            }
            link.liveAnnotation = items.contains { $0.name.lowercased() == "liveannotation" }
            if link.liveAnnotation && link.mode != .rectangle { return .failure(.liveAnnotationNeedsRectangle) }
            if link.mode == nil { return .failure(.noValidMode) }
            return .success(link)
        case ("capture", "/video"):
            link.kind = .record
            link.mode = .rectangle
            return .success(link)
        case ("discover", _), ("", _):
            return .success(link)
        default:
            return .failure(.unknownCommand)
        }
    }

    /// Runs the link: opens the capture toolbar (or Text Extractor) with its options.
    func run() {
        if textExtractor { TextExtractorController.shared.begin(); return }
        if let mode { AppSettings.shared.snipMode = mode }
        let c = CaptureCoordinator.shared
        c.begin(origin: .hotkey, kind: kind, delay: kind == .snip ? delay : 0)
        if liveAnnotation { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { c.quickMarkup = true; c.refreshOverlays() } }
    }
}
