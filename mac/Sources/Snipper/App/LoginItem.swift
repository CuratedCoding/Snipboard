import AppKit
import CoreServices
import ServiceManagement

/// "Open SnipBoard when you sign in": registers the app as a login item with SMAppService so the
/// global shortcuts work right after signing in, without opening the app first. The Windows
/// original gets this from the system (Win + Shift + S always works); a Mac app must be running.
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    /// Turns the login item on or off; returns a message when macOS refused or needs approval.
    @discardableResult
    static func set(_ on: Bool) -> String? {
        do {
            if on {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            }
        } catch {
            NSLog("Login item \(on ? "register" : "unregister") failed: \(error)")
            return "macOS didn't allow this. Turn \(AppInfo.name) on in System Settings › General › Login Items."
        }
        if on && needsApproval {
            return "Approve \(AppInfo.name) in System Settings › General › Login Items."
        }
        return nil
    }

    static func openLoginItemsSettings() { SMAppService.openSystemSettingsLoginItems() }

    /// True when macOS started the app at sign-in (so it should stay in the background, ready for the
    /// shortcuts): either the launch says it's a login item, or the app started within a few minutes of signing
    /// in (macOS doesn't always mark login launches, and "reopen windows when logging back in" doesn't at all).
    static var launchedAtLogin: Bool {
        // --background: started hidden on purpose (after an update), as on Linux.
        if CommandLine.arguments.contains("--background") { return true }
        if launchMarkedAsLoginItem { return true }
        if let s = secondsSinceSignIn, s < signInWindow { return true }
        return false
    }

    /// How soon after signing in a launch still counts as "started with the Mac".
    static let signInWindow: TimeInterval = 300

    /// The launch event says macOS opened the app as a login item.
    static var launchMarkedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == AEEventID(kAEOpenApplication)
            && event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    /// Seconds since this user signed in at the Mac's screen (the newest "console" session), if known.
    static var secondsSinceSignIn: TimeInterval? {
        let me = NSUserName()
        var newest: TimeInterval?
        setutxent()
        while let e = getutxent() {
            guard e.pointee.ut_type == USER_PROCESS else { continue }
            let user = withUnsafeBytes(of: e.pointee.ut_user) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            let line = withUnsafeBytes(of: e.pointee.ut_line) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            guard user == me, line == "console" else { continue }
            let t = TimeInterval(e.pointee.ut_tv.tv_sec) + TimeInterval(e.pointee.ut_tv.tv_usec) / 1_000_000
            newest = max(newest ?? 0, t)
        }
        endutxent()
        return newest.map { Date().timeIntervalSince1970 - $0 }
    }

    /// Re-registers this copy of the app with Launch Services so Finder, Spotlight and the
    /// Applications folder pick up its current icon and name (fixes a stale, blank icon after
    /// installing over an older copy).
    static func refreshRegistration() {
        let url = Bundle.main.bundleURL
        guard url.pathExtension == "app" else { return }
        LSRegisterURL(url as CFURL, true)
    }
}
