import AppKit
import AVFoundation
import ScreenCaptureKit

/// Everything macOS has to allow for SnipBoard to work, shown together in Settings › Permissions, and a plain-text
/// diagnostics report. Checking never brings up a macOS question. (Global shortcuts need no permission.)
enum Permissions {
    enum Kind: CaseIterable {
        case screenRecording, accessibility, microphone, loginItems
        var title: String {
            switch self {
            case .screenRecording: return "Screen Recording"
            case .accessibility: return "Accessibility"
            case .microphone: return "Microphone"
            case .loginItems: return "Login Items"
            }
        }
    }

    static func isAllowed(_ k: Kind) -> Bool {
        switch k {
        case .screenRecording: return hasScreenRecording
        case .accessibility: return ClipPaster.canPostKeystrokes
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .loginItems: return LoginItem.isEnabled
        }
    }

    /// Whether the person uses what this permission is for; one nobody needs doesn't count as missing.
    static func isWanted(_ k: Kind) -> Bool {
        let s = AppSettings.shared
        switch k {
        case .screenRecording: return true
        case .accessibility: return s.clipboardEnabled
        case .microphone: return s.micByDefault
        case .loginItems: return s.openAtLogin
        }
    }

    /// Wanted but not allowed: "Permissions…" shows in the menus while there are any.
    static var missing: [Kind] { testMissing ?? Kind.allCases.filter { isWanted($0) && !isAllowed($0) } }
    /// Tests and pictures only.
    static var testMissing: [Kind]?

    /// The hover text of a greyed-out feature.
    static func needs(_ k: Kind) -> String { "Needs \(k.title). See Settings › Permissions." }

    static func openSettings(for k: Kind) {
        switch k {
        case .screenRecording: openScreenRecordingSettings()
        case .accessibility: openPane("Privacy_Accessibility")
        case .microphone: openMicrophoneSettings()
        case .loginItems: LoginItem.openLoginItemsSettings()
        }
    }

    /// The "Allow" button: asks macOS where it still can, and otherwise opens the right page of System Settings.
    static func allow(_ k: Kind, done: @escaping () -> Void = {}) {
        switch k {
        case .screenRecording:
            if hasScreenRecording || !requestScreenRecording() { openScreenRecordingSettings() }
        case .accessibility:
            ClipPaster.requestAccess()
        case .microphone:
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { openMicrophoneSettings(); return }
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async(execute: done) }
        case .loginItems:
            if LoginItem.set(true) != nil { LoginItem.openLoginItemsSettings() }
        }
    }

    private static func openPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }

    /// System Settings can show a permission as on while it isn't: the entry belongs to an earlier SnipBoard (its app
    /// ID changed in 2.2.2). Only removing the entry and allowing it again helps.
    static let looksOnAdvice = "If it already looks on in System Settings, select \(AppInfo.name) there, remove it with the minus (–) button, and allow it again."

    static var hasScreenRecording: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks macOS for Screen Recording access (shows the system prompt the first time only).
    @discardableResult
    static func requestScreenRecording() -> Bool { CGRequestScreenCaptureAccess() }

    static func openScreenRecordingSettings() {
        openPane("Privacy_ScreenCapture")
    }

    /// System Settings > Desktop & Dock (where "Show indicators for open applications" lives).
    static func openDockSettings() {
        for s in ["x-apple.systempreferences:com.apple.Dock-Settings.extension", "x-apple.systempreferences:com.apple.preference.dock"] {
            if let url = URL(string: s), NSWorkspace.shared.open(url) { return }
        }
    }

    static func openMicrophoneSettings() {
        openPane("Privacy_Microphone")
    }

    /// Makes sure capture is allowed; if not, asks once, then explains how to recover.
    static func ensureScreenRecording() -> Bool {
        if hasScreenRecording { return true }
        if requestScreenRecording() { return true }
        let alert = NSAlert()
        alert.messageText = "\(AppInfo.name) needs Screen Recording permission"
        alert.informativeText = "To take screenshots, recordings or extract text, turn on \(AppInfo.name) in System Settings › Privacy & Security › Screen & System Audio Recording, then restart \(AppInfo.name).\n\n\(looksOnAdvice)"
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Restart \(AppInfo.name)")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn: openScreenRecordingSettings()
        case .alertSecondButtonReturn: (NSApp.delegate as? AppDelegate)?.restart()
        default: break
        }
        return false
    }

    static func diagnostics() -> String {
        var lines: [String] = []
        lines.append("\(AppInfo.name) \(AppInfo.versionWithBuild) diagnostics")
        lines.append("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("Bundle id: \(Bundle.main.bundleIdentifier ?? "(none: running outside an app bundle)")")
        lines.append("Screen Recording permission: \(hasScreenRecording ? "granted" : "not granted")")
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        lines.append("Accessibility permission: \(ClipPaster.canPostKeystrokes ? "granted" : "not granted")")
        lines.append("Microphone permission: \(["not determined", "restricted", "denied", "granted"][min(mic.rawValue, 3)])")
        for (i, s) in NSScreen.screens.enumerated() {
            let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            lines.append("Display \(i + 1): id \(id?.stringValue ?? "?"), frame \(NSStringFromRect(s.frame)), scale \(s.backingScaleFactor)x")
        }
        for id in ShortcutID.allCases {
            let combo = AppSettings.shared.shortcut(for: id)
            let st = HotkeyManager.shared.status[id]
            let state: String
            switch st {
            case .none: state = "not registered yet"
            case .some(.registered): state = "registered"
            case .some(.off): state = "off (feature turned off)"
            case .some(let other): state = other.message ?? "\(other)"
            }
            lines.append("Shortcut \(id.rawValue): \(combo.display) - \(state)")
        }
        lines.append("Open at login: \(LoginItem.isEnabled ? "on" : LoginItem.needsApproval ? "waiting for approval" : "off") (setting: \(AppSettings.shared.openAtLogin ? "on" : "off"))")
        lines.append("Snipper (v1): \(LegacySnipper.isRunning ? "running - it keeps the shortcuts it uses" : "not running")")
        lines.append("Clipboard history: \(AppSettings.shared.clipboardEnabled ? "on" : "off")")
        lines.append("Screenshots folder: \(AppSettings.shared.screenshotsFolder.path)")
        lines.append("Recordings folder: \(AppSettings.shared.recordingsFolder.path)")
        return lines.joined(separator: "\n")
    }
}
