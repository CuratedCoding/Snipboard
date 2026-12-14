import AppKit
import Carbon

/// The app's global shortcuts. On Windows these use the Windows key; this app uses Option (⌥).
enum ShortcutID: String, CaseIterable {
    case snip, textExtractor, record, clipboard

    var title: String {
        switch self {
        case .snip: return "Open the snipping toolbar"
        case .textExtractor: return "Open Text Extractor"
        case .record: return "Start a screen recording"
        case .clipboard: return "Open clipboard history"
        }
    }
    var defaultCombo: KeyCombo {
        switch self {
        case .snip: return KeyCombo(keyCode: UInt32(kVK_ANSI_S), modifiers: [.option, .shift])
        case .textExtractor: return KeyCombo(keyCode: UInt32(kVK_ANSI_T), modifiers: [.option, .shift])
        case .record: return KeyCombo(keyCode: UInt32(kVK_ANSI_R), modifiers: [.option, .shift])
        case .clipboard: return KeyCombo(keyCode: UInt32(kVK_ANSI_V), modifiers: [.option, .shift])
        }
    }
    var carbonID: UInt32 {
        switch self {
        case .snip: return 1
        case .textExtractor: return 2
        case .record: return 3
        case .clipboard: return 4
        }
    }
}

struct KeyCombo: Equatable {
    var keyCode: UInt32
    var modifiers: NSEvent.ModifierFlags

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection([.command, .option, .control, .shift])
    }

    init?(storage: String) {
        let parts = storage.split(separator: ":")
        guard parts.count == 2, let k = UInt32(parts[0]), let m = UInt(parts[1]) else { return nil }
        self.init(keyCode: k, modifiers: NSEvent.ModifierFlags(rawValue: m))
    }

    var storage: String { "\(keyCode):\(modifiers.rawValue)" }

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if modifiers.contains(.command) { m |= UInt32(cmdKey) }
        if modifiers.contains(.option) { m |= UInt32(optionKey) }
        if modifiers.contains(.control) { m |= UInt32(controlKey) }
        if modifiers.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    /// Text in the Windows style: "⌥ + Shift + S".
    var displayParts: [String] {
        var p: [String] = []
        if modifiers.contains(.control) { p.append("Ctrl") }
        if modifiers.contains(.option) { p.append("⌥") }
        if modifiers.contains(.shift) { p.append("Shift") }
        if modifiers.contains(.command) { p.append("⌘") }
        p.append(KeyCombo.keyName(keyCode))
        return p
    }
    var display: String { displayParts.joined(separator: " + ") }

    static func keyName(_ code: UInt32) -> String {
        let special: [UInt32: String] = [
            UInt32(kVK_Space): "Space", UInt32(kVK_Return): "Enter", UInt32(kVK_Tab): "Tab",
            UInt32(kVK_Escape): "Esc", UInt32(kVK_Delete): "Backspace", UInt32(kVK_F1): "F1",
            UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3", UInt32(kVK_F4): "F4", UInt32(kVK_F5): "F5",
            UInt32(kVK_F6): "F6", UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8", UInt32(kVK_F9): "F9",
            UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12",
            UInt32(kVK_F13): "F13", UInt32(kVK_F14): "F14", UInt32(kVK_F15): "F15",
        ]
        if let s = special[code] { return s }
        // Translate the key code through the current keyboard layout.
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var len = 0
        let status = data.withUnsafeBytes { raw -> OSStatus in
            let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!
            return UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
        }
        guard status == noErr, len > 0 else { return "Key \(code)" }
        return String(utf16CodeUnits: chars, count: len).uppercased()
    }
}

enum HotkeyStatus: Equatable {
    case registered
    case conflictWithApp        // another app already owns it (RegisterEventHotKey: eventHotKeyExistsErr)
    case conflictWithSystem(String) // a macOS keyboard shortcut uses the same keys
    case failed(OSStatus)
    /// Snipper (v1) is running and owns these keys; SnipBoard takes them over when it quits.
    case heldBySnipper
    /// Feature turned off in Settings (e.g. clipboard history), so its shortcut isn't registered.
    case off

    var message: String? {
        switch self {
        case .registered, .off: return nil
        case .heldBySnipper: return "Snipper is running and uses this shortcut. SnipBoard takes it over when Snipper quits."
        case .conflictWithApp: return "Another app is already using this shortcut."
        case .conflictWithSystem(let what): return "macOS already uses this shortcut (\(what))."
        case .failed(let s): return "This shortcut couldn't be registered (error \(s))."
        }
    }
}

/// Registers global shortcuts with Carbon's RegisterEventHotKey, the macOS-supported API for
/// system-wide hotkeys. No keyboard monitoring and no Accessibility permission are needed.
final class HotkeyManager {
    static let shared = HotkeyManager()

    private var refs: [ShortcutID: EventHotKeyRef] = [:]
    private var handlers: [ShortcutID: () -> Void] = [:]
    private(set) var status: [ShortcutID: HotkeyStatus] = [:]
    private var eventHandler: EventHandlerRef?
    private static let signature: OSType = 0x534E5052 // 'SNPR'

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            guard err == noErr, hk.signature == HotkeyManager.signature,
                  let id = ShortcutID.allCases.first(where: { $0.carbonID == hk.id }) else { return noErr }
            DispatchQueue.main.async { HotkeyManager.shared.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, &eventHandler)
    }

    func setHandler(_ id: ShortcutID, _ handler: @escaping () -> Void) { handlers[id] = handler }

    /// (Re)registers every shortcut from settings and returns the status of each. Only one app registers a
    /// given key combination: while Snipper (v1) runs, SnipBoard leaves the combinations Snipper uses to it.
    @discardableResult
    func registerAll() -> [ShortcutID: HotkeyStatus] {
        let legacy = LegacySnipper.isRunning ? LegacySnipper.shortcuts() : []
        for id in ShortcutID.allCases {
            let combo = AppSettings.shared.shortcut(for: id)
            if id == .clipboard && !ClipboardFeature.shared.isOn {
                unregister(id); status[id] = .off
            } else if legacy.contains(combo) {
                unregister(id); status[id] = .heldBySnipper
            } else {
                register(id, combo: combo)
            }
        }
        return status
    }

    func unregister(_ id: ShortcutID) {
        if let r = refs[id] { UnregisterEventHotKey(r); refs[id] = nil }
    }

    /// Re-checks the shortcuts whenever Snipper starts or quits.
    func watchLegacyApp() {
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                guard (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == AppInfo.legacyBundleID else { return }
                self?.registerAll()
                NotificationCenter.default.post(name: .settingsChanged, object: nil)
            }
        }
    }

    @discardableResult
    func register(_ id: ShortcutID, combo: KeyCombo) -> HotkeyStatus {
        if let r = refs[id] { UnregisterEventHotKey(r); refs[id] = nil }
        if LegacySnipper.isRunning && LegacySnipper.shortcuts().contains(combo) {
            status[id] = .heldBySnipper
            return .heldBySnipper
        }
        var ref: EventHotKeyRef?
        let hkid = EventHotKeyID(signature: HotkeyManager.signature, id: id.carbonID)
        let err = RegisterEventHotKey(combo.keyCode, combo.carbonModifiers, hkid, GetEventDispatcherTarget(), 0, &ref)
        let result: HotkeyStatus
        if err == noErr, let ref {
            refs[id] = ref
            if let sys = HotkeyManager.systemShortcutConflict(combo) {
                result = .conflictWithSystem(sys)
            } else {
                result = .registered
            }
        } else if err == OSStatus(eventHotKeyExistsErr) {
            result = .conflictWithApp
        } else {
            result = .failed(err)
        }
        status[id] = result
        return result
    }

    /// Checks the user's macOS keyboard shortcuts (Screenshots, Spotlight, Mission Control...)
    /// for the same key combination.
    static func systemShortcutConflict(_ combo: KeyCombo) -> String? {
        var unmanaged: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&unmanaged) == noErr, let arr = unmanaged?.takeRetainedValue() as? [[String: Any]] else { return nil }
        for entry in arr {
            guard (entry[kHISymbolicHotKeyEnabled as String] as? Bool) == true,
                  let code = entry[kHISymbolicHotKeyCode as String] as? Int,
                  let mods = entry[kHISymbolicHotKeyModifiers as String] as? Int else { continue }
            let relevant = UInt32(mods) & UInt32(cmdKey | optionKey | controlKey | shiftKey)
            if UInt32(code) == combo.keyCode && relevant == combo.carbonModifiers {
                return "system keyboard shortcut"
            }
        }
        return nil
    }

    /// Checks whether `combo` is already used by one of this app's other shortcuts.
    func internalConflict(_ combo: KeyCombo, excluding id: ShortcutID) -> ShortcutID? {
        ShortcutID.allCases.first { $0 != id && AppSettings.shared.shortcut(for: $0) == combo }
    }
}

/// Snipper v1 (com.craftanything.snipper), which may still be installed next to SnipBoard.
enum LegacySnipper {
    static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: AppInfo.legacyBundleID).isEmpty }

    /// The key combinations Snipper registers: its saved choices, or its defaults (⌥⇧S, ⌥⇧T, ⌥⇧R).
    static func shortcuts() -> [KeyCombo] {
        let saved = UserDefaults.standard.persistentDomain(forName: AppInfo.legacyBundleID) ?? [:]
        return [ShortcutID.snip, .textExtractor, .record].map { id in
            (saved["shortcut." + id.rawValue] as? String).flatMap { KeyCombo(storage: $0) } ?? id.defaultCombo
        }
    }

    /// Snipper's saved settings, if any exist on this Mac.
    static var savedSettings: [String: Any]? {
        guard let d = UserDefaults.standard.persistentDomain(forName: AppInfo.legacyBundleID), !d.isEmpty else { return nil }
        return d
    }
}
