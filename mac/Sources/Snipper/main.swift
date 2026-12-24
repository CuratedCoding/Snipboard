import AppKit

// Command line:
//   --screenshot <file.png> [--state landing|record|settings|editor|toolbar|extractor|modemenu|delaymenu|moremenu]
//        start normally, draw ~120 frames, save the window's picture and exit (used for checking).
//   --diagnose   print permission, display and shortcut diagnostics and exit.
let args = CommandLine.arguments

func argValue(_ flag: String) -> String? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return args[i + 1]
}

#if arch(x86_64) || MODEL_AI
AICommandLine.runIfAsked()
#else
if args.contains(where: { $0.hasPrefix("--ai-") }) { print("This version uses Apple Intelligence."); exit(2) }
#endif

let app = NSApplication.shared

// --make-icon <folder.iconset>: writes the app icon at every size macOS needs (for iconutil).
if let dir = argValue("--make-icon") {
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let px = base * scale
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { continue }
            NSGraphicsContext.saveGraphicsState()
            let g = NSGraphicsContext(bitmapImageRep: rep)!
            NSGraphicsContext.current = g
            // Flip so the 16-unit artwork (top-left origin) draws upright.
            g.cgContext.translateBy(x: 0, y: CGFloat(px))
            g.cgContext.scaleBy(x: 1, y: -1)
            AppIconArt.drawTile(in: NSRect(x: 0, y: 0, width: px, height: px))
            NSGraphicsContext.restoreGraphicsState()
            let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
    }
    print("icon written to \(dir)")
    exit(0)
}

// --link <snipper:...>: show how a launch link is understood (no capture is started).
if let s = argValue("--link") {
    guard let url = URL(string: s) else { print("not a link"); exit(1) }
    switch CaptureLink.parse(url) {
    case .success(let l): print("kind=\(l.kind.rawValue) textExtractor=\(l.textExtractor) mode=\(l.mode?.rawValue ?? "-") delay=\(l.delay) liveAnnotation=\(l.liveAnnotation)")
    case .failure(let e): print(e)
    }
    exit(0)
}

// --login-item-test: register as a login item, report macOS's answer, then unregister again.
if args.contains("--login-item-test") {
    let on = LoginItem.set(true)
    print("register: \(on ?? "ok") -> enabled=\(LoginItem.isEnabled) needsApproval=\(LoginItem.needsApproval)")
    let off = LoginItem.set(false)
    print("unregister: \(off ?? "ok") -> enabled=\(LoginItem.isEnabled)")
    exit(0)
}

// --login-item on|off|status: turn "Open SnipBoard when you sign in" on or off for this copy of the app.
if let v = argValue("--login-item") {
    if v == "on" || v == "off" {
        AppSettings.shared.openAtLogin = (v == "on")
        AppSettings.shared.loginItemConfigured = true
        print("set \(v): \(LoginItem.set(v == "on") ?? "ok")")
    }
    print("enabled=\(LoginItem.isEnabled) needsApproval=\(LoginItem.needsApproval) signedInAgo=\(LoginItem.secondsSinceSignIn.map { Int($0) } ?? -1)s app=\(Bundle.main.bundlePath)")
    exit(0)
}

// --clipboard-selftest: clipboard storage/ordering/search/selection/monitoring checks on a private pasteboard.
if args.contains("--clipboard-selftest") {
    exit(ClipSelfTest.run() ? 0 : 1)
}

#if !(arch(x86_64) || MODEL_AI)
// --format <instruction> < text: the AI's writing tools with Apple's model; prints the calls and the result as JSON.
if let request = argValue("--format") {
    let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .newlines)
    Task { @MainActor in
        let ed = TileEditor(text: text, request: request), t = Date()
        do {
            if args.contains("--plain") {       // what SnipBoard understands without a model
                let calls = ed.applyPlainly()
                ed.printResult(calls: calls, note: calls == nil ? "needs a model" : ed.notes.joined(separator: " "), seconds: Date().timeIntervalSince(t))
            } else if ed.isForTools {
                let calls = try await ClipWriter.format(request: request, on: text, editor: ed)
                ed.printResult(calls: calls, note: ed.notes.joined(separator: " "), seconds: Date().timeIntervalSince(t))
            } else {
                ed.replaceWords(try await ClipWriter.run(request: request, on: text))
                ed.printResult(calls: nil, note: "", seconds: Date().timeIntervalSince(t))
            }
            if let dir = argValue("--save"), let d = ed.snapshot().data(.rtfd) ?? ed.snapshot().data(.rtf) { try d.write(to: URL(fileURLWithPath: dir)) }
            exit(0)
        } catch { print("{\"error\": \"\(ClipWriter.message(for: error))\"}"); exit(1) }
    }
    RunLoop.main.run()
}
#endif

// --scroll-selftest: scrolling-capture joining checks on made-up pages.
if args.contains("--scroll-selftest") {
    exit(ScrollSelfTest.run() ? 0 : 1)
}

if args.contains("--diagnose") {
    HotkeyManager.shared.registerAll()
    print(Permissions.diagnostics())
    exit(0)
}

// --ocr <image> [--scale 1|2] [--technical] [--single-line] [--table]: run Text Extractor's recognition on a file.
if let path = argValue("--ocr") {
    AppSettings.ephemeralSuite = "snipboard.ocr.\(ProcessInfo.processInfo.processIdentifier)"
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { print("cannot read \(path)"); exit(1) }
    let technical = args.contains("--technical")
    let mode: OCRMode = args.contains("--table") ? .table : args.contains("--single-line") ? .singleLine : .region
    let sem = DispatchSemaphore(value: 0)
    Task.detached {
        let lines = (try? await OCREngine.recognize(img, technical: technical, sourceScale: CGFloat(Double(argValue("--scale") ?? "2") ?? 2))) ?? []
        print(OCREngine.format(lines, mode: mode, technical: technical))
        sem.signal()
    }
    sem.wait()
    UserDefaults.standard.removePersistentDomain(forName: AppSettings.ephemeralSuite!)
    exit(0)
}

// --clipboard [--clipboard-store <dir>]: a test session with clipboard history on (setting unchanged); the
// floating panel opens at launch. --clipboard-store keeps that session's history in another folder.
if args.contains("--clipboard") {
    ClipboardFeature.shared.testMode = true
    if let dir = argValue("--clipboard-store") { ClipStore.rootOverride = URL(fileURLWithPath: dir, isDirectory: true) }
}

// --scroll-livetest [--events]: a real scrolling capture of a test window (see ScrollLiveTest).
if args.contains("--scroll-livetest") {
    setvbuf(stdout, nil, _IOLBF, 0)
    AppSettings.ephemeralSuite = "snipboard.scrolltest.\(ProcessInfo.processInfo.processIdentifier)"
    app.setActivationPolicy(.accessory)
    let t = ScrollLiveTest()
    app.delegate = t
    app.run()
}

// --scroll-webtest: a real scrolling capture of a web page in a web view (see WebScrollTest).
if args.contains("--scroll-webtest") {
    setvbuf(stdout, nil, _IOLBF, 0)
    AppSettings.ephemeralSuite = "snipboard.scrolltest.\(ProcessInfo.processInfo.processIdentifier)"
    app.setActivationPolicy(.accessory)
    let t = WebScrollTest()
    app.delegate = t
    app.run()
}

// --scroll-areatest: a real scrolling capture of a chosen part of the screen (see ScrollAreaTest).
if args.contains("--scroll-areatest") {
    setvbuf(stdout, nil, _IOLBF, 0)
    AppSettings.ephemeralSuite = "snipboard.scrolltest.\(ProcessInfo.processInfo.processIdentifier)"
    app.setActivationPolicy(.accessory)
    let t = ScrollAreaTest()
    app.delegate = t
    app.run()
}

// --settings-return-test: Settings goes back to where it was opened from (see SettingsReturnTest).
if args.contains("--settings-return-test") {
    setvbuf(stdout, nil, _IOLBF, 0)
    AppSettings.ephemeralSuite = "snipboard.settingstest.\(ProcessInfo.processInfo.processIdentifier)"
    ClipStore.rootOverride = FileManager.default.temporaryDirectory.appendingPathComponent("snipboard-settingstest-\(ProcessInfo.processInfo.processIdentifier)")
    app.setActivationPolicy(.accessory)
    let t = SettingsReturnTest()
    app.delegate = t
    app.run()
}

if let out = argValue("--screenshot") {
    if (argValue("--state") ?? "").hasPrefix("clipboard") || argValue("--state") == "mainclip" {
        ClipStore.rootOverride = FileManager.default.temporaryDirectory.appendingPathComponent("snipboard-shot-\(ProcessInfo.processInfo.processIdentifier)")
    }
    #if arch(x86_64) || MODEL_AI
    AIStore.folderOverride = FileManager.default.temporaryDirectory.appendingPathComponent("snipboard-shot-ai-\(ProcessInfo.processInfo.processIdentifier)")
    #endif
    app.setActivationPolicy(.accessory)
    let suite = "snipboard.screenshot.\(ProcessInfo.processInfo.processIdentifier)"
    UserDefaults.standard.removePersistentDomain(forName: suite)
    AppSettings.ephemeralSuite = suite
    let runner = ScreenshotRunner(output: out, state: argValue("--state") ?? "landing")
    app.delegate = runner
    app.run()
} else {
    let delegate = AppDelegate()
    app.delegate = delegate
    // Bundled app: Info.plist (LSUIElement) starts it without a Dock icon; the delegate shows one only
    // when the person opens the app. A bare binary has no Info.plist, so it needs a policy to show windows.
    app.setActivationPolicy(Bundle.main.bundleIdentifier == nil ? .regular : .accessory)
    app.run()
}
