import AppKit

enum AppInfo {
    static let name = "SnipBoard"
    /// The version number, from Info.plist (the one place it is set; every published change raises it).
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    /// Date and time of this build (set by make-app.sh), e.g. 20261126.1452.
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev"
    static var versionWithBuild: String { "\(version) (build \(build))" }
    /// The v1 app this one grew out of. Its settings can be imported, and it keeps its shortcuts while it runs.
    static let legacyBundleID = "com.craftanything.snipper"
    /// Release builds add themselves to Login Items on first launch; development builds don't (Info.plist).
    static var registersLoginItemByDefault: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "SBRegisterLoginItemByDefault") as? Bool) ?? false
    }
}

enum SnipMode: String, CaseIterable {
    case rectangle, window, fullscreen, freeform, scrolling

    var title: String {
        switch self {
        case .rectangle: return "Rectangle"
        case .window: return "Window"
        case .fullscreen: return "Full screen"
        case .freeform: return "Freeform"
        case .scrolling: return "Scrolling"
        }
    }
    var glyph: Glyph {
        switch self {
        case .rectangle: return .rectSnip
        case .window: return .windowSnip
        case .fullscreen: return .fullscreenSnip
        case .freeform: return .freeformSnip
        case .scrolling: return .scrollSnip
        }
    }
}

enum CaptureKind: String { case snip, record }

enum AppTheme: String, CaseIterable {
    case light, dark, system
    var title: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .system: return "Use system setting"
        }
    }
}

/// Delay choices in the delay menu.
let snipDelays: [Int] = [0, 3, 5, 10]

func delayTitle(_ seconds: Int) -> String {
    seconds == 0 ? "No delay" : "\(seconds)-second delay"
}

func delayGlyph(_ seconds: Int) -> Glyph {
    switch seconds {
    case 3: return .timer3
    case 5: return .timer5
    case 10: return .timer10
    default: return .timerOff
    }
}

extension Notification.Name {
    static let settingsChanged = Notification.Name("SnipBoardSettingsChanged")
}

/// Persistent preferences. Defaults follow the Windows Snipping Tool's settings.
/// The auto-save keys use PascalCase names: AutoSaveScreenshots, AutoSaveRecordings,
/// AutoSaveScreenshotsLocation, AutoSaveRecordingsLocation, AutoSaveImageFilePrefix,
/// AutoSaveRecordingFilePrefix.
final class AppSettings {
    static let shared = AppSettings()
    /// When set (picture runs with --screenshot), settings live in a throwaway domain so a
    /// test run never changes the person's real preferences.
    static var ephemeralSuite: String?
    private let d: UserDefaults = AppSettings.ephemeralSuite.flatMap { UserDefaults(suiteName: $0) } ?? .standard

    private init() {
        d.register(defaults: [
            "autoCopyScreenshots": true,
            "AutoSaveScreenshots": true,
            "askToSaveScreenshots": false,
            "multipleWindows": false,
            "addBorder": false,
            "borderThickness": 1.0,
            "borderColor": "#000000",
            "hdrCorrector": false,
            "autoCopyRecordings": true,
            "AutoSaveRecordings": true,
            "askToSaveRecordings": false,
            "micByDefault": false,
            "systemAudioByDefault": true,
            "theme": AppTheme.system.rawValue,
            "snipMode": SnipMode.rectangle.rawValue,
            "recordMode": SnipMode.rectangle.rawValue,
            "snipDelay": 0,
            "captureKind": CaptureKind.snip.rawValue,
            "ocrLanguageCorrection": true,
            "ocrTechnicalText": false,
            "ocrLanguage": "auto",
            "extractorSingleLine": false,
            "extractorTable": false,
            "holdToQuit": true,
            "toolbarOnMouseDisplay": true,
            "snipThenClose": false,
            "openAtLogin": AppInfo.registersLoginItemByDefault,
            "loginItemConfigured": false,
            "clipboardEnabled": false,
            "clipboardTilesShown": 0,
            "clipboardConfirmClear": true,
            "clipboardShowIntelligence": true,
            // Password managers are excluded by default (they also mark copies as concealed).
            "clipboardExcludedApps": ["com.apple.keychainaccess", "com.apple.Passwords", "com.1password.1password",
                                      "com.agilebits.onepassword7", "com.bitwarden.desktop"],
            "AutoSaveImageFilePrefix": "Screenshot",
            "AutoSaveRecordingFilePrefix": "Screen Recording",
        ])
    }

    private func changed() { NotificationCenter.default.post(name: .settingsChanged, object: nil) }

    private func bool(_ k: String) -> Bool { d.bool(forKey: k) }
    private func set(_ v: Any?, _ k: String) { d.set(v, forKey: k); changed() }

    var autoCopyScreenshots: Bool { get { bool("autoCopyScreenshots") } set { set(newValue, "autoCopyScreenshots") } }
    var autoSaveScreenshots: Bool { get { bool("AutoSaveScreenshots") } set { set(newValue, "AutoSaveScreenshots") } }
    var askToSaveScreenshots: Bool { get { bool("askToSaveScreenshots") } set { set(newValue, "askToSaveScreenshots") } }
    var multipleWindows: Bool { get { bool("multipleWindows") } set { set(newValue, "multipleWindows") } }
    var addBorder: Bool { get { bool("addBorder") } set { set(newValue, "addBorder") } }
    var borderThickness: CGFloat { get { CGFloat(d.double(forKey: "borderThickness")) } set { set(Double(newValue), "borderThickness") } }
    var hdrCorrector: Bool { get { bool("hdrCorrector") } set { set(newValue, "hdrCorrector") } }
    var autoCopyRecordings: Bool { get { bool("autoCopyRecordings") } set { set(newValue, "autoCopyRecordings") } }
    var autoSaveRecordings: Bool { get { bool("AutoSaveRecordings") } set { set(newValue, "AutoSaveRecordings") } }
    var askToSaveRecordings: Bool { get { bool("askToSaveRecordings") } set { set(newValue, "askToSaveRecordings") } }
    var micByDefault: Bool { get { bool("micByDefault") } set { set(newValue, "micByDefault") } }
    var systemAudioByDefault: Bool { get { bool("systemAudioByDefault") } set { set(newValue, "systemAudioByDefault") } }
    var ocrLanguageCorrection: Bool { get { bool("ocrLanguageCorrection") } set { set(newValue, "ocrLanguageCorrection") } }
    var ocrTechnicalText: Bool { get { bool("ocrTechnicalText") } set { set(newValue, "ocrTechnicalText") } }
    var ocrLanguage: String { get { d.string(forKey: "ocrLanguage") ?? "auto" } set { set(newValue, "ocrLanguage") } }
    var extractorSingleLine: Bool { get { bool("extractorSingleLine") } set { set(newValue, "extractorSingleLine") } }
    var extractorTable: Bool { get { bool("extractorTable") } set { set(newValue, "extractorTable") } }
    var openAtLogin: Bool { get { bool("openAtLogin") } set { set(newValue, "openAtLogin") } }
    var loginItemConfigured: Bool { get { bool("loginItemConfigured") } set { d.set(newValue, forKey: "loginItemConfigured") } }
    /// ⌘Q only hides the app; holding ⌘Q quits.
    var holdToQuit: Bool { get { bool("holdToQuit") } set { set(newValue, "holdToQuit") } }
    /// The floating toolbar opens on the display with the mouse (true) or on the main display (false).
    var toolbarOnMouseDisplay: Bool { get { bool("toolbarOnMouseDisplay") } set { set(newValue, "toolbarOnMouseDisplay") } }
    /// After a screenshot taken with the shortcut: copy/save, then go away (no notification or editor).
    var snipThenClose: Bool { get { bool("snipThenClose") } set { set(newValue, "snipThenClose") } }

    // MARK: Clipboard history
    /// Opt-in: off until the person turns it on.
    var clipboardEnabled: Bool { get { bool("clipboardEnabled") } set { set(newValue, "clipboardEnabled") } }

    /// SnipBoard's app ID changed in 2.2.2. On the first start under the new ID, the settings saved under the earlier
    /// one (another "<something>.snipboard" domain in ~/Library/Preferences) are copied over, once. Returns whether it did.
    @discardableResult
    func carryOverEarlierSettings() -> Bool {
        guard AppSettings.ephemeralSuite == nil, let id = Bundle.main.bundleIdentifier,
              (d.persistentDomain(forName: id) ?? [:]).isEmpty else { return false }
        let prefs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: prefs.path)) ?? []
        var best: [String: Any] = [:]
        for name in names where name.hasSuffix(".snipboard.plist") && name != id + ".plist" {
            let values = d.persistentDomain(forName: String(name.dropLast(".plist".count))) ?? [:]
            if values.count > best.count { best = values }
        }
        guard !best.isEmpty else { return false }
        d.setPersistentDomain(best, forName: id)
        NSLog("SnipBoard: carried over \(best.count) settings from the earlier app ID")
        changed()
        return true
    }

    /// New installs start with clipboard history on (since 2.2.1). An install from before that keeps what it had:
    /// one that never touched the setting had it off, so it's written down as off. Called once at launch.
    func settleClipboardDefault() {
        // Only what was saved counts (d.object also returns the registered default).
        let saved = d.persistentDomain(forName: AppSettings.ephemeralSuite ?? Bundle.main.bundleIdentifier ?? "") ?? [:]
        guard saved["clipboardEnabled"] == nil else { return }
        // Settings of SnipBoard's own (macOS also keeps window and menu bar positions here, starting with "NS").
        let own = saved.keys.filter { !$0.hasPrefix("NS") && !$0.hasPrefix("Apple") && !$0.hasPrefix("com.apple") }
        let earlier = !own.isEmpty
        set(!earlier, "clipboardEnabled")
    }
    /// How tall the panel opens. 0 = automatic: 5 tiles, and if the person stretches the panel that size is kept for
    /// 2 hours, then it goes back to 5. Any other value opens it at that many tiles every time (no timer).
    static let clipboardTileChoices = [0, 3, 5, 8, 10, 15, 20]
    static let clipboardAutomaticTiles = 5
    static let clipboardStretchHoldSeconds: TimeInterval = 2 * 60 * 60
    var clipboardTilesShown: Int {
        get { let n = d.integer(forKey: "clipboardTilesShown"); return Self.clipboardTileChoices.contains(n) ? n : 0 }
        set { set(Self.clipboardTileChoices.contains(newValue) ? newValue : 0, "clipboardTilesShown") }
    }
    /// Panel height the person stretched to (automatic mode), and when. Not a visible setting.
    var clipboardStretch: (height: CGFloat, at: Date)? {
        get {
            let h = d.double(forKey: "clipboardStretchHeight"), t = d.double(forKey: "clipboardStretchedAt")
            return h > 0 && t > 0 ? (CGFloat(h), Date(timeIntervalSince1970: t)) : nil
        }
        set {
            d.set(newValue.map { Double($0.height) } ?? 0, forKey: "clipboardStretchHeight")
            d.set(newValue?.at.timeIntervalSince1970 ?? 0, forKey: "clipboardStretchedAt")
        }
    }
    /// Show the AI button in the clipboard (grayed out where Apple Intelligence isn't available).
    var clipboardShowIntelligence: Bool { get { bool("clipboardShowIntelligence") } set { set(newValue, "clipboardShowIntelligence") } }
    var clipboardConfirmClear: Bool { get { bool("clipboardConfirmClear") } set { set(newValue, "clipboardConfirmClear") } }
    /// Bundle ids of apps whose copies are never recorded.
    var clipboardExcludedApps: [String] {
        get { d.stringArray(forKey: "clipboardExcludedApps") ?? [] }
        set { set(newValue, "clipboardExcludedApps") }
    }

    // MARK: Import from Snipper v1
    /// Settings that carry over from Snipper. Login-item state is deliberately left out.
    static let importableKeys = [
        "autoCopyScreenshots", "AutoSaveScreenshots", "askToSaveScreenshots", "multipleWindows", "addBorder",
        "borderThickness", "borderColor", "hdrCorrector", "autoCopyRecordings", "AutoSaveRecordings",
        "askToSaveRecordings", "micByDefault", "systemAudioByDefault", "theme", "snipMode", "recordMode",
        "snipDelay", "captureKind", "ocrLanguageCorrection", "ocrTechnicalText", "ocrLanguage",
        "extractorSingleLine", "extractorTable", "AutoSaveImageFilePrefix", "AutoSaveRecordingFilePrefix",
        "AutoSaveScreenshotsLocation", "AutoSaveRecordingsLocation", "holdToQuit", "toolbarOnMouseDisplay",
        "snipThenClose", "shortcut.snip", "shortcut.textExtractor", "shortcut.record",
    ]

    /// Copies Snipper's saved settings into SnipBoard. Returns how many values were imported.
    @discardableResult
    func importFromSnipper() -> Int {
        guard let legacy = LegacySnipper.savedSettings else { return 0 }
        var n = 0
        for k in AppSettings.importableKeys { if let v = legacy[k] { d.set(v, forKey: k); n += 1 } }
        changed()
        return n
    }

    var imageFilePrefix: String {
        get { d.string(forKey: "AutoSaveImageFilePrefix") ?? "Screenshot" }
        set { set(newValue, "AutoSaveImageFilePrefix") }
    }
    var recordingFilePrefix: String {
        get { d.string(forKey: "AutoSaveRecordingFilePrefix") ?? "Screen Recording" }
        set { set(newValue, "AutoSaveRecordingFilePrefix") }
    }

    var borderColor: NSColor {
        get {
            let s = d.string(forKey: "borderColor") ?? "#000000"
            return NSColor(hex: UInt32(s.dropFirst(), radix: 16) ?? 0)
        }
        set {
            let c = newValue.usingColorSpace(.sRGB) ?? .black
            set(String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255)), "borderColor")
        }
    }

    var theme: AppTheme {
        get { AppTheme(rawValue: d.string(forKey: "theme") ?? "") ?? .system }
        set { set(newValue.rawValue, "theme") }
    }
    var snipMode: SnipMode {
        get { SnipMode(rawValue: d.string(forKey: "snipMode") ?? "") ?? .rectangle }
        set { set(newValue.rawValue, "snipMode") }
    }
    /// Recording area: .rectangle (drag an area) or .window (click a window, or the desktop for the whole screen).
    var recordMode: SnipMode {
        get { SnipMode(rawValue: d.string(forKey: "recordMode") ?? "") == .window ? .window : .rectangle }
        set { set(newValue == .window ? SnipMode.window.rawValue : SnipMode.rectangle.rawValue, "recordMode") }
    }
    var snipDelay: Int {
        get { d.integer(forKey: "snipDelay") }
        set { set(newValue, "snipDelay") }
    }
    var captureKind: CaptureKind {
        get { CaptureKind(rawValue: d.string(forKey: "captureKind") ?? "") ?? .snip }
        set { set(newValue.rawValue, "captureKind") }
    }

    /// Windows saves to Pictures\Screenshots; the macOS equivalent is ~/Pictures/Screenshots.
    var screenshotsFolder: URL {
        get {
            if let p = d.string(forKey: "AutoSaveScreenshotsLocation") { return URL(fileURLWithPath: p) }
            return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Screenshots")
        }
        set { set(newValue.path, "AutoSaveScreenshotsLocation") }
    }
    /// Windows saves to Videos\Screen Recordings; the macOS equivalent is ~/Movies/Screen Recordings.
    var recordingsFolder: URL {
        get {
            if let p = d.string(forKey: "AutoSaveRecordingsLocation") { return URL(fileURLWithPath: p) }
            return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Screen Recordings")
        }
        set { set(newValue.path, "AutoSaveRecordingsLocation") }
    }

    func shortcut(for id: ShortcutID) -> KeyCombo {
        if let s = d.string(forKey: "shortcut." + id.rawValue), let k = KeyCombo(storage: s) { return k }
        return id.defaultCombo
    }
    func setShortcut(_ combo: KeyCombo, for id: ShortcutID) {
        set(combo.storage, "shortcut." + id.rawValue)
    }
}
