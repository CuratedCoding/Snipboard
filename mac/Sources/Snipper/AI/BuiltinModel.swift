#if arch(x86_64) || MODEL_AI
import CryptoKit
import Foundation

/// The built-in model: a small model that runs on this Mac with no server to set up.
///
/// SnipBoard carries its own build of llama.cpp's server (ai-engine/build-engine.sh) and runs it as a hidden helper
/// program only while the built-in model is in use: started on the first request, listening on 127.0.0.1 only with a
/// one-time key, and stopped after `idleSeconds` without requests, which hands all its memory back. A crash in the
/// engine can't take SnipBoard down. Models are downloaded on first use and checked against their SHA-256.
enum BuiltinModel {
    struct Entry {
        let id, title, detail, file: String
        let url: URL
        let size: Int64
        let sha256: String
        /// A second file that lets the model see pictures, for models that can.
        var eyes: Part?
        /// Whether it's good enough with the writing tools (tests/format-test.py, 2026-12-18: 1.7B about 9 in 10, 0.8B 6 in 10).
        var formats = true
    }
    struct Part { let file: String, url: URL, size: Int64, sha256: String }

    static let catalog: [Entry] = [
        Entry(id: "qwen3-1.7b", title: "Qwen3 1.7B",
              detail: "The best small model in SnipBoard's tests. Needs about 2.5 GB of free memory while in use.",
              file: "Qwen3-1.7B-Q4_K_M.gguf",
              url: URL(string: "https://huggingface.co/ggml-org/Qwen3-1.7B-GGUF/resolve/main/Qwen3-1.7B-Q4_K_M.gguf")!,
              size: 1_282_439_264, sha256: "d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"),
        Entry(id: "qwen3.5-0.8b", title: "Qwen3.5 0.8B",
              detail: "Lighter and a little faster, but makes more mistakes when it writes, and only does plainly worded changes to fonts and styles. It can look at pictures and answer questions about them. Needs about 1.5 GB of free memory while in use.",
              file: "Qwen3.5-0.8B-Q4_0.gguf",
              url: URL(string: "https://huggingface.co/ggml-org/Qwen3.5-0.8B-GGUF/resolve/main/Qwen3.5-0.8B-Q4_0.gguf")!,
              size: 563_036_064, sha256: "57d1997790d1744fba5b40a7317df71ea5e2acee28c47e78f0cce39c0703f8cf",
              eyes: Part(file: "mmproj-Qwen3.5-0.8B-Q8_0.gguf",
                         url: URL(string: "https://huggingface.co/ggml-org/Qwen3.5-0.8B-GGUF/resolve/main/mmproj-Qwen3.5-0.8B-Q8_0.gguf")!,
                         size: 115_923_616, sha256: "6c956be1be0cedf25f0c0452c0ec3d084608a5207ffca064f28ced88ace4d84d"),
              formats: false),
    ]
    static func entry(_ id: String) -> Entry? { catalog.first { $0.id == id } }

    /// Longest text the built-in model takes (about a page): small models handle longer ones slowly and badly, so
    /// those go to the backups, or are refused with a message.
    static let maxCharacters = 4_000
    static let idleSeconds: TimeInterval = 300

    // MARK: Files

    static func modelsFolder() -> URL { AIStore.folder.appendingPathComponent("Models", isDirectory: true) }

    /// The folder a catalog model is (or will be) stored in.
    static func folder(for model: String) -> URL {
        AIStore.shared.config.modelFolders[model].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? modelsFolder()
    }
    static func file(_ model: String) -> URL? {
        if let e = entry(model) { return folder(for: model).appendingPathComponent(e.file) }
        return model.hasPrefix("/") ? URL(fileURLWithPath: model) : nil
    }
    static func isDownloaded(_ model: String) -> Bool {
        guard let f = file(model), let size = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.size] as? Int64 else { return false }
        return entry(model).map { $0.size == size } ?? true
    }
    /// The file that lets `model` see pictures, when it's been downloaded.
    static func eyes(_ model: String) -> URL? {
        guard isDownloaded(model), let e = entry(model)?.eyes else { return nil }
        let f = folder(for: model).appendingPathComponent(e.file)
        return (try? FileManager.default.attributesOfItem(atPath: f.path))?[.size] as? Int64 == e.size ? f : nil
    }
    /// What's still to download for a catalog model.
    static func missing(_ e: Entry, in dir: URL? = nil) -> [Part] {
        let dir = dir ?? folder(for: e.id)
        return ([Part(file: e.file, url: e.url, size: e.size, sha256: e.sha256)] + [e.eyes].compactMap { $0 }).filter {
            (try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent($0.file).path))?[.size] as? Int64 != $0.size
        }
    }
    static func title(_ model: String) -> String {
        entry(model)?.title ?? URL(fileURLWithPath: model).deletingPathExtension().lastPathComponent
    }
    /// Checks that a file is a GGUF model llama.cpp can load.
    static func checkFile(_ path: String) throws {
        guard let h = FileHandle(forReadingAtPath: path) else { throw AIFailure("The file can't be opened.") }
        defer { try? h.close() }
        guard (try? h.read(upToCount: 4)) == Data("GGUF".utf8) else {
            throw AIFailure("This isn't a GGUF model file. The built-in engine needs a model in GGUF format (a file ending in .gguf).")
        }
    }
    static func sizeText(_ n: Int64) -> String { n >= 1_000_000_000 ? String(format: "%.2f GB", Double(n) / 1e9) : String(format: "%.0f MB", Double(n) / 1e6) }

    private static func sha256(_ url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hash = SHA256()
        while let d = try autoreleasepool(invoking: { try h.read(upToCount: 4 << 20) }), !d.isEmpty { hash.update(data: d) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Downloads a catalog model into `folder` (nil: SnipBoard's own), checks it, and records where it is.
    static func download(_ model: String, to chosen: URL?, progress: @escaping (Double) -> Void) async throws -> String {
        guard let e = entry(model) else { throw AIFailure("SnipBoard doesn't know that model.") }
        let fm = FileManager.default
        let dir = chosen ?? modelsFolder()
        do { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        catch { throw AIFailure("Couldn't make the folder \(dir.path): \(error.localizedDescription)") }
        guard fm.isWritableFile(atPath: dir.path) else { throw AIFailure("\(AppInfo.name) isn't allowed to write in \(dir.path). Pick a folder of your own.") }
        let parts = missing(e, in: dir), total = parts.reduce(0) { $0 + $1.size }
        guard !parts.isEmpty else { return "It's already downloaded." }
        if let free = (try? fm.attributesOfFileSystem(forPath: dir.path))?[.systemFreeSize] as? Int64, free < total + 200_000_000 {
            throw AIFailure("There isn't enough free space: the model needs \(sizeText(total)), and \(sizeText(free)) is free in \(dir.path).")
        }
        var before: Int64 = 0
        for p in parts {
            let done = before
            try await fetch(p, to: dir) { f in progress((Double(done) + f * Double(p.size)) / Double(total)) }
            before += p.size
        }
        let own = dir.standardizedFileURL == modelsFolder().standardizedFileURL
        await MainActor.run { AIStore.shared.update { $0.modelFolders[model] = own ? nil : dir.path } }
        return "Downloaded and checked (\(sizeText(total)))."
    }

    private static func fetch(_ e: Part, to dir: URL, progress: @escaping (Double) -> Void) async throws {
        let fm = FileManager.default
        let dest = dir.appendingPathComponent(e.file), part = dir.appendingPathComponent(e.file + ".part")
        try? fm.removeItem(at: part)
        defer { try? fm.removeItem(at: part) }
        do { try await AIDownload.run(e.url, to: part, expected: e.size, progress: progress) }
        catch is CancellationError { throw CancellationError() }
        catch let f as AIFailure { throw f }
        catch {
            if Task.isCancelled { throw CancellationError() }
            throw AIFailure("The download didn't finish (\(error.localizedDescription)). Check the internet connection and try again.")
        }
        guard try await Task.detached(operation: { try sha256(part) }).value == e.sha256 else {
            throw AIFailure("The downloaded file was damaged (its checksum didn't match), so it was deleted. Try again.")
        }
        try Task.checkCancellation()
        try? fm.removeItem(at: dest)
        do { try fm.moveItem(at: part, to: dest) } catch { throw AIFailure("The model couldn't be saved: \(error.localizedDescription)") }
    }

    static func deleteDownload(_ model: String) throws {
        guard entry(model) != nil, let f = file(model) else { return }
        BuiltinServer.shared.stop(ifUsing: f)
        if let eyes = eyes(model) { try? FileManager.default.removeItem(at: eyes) }
        do { try FileManager.default.removeItem(at: f) } catch { throw AIFailure("The model couldn't be deleted: \(error.localizedDescription)") }
    }

    // MARK: Limits

    /// The answer's length limit (tokens): room for a translation or JSON of the text, and a stop for a model that
    /// repeats itself. A token is rarely less than 3 characters of English.
    static func outputCap(_ chars: Int) -> Int { min(max(2 * (chars / 3 + 1) + 128, 512), 2048) }
    /// The context to start the helper with: the smallest that fits the text (memory grows with it).
    /// `extra`: tokens of a list of tools.
    static func context(for chars: Int, extra: Int = 0) -> Int {
        let need = chars / 3 + 1 + 400 + extra + outputCap(chars)
        return need <= 2048 ? 2048 : extra == 0 || need <= 4096 ? 4096 : 8192
    }

    /// Small models sometimes end lines with two spaces (a Markdown line break): no use in a clipboard tile.
    static func trimLineEnds(_ s: String) -> String {
        s.components(separatedBy: "\n").map { l in
            var l = l[...]
            while l.last?.isWhitespace == true { l.removeLast() }
            return String(l)
        }.joined(separator: "\n")
    }

    /// True when the end of an answer is the same short piece over and over (a small model stuck in a loop).
    static func looping(_ text: String) -> Bool {
        let c = Array(text.suffix(240))
        for period in 1...60 {
            let span = max(period * 4, 120)     // at least 4 repeats, and at least 120 characters for short pieces
            guard c.count >= span else { continue }
            let t = c[(c.count - span)...]
            if t.allSatisfy({ $0.isWhitespace }) { continue }
            if (t.startIndex + period..<t.endIndex).allSatisfy({ t[$0] == t[$0 - period] }) { return true }
        }
        return false
    }
}

/// The helper program's life.
final class BuiltinServer {
    static let shared = BuiltinServer()
    private let lock = NSLock()
    private struct Running {
        let process: Process
        /// Held open while the helper should run. Closing it, or SnipBoard ending in any way, stops the helper.
        let lifeline: Pipe
        let port: Int, key: String, model: URL, eyes: URL?, context: Int, log: URL
        var lastUsed = Date()
    }
    private var running: Running?
    private var watchdog: DispatchSourceTimer?

    /// The engine inside the app; or the one named by SNIPBOARD_LLAMA_DIR, for tests.
    static var engine: URL? {
        let dir = ProcessInfo.processInfo.environment["SNIPBOARD_LLAMA_DIR"].map { URL(fileURLWithPath: $0) }
            ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers")
        let f = dir.appendingPathComponent("llama-server")
        return FileManager.default.isExecutableFile(atPath: f.path) ? f : nil
    }

    /// Makes sure the helper is running `model` with room for `context` tokens. Starting takes a moment: the caller
    /// waits for /health.
    /// `eyes`: the file that lets it see pictures, when the request has one.
    func ensure(_ model: URL, context: Int, eyes: URL? = nil) throws -> (port: Int, key: String) {
        lock.lock(); defer { lock.unlock() }
        if var r = running {
            if r.process.isRunning, r.model == model, r.context >= context, eyes == nil || r.eyes == eyes {
                r.lastUsed = Date(); running = r
                return (r.port, r.key)
            }
            end()
        }
        guard let engine = Self.engine else { throw AIFailure("This copy of \(AppInfo.name) doesn't include the built-in engine.") }
        let port = try Self.freePort()
        let key = UUID().uuidString
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("snipboard-builtin-engine.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        guard let out = FileHandle(forWritingAtPath: log.path) else { throw AIFailure("Couldn't write \(log.path).") }
        let p = Process(), lifeline = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The shell runs the engine and watches the lifeline: when it closes, the engine is asked to stop, then killed.
        p.arguments = ["-c", """
            exec 3<&0
            "$0" "$@" 3<&- </dev/null & e=$!
            (cat <&3 >/dev/null; kill $e; sleep 2; kill -9 $e) 2>/dev/null & w=$!
            exec 3<&-
            wait $e; s=$?
            kill $w 2>/dev/null
            exit $s
            """, engine.path, "-m", model.path, "--host", "127.0.0.1", "--port", "\(port)",
            // Flash attention made answers slower on a processor.
            "-c", "\(context)", "-np", "1", "--jinja", "-fa", "off"] + (eyes.map { ["--mmproj", $0.path] } ?? [])
        // The key goes in the environment: a program's arguments can be seen by others on the Mac.
        p.environment = ["PATH": "/usr/bin:/bin", "LLAMA_API_KEY": key, "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory()]
        p.standardInput = lifeline
        p.standardOutput = out
        p.standardError = out
        do { try p.run() } catch { throw AIFailure("The built-in engine couldn't be started: \(error.localizedDescription)") }
        try? out.close()
        running = Running(process: p, lifeline: lifeline, port: port, key: key, model: model, eyes: eyes, context: context, log: log)
        if watchdog == nil {
            let t = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            t.schedule(deadline: .now() + 20, repeating: 20, leeway: .seconds(5))
            t.setEventHandler { [weak self] in self?.stopIfIdle() }
            t.resume()
            watchdog = t
        }
        return (port, key)
    }

    /// Throws the reason when the helper has stopped.
    func checkAlive() throws {
        lock.lock(); defer { lock.unlock() }
        guard let r = running else { throw AIFailure("The built-in engine isn't running.") }
        if r.process.isRunning { return }
        end()
        let lines = ((try? String(contentsOf: r.log, encoding: .utf8)) ?? "").split(separator: "\n").suffix(60).map(String.init)
        let errors = lines.filter { $0.contains("error") || $0.contains("failed") }.suffix(2)
        let why = String((errors.isEmpty ? lines.last ?? "" : errors.joined(separator: " ")).prefix(300))
        throw AIFailure("The built-in engine stopped while loading the model" + (why.isEmpty ? "." : " (\(why))."))
    }

    /// A request is using the helper: it isn't idle.
    func touch() { lock.lock(); running?.lastUsed = Date(); lock.unlock() }

    func stop(ifUsing file: URL? = nil) {
        lock.lock(); defer { lock.unlock() }
        if let r = running, file == nil || r.model == file { end() }
    }

    private func stopIfIdle() {
        lock.lock(); defer { lock.unlock() }
        if let r = running, !r.process.isRunning || Date().timeIntervalSince(r.lastUsed) >= BuiltinModel.idleSeconds { end() }
        if running == nil { watchdog?.cancel(); watchdog = nil }
    }

    private func end() {
        try? running?.lifeline.fileHandleForWriting.close()
        running = nil
    }

    private static func freePort() throws -> Int {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(s) }
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, len) == 0 && getsockname(s, $0, &len) == 0 }
        }
        guard s >= 0, ok else { throw AIFailure("No free port on this Mac.") }
        return Int(UInt16(bigEndian: a.sin_port))
    }
}
#endif
