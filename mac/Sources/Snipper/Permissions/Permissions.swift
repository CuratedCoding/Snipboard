import AppKit
import AVFoundation
import ScreenCaptureKit

/// Screen Recording permission handling and a plain-text diagnostics report.
/// Accessibility permission is never requested: global shortcuts use RegisterEventHotKey.
enum Permissions {
    static var hasScreenRecording: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks macOS for Screen Recording access (shows the system prompt the first time only).
    @discardableResult
    static func requestScreenRecording() -> Bool { CGRequestScreenCaptureAccess() }

    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// System Settings > Desktop & Dock (where "Show indicators for open applications" lives).
    static func openDockSettings() {
        for s in ["x-apple.systempreferences:com.apple.Dock-Settings.extension", "x-apple.systempreferences:com.apple.preference.dock"] {
            if let url = URL(string: s), NSWorkspace.shared.open(url) { return }
        }
    }

    static func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Makes sure capture is allowed; if not, asks once, then explains how to recover.
    static func ensureScreenRecording() -> Bool {
        if hasScreenRecording { return true }
        if requestScreenRecording() { return true }
        let alert = NSAlert()
        alert.messageText = "\(AppInfo.name) needs Screen Recording permission"
        alert.informativeText = "To take screenshots, recordings or extract text, turn on \(AppInfo.name) in System Settings > Privacy & Security > Screen & System Audio Recording. You may need to quit and reopen \(AppInfo.name) afterwards."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { openScreenRecordingSettings() }
        return false
    }

    static func diagnostics() -> String {
        var lines: [String] = []
        lines.append("\(AppInfo.name) \(AppInfo.versionWithBuild) diagnostics")
        lines.append("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("Bundle id: \(Bundle.main.bundleIdentifier ?? "(none: running outside an app bundle)")")
        lines.append("Screen Recording permission: \(hasScreenRecording ? "granted" : "not granted")")
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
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
