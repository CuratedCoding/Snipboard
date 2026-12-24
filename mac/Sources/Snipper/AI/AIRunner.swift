#if arch(x86_64) || MODEL_AI
import AppKit
import Foundation
import Security

// MARK: - Settings and keys

extension Notification.Name { static let aiConfigChanged = Notification.Name("SnipBoardAIConfigChanged") }

/// The saved AI models and actions: ai.json next to the clipboard history. API keys are never in it.
final class AIStore {
    static let shared = AIStore()
    /// Another folder for tests and pictures (nothing real is read or changed).
    static var folderOverride: URL?
    static var folder: URL {
        folderOverride ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SnipBoard", isDirectory: true)
    }
    private var file: URL { Self.folder.appendingPathComponent("ai.json") }
    private let lock = NSLock()
    private var loaded: AIConfig?

    var config: AIConfig {
        lock.lock(); defer { lock.unlock() }
        if let c = loaded { return c }
        let c = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(AIConfig.self, from: $0) } ?? AIConfig()
        loaded = c
        return c
    }

    /// Changes the settings and saves them (main thread).
    func update(_ change: (inout AIConfig) -> Void) {
        var c = config
        change(&c)
        lock.lock(); loaded = c; lock.unlock()
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? e.encode(c).write(to: file, options: .atomic)
        NotificationCenter.default.post(name: .aiConfigChanged, object: nil)
    }
}

/// API keys, in the login keychain (one item per model).
enum AIKeys {
    private static func query(_ id: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "\(AppInfo.name) AI", kSecAttrAccount: "model-\(id)"]
    }
    private static func text(_ s: OSStatus) -> String { SecCopyErrorMessageString(s, nil) as String? ?? "error \(s)" }

    static func read(_ id: String) throws -> String {
        var q = query(id)
        q[kSecReturnData] = true
        var out: CFTypeRef?
        let s = SecItemCopyMatching(q as CFDictionary, &out)
        guard s == errSecSuccess, let d = out as? Data else { throw AIFailure(text(s)) }
        return String(decoding: d, as: UTF8.self)
    }
    static func write(_ id: String, _ key: String) throws {
        let d = [kSecValueData: Data(key.utf8)]
        var s = SecItemUpdate(query(id) as CFDictionary, d as CFDictionary)
        if s == errSecItemNotFound {
            var q = query(id)
            q[kSecValueData] = Data(key.utf8)
            q[kSecAttrLabel] = "\(AppInfo.name) AI key"
            s = SecItemAdd(q as CFDictionary, nil)
        }
        if s != errSecSuccess { throw AIFailure("The API key couldn't be saved in your keychain: \(text(s))") }
    }
    static func remove(_ id: String) { SecItemDelete(query(id) as CFDictionary) }
}

// MARK: - Network

/// One HTTP request whose reply is read piece by piece, with our own two limits: how long to wait for the first real
/// token, and how long the reply may go quiet after that. (A connection kept open with no tokens counts as quiet.)
final class AIStream: NSObject, URLSessionDataDelegate {
    enum Piece { case status(Int), data(Data) }
    private let lock = NSLock()
    private var deadline: Date?
    private var continuation: AsyncThrowingStream<Piece, Error>.Continuation?

    /// `limit`: seconds until `extend` must be called (0 = no limit).
    func start(_ request: URLRequest, limit: Double) -> AsyncThrowingStream<Piece, Error> {
        extend(limit)
        var r = request
        r.timeoutInterval = 7 * 24 * 3600
        r.cachePolicy = .reloadIgnoringLocalCacheData
        let conf = URLSessionConfiguration.ephemeral
        conf.timeoutIntervalForResource = 7 * 24 * 3600
        let session = URLSession(configuration: conf, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: r)
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + 0.2, repeating: 0.2)
        return AsyncThrowingStream { c in
            continuation = c
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                self.lock.lock(); let late = self.deadline.map { $0 < Date() } ?? false; self.lock.unlock()
                if late { c.finish(throwing: NetProblem.silent) }
            }
            c.onTermination = { _ in timer.cancel(); task.cancel(); session.invalidateAndCancel() }
            timer.resume()
            task.resume()
        }
    }

    /// Something real arrived: allow another `seconds` (0 = no limit).
    func extend(_ seconds: Double) {
        lock.lock(); deadline = seconds > 0 ? Date().addingTimeInterval(seconds) : nil; lock.unlock()
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        continuation?.yield(.status((r as? HTTPURLResponse)?.statusCode ?? 0))
        completionHandler(.allow)
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) { continuation?.yield(.data(data)) }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        if let e { continuation?.finish(throwing: NetProblem(e)) } else { continuation?.finish() }
    }
    /// A reply that sends us to another computer isn't followed: it would get the text (and the API key) instead.
    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(newRequest.url?.host == task.originalRequest?.url?.host ? newRequest : nil)
    }

    /// A short request, read whole.
    static func probe(_ url: String, key: String, limit: Double) async -> AIRules.Probe {
        var p = AIRules.Probe()
        guard let u = URL(string: url) else { p.problem = .noSuchHost; return p }
        do {
            for try await piece in AIStream().start(AIRules.authorized(u, key: key), limit: limit) {
                switch piece {
                case .status(let s): p.status = s
                case .data(let d): if p.body.count < 4 << 20 { p.body.append(d) }
                }
            }
        } catch { p.problem = NetProblem(error) }
        return p
    }
}

/// A model file's download, straight to disk.
final class AIDownload: NSObject, URLSessionDataDelegate {
    private let out: FileHandle, expected: Int64, progress: (Double) -> Void
    private var done: Int64 = 0, last = Date.distantPast
    private var problem: Error?
    private var finish: CheckedContinuation<Void, Error>?

    private init(out: FileHandle, expected: Int64, progress: @escaping (Double) -> Void) {
        self.out = out; self.expected = expected; self.progress = progress
    }

    static func run(_ url: URL, to file: URL, expected: Int64, progress: @escaping (Double) -> Void) async throws {
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw AIFailure("Couldn't write \(file.path).") }
        let d = AIDownload(out: try FileHandle(forWritingTo: file), expected: expected, progress: progress)
        let conf = URLSessionConfiguration.ephemeral
        conf.timeoutIntervalForRequest = 60      // nothing arriving for a minute
        conf.timeoutIntervalForResource = 24 * 3600
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: conf, delegate: d, delegateQueue: q)
        defer { session.invalidateAndCancel(); try? d.out.close() }
        let task = session.dataTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in d.finish = c; task.resume() }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let code = (r as? HTTPURLResponse)?.statusCode ?? 0
        if code != 200 { problem = AIFailure("The download didn't start: the server answered \(code). Try again later.") }
        completionHandler(code == 200 ? .allow : .cancel)
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do { try out.write(contentsOf: data) } catch {
            problem = AIFailure("The model couldn't be saved: \(error.localizedDescription)")
            dataTask.cancel()
            return
        }
        done += Int64(data.count)
        if done > expected { problem = AIFailure("The download was larger than it should be, so it was stopped."); dataTask.cancel(); return }
        if Date().timeIntervalSince(last) > 0.25 { last = Date(); progress(Double(done) / Double(expected)) }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        if let e = problem ?? e { finish?.resume(throwing: e) } else { finish?.resume() }
        finish = nil
    }
}

// MARK: - Requests

/// Runs requests over a chain of models: the chosen one first, then the backups for models that can't be reached.
@MainActor
enum AIRunner {
    enum Phase: String { case connecting, loading, thinking, writing }
    struct Progress { var phase: Phase; var preview = ""; var model = "" }
    struct Answer { var text: String; var note = ""; var model = ""; var calls: [TileTools.Call] = [] }
    typealias Report = (Progress) -> Void

    /// What a server has refused since SnipBoard started, by address and model; later requests leave those out.
    private static var refused: [String: (thinking: Bool, sampling: Bool)] = [:]

    /// Finds out what's at `base` (an address from `normalizeEndpoint`).
    static func detect(_ base: String, key: String) async -> AIRules.Detection {
        let urls = AIRules.probeURLs(base)
        let probes = await withTaskGroup(of: (Int, AIRules.Probe).self) { g in
            for (i, u) in urls.enumerated() { g.addTask { (i, await AIStream.probe(u, key: key, limit: 4)) } }
            var out = [AIRules.Probe](repeating: .init(), count: urls.count)
            for await (i, p) in g { out[i] = p }
            return out
        }
        return AIRules.detect(base: base, probes: probes)
    }

    /// Applies `instruction` to `text` with the first model in `chain` that can be used.
    /// `picture`: the tile is a picture, and `text` is what was read from it (it may be empty). The built-in model that
    /// can see gets the picture itself; the others get the text.
    static func transform(chain: [AIProfile], instruction: String, text: String, temperature: Double, picture: CGImage? = nil, key: String? = nil, report: @escaping Report) async throws -> Answer {
        // The main model if it can see; or, for a picture without text, the first backup that can.
        let seer = picture == nil ? nil : (text.isEmpty ? chain : Array(chain.prefix(1))).first { $0.isBuiltin && BuiltinModel.eyes($0.model) != nil }
        let sees = seer != nil
        if picture != nil, text.isEmpty, !sees { throw AIFailure("No text was found in this picture. To ask about what it shows, use the built-in model Qwen3.5 0.8B (Settings).") }
        let (p, k, skipped) = try await firstReady(seer.map { [$0] } ?? chain, characters: sees ? 0 : text.count, extra: sees ? 1400 : 0, sees: sees, key: key, report: report)
        let r: Reply
        if sees, let png = picture.flatMap(Self.smallPNG) {
            r = try await ask(p, key: k, instruction: instruction, text: "", temperature: AIRules.exact, system: AIRules.pictureInstructions, user: "INSTRUCTION: \(instruction)", picture: png, report: report)
        } else {
            r = try await ask(p, key: k, instruction: instruction, text: text, temperature: temperature, system: picture == nil ? nil : AIRules.pictureTextInstructions, report: report)
        }
        if r.answer.isEmpty {
            throw AIFailure(r.thinkingChars > 0 ? "The model only thought and gave no answer. Try again, or set Thinking to Off in the model's setup (Settings)."
                : r.cutOff ? "The answer reached the length limit before any text came." : "The model returned nothing. Try rewording the request.")
        }
        var notes = r.notes
        if let s = skipped.first { notes.insert("\u{201C}\(s)\u{201D} couldn't be used, so \u{201C}\(p.name)\u{201D} answered.", at: 0) }
        return Answer(text: r.answer, note: notes.joined(separator: " "), model: p.name)
    }

    /// A request about the look of the text: the model calls the writing tools and SnipBoard carries them out. A model
    /// that can't use tools (or answers with text anyway) rewrites the text as usual, and the note says so.
    @MainActor
    static func format(chain: [AIProfile], instruction: String, editor: TileEditor, text: String, temperature: Double, key: String? = nil, report: @escaping Report) async throws -> Answer {
        if let calls = editor.applyPlainly(), editor.drawings.isEmpty {
            if editor.done.isEmpty { throw AIFailure(editor.notes.isEmpty ? "Nothing changed. Try rewording the request." : editor.notes.joined(separator: " ")) }
            return Answer(text: editor.plainWords, note: editor.notes.joined(separator: " "), calls: calls)
        }
        // A new picture needs the picture server, not the model.
        if let subject = editor.drawings.first, AIStore.shared.config.pictures != nil || chain.allSatisfy(\.isBuiltin) {
            guard let server = AIStore.shared.config.pictures else { throw AIFailure(noPictures) }
            report(Progress(phase: .writing, preview: "Making \(TileDrawing.describe(subject))\u{2026}"))
            editor.add(picture: try await server.draw(subject, key: try server.key))
            return Answer(text: editor.plainWords)
        }
        if let two = editor.rewriteThenLook {
            let r = try await transform(chain: chain, instruction: two.rewrite, text: text, temperature: temperature, key: key, report: report)
            editor.replaceWords(r.text)
            let calls = editor.applyPlainly(two.look) ?? []
            return Answer(text: editor.plainWords, note: ([r.note] + editor.notes).filter { !$0.isEmpty }.joined(separator: " "), model: r.model, calls: calls)
        }
        editor.startAgain()
        let able = chain.filter { !$0.isBuiltin || BuiltinModel.entry($0.model)?.formats != false }
        guard !able.isEmpty else { throw AIFailure("\u{201C}\(chain[0].name)\u{201D} can only do plainly worded changes, such as \u{201C}make it bold\u{201D} or \u{201C}underline Saturday\u{201D}. For this one, use Qwen3 1.7B or a model on a server (Settings).") }
        // The list of tools is about 1,100 tokens.
        let (p, k, skipped) = try await firstReady(able, characters: text.count, extra: 1200, key: key, report: report)
        var notes = skipped.first.map { ["\u{201C}\($0)\u{201D} couldn't be used, so \u{201C}\(p.name)\u{201D} answered."] } ?? []
        let id = "\(p.endpoint) \(p.model)"
        if !withoutTools.contains(id) {
            do {
                let r = try await ask(p, key: k, instruction: instruction, text: text, temperature: min(temperature, AIRules.exact), tools: true, report: report)
                notes += r.notes
                if !r.calls.isEmpty {
                    editor.apply(r.calls)
                    for subject in editor.drawings {
                        if let server = AIStore.shared.config.pictures {
                            report(Progress(phase: .writing, preview: "Making \(TileDrawing.describe(subject))\u{2026}", model: p.name))
                            do { editor.add(picture: try await server.draw(subject, key: try server.key)) }
                            catch let e as AIFailure { editor.addNote(e.message) }
                        } else if p.isBuiltin {     // tested 2026-12-18: neither built-in model can draw
                            editor.addNote(noPictures)
                        } else {
                            let d = try await ask(p, key: k, instruction: "", text: "", temperature: temperature, system: TileDrawing.instructions, user: TileDrawing.request(subject), report: report)
                            if let img = TileDrawing.image(from: d.answer) { editor.add(picture: img) }
                            else { editor.addNote("\u{201C}\(p.name)\u{201D} couldn't make \(TileDrawing.describe(subject)). Try something simpler, or add a picture server in Settings.") }
                        }
                    }
                    notes += editor.notes
                    if editor.done.isEmpty { throw AIFailure(notes.isEmpty ? "The model didn't change anything. Try rewording the request." : notes.joined(separator: " ")) }
                    return Answer(text: editor.plainWords, note: notes.joined(separator: " "), model: p.name, calls: r.calls)
                }
                guard !r.answer.isEmpty else { throw AIFailure("The model returned nothing. Try rewording the request.") }
                editor.replaceWords(r.answer)
                notes.append("The model wrote text instead of using the formatting tools, so check the words.")
                return Answer(text: r.answer, note: notes.joined(separator: " "), model: p.name)
            } catch is NoTools { withoutTools.insert(id) }
        }
        let r = try await ask(p, key: k, instruction: instruction, text: text, temperature: temperature, report: report)
        guard !r.answer.isEmpty else { throw AIFailure("The model returned nothing. Try rewording the request.") }
        editor.replaceWords(r.answer)
        notes.append("\u{201C}\(p.name)\u{201D} can't use formatting tools, so only the words could change.")
        return Answer(text: r.answer, note: notes.joined(separator: " "), model: p.name)
    }

    /// The picture as the model gets it: at most 1,000 points a side (more only takes longer).
    private static func smallPNG(_ img: CGImage) -> Data? {
        let k = min(1, 1000 / CGFloat(max(img.width, img.height))), w = max(1, Int(CGFloat(img.width) * k)), h = max(1, Int(CGFloat(img.height) * k))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.interpolationQuality = .high
        c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    /// The server or model refused the list of tools.
    private static let noPictures = "The built-in models can't draw. Add a picture server in Settings to make new pictures."
    private struct NoTools: Error {}
    private static var withoutTools: Set<String> = []

    /// The Test button: a real rewrite with this model, and whether its thinking switch works. Returns the verdict.
    static func test(_ profile: AIProfile, key: String?, report: @escaping Report) async throws -> String {
        let (p, k, _) = try await firstReady([profile], characters: AIRules.testText.count, key: key, report: report)
        let r = try await ask(p, key: k, instruction: AIRules.testInstruction, text: AIRules.testText, temperature: AIRules.balanced, report: report)
        let thought = AIRules.secondsWords(r.thoughtSeconds)
        if r.answer.isEmpty {
            throw AIFailure(r.thinkingChars > 0 ? "It answered, but only with thinking (\(thought) of it) and no reply. Set Thinking to Off, or allow it more time."
                : "It answered, but with no text at all. Check that the model is a chat model.")
        }
        var m = "It works. \(AIRules.engineTitle(p.engine)) answered in \(AIRules.secondsWords(r.totalSeconds))"
        let switchSent = p.thinking == "off" && !r.switchRefused
        if r.thinkingChars > 0 {
            if switchSent {
                m += ", but it still thought for \(thought) even though Thinking is Off, so the off switch didn't work for this model."
                if let h = AIRules.familyHint(model: p.model, engine: p.engine) { m += " " + h.text }
                return ([m] + r.notes).joined(separator: " ")
            }
            m += " (it thought for \(thought) first)."
        } else if switchSent {
            // It didn't think. Was that the switch, or doesn't this model think anyway? A second run without the
            // switch, stopped as soon as it shows which, tells.
            m += " with thinking off."
            var q = p
            q.thinking = "default"
            report(Progress(phase: .connecting, model: p.name))
            if let second = try? await ask(q, key: k, instruction: AIRules.testInstruction, text: AIRules.testText, temperature: AIRules.balanced, untilClear: true, report: { _ in }) {
                m += second.thinkingChars > 0 ? " Without the switch this model thinks before answering, so the switch saves that time."
                    : " This model doesn't think on its own, so the switch makes no difference to it."
            }
            try Task.checkCancellation()
        } else {
            m += "."
        }
        let line = r.answer.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return ([m] + r.notes + ["Its rewrite: \u{201C}\(line.prefix(60))\(line.count > 60 ? "…" : "")\u{201D}"]).joined(separator: " ")
    }

    // MARK: Finding a model that can be used

    private static func firstReady(_ chain: [AIProfile], characters: Int, extra: Int = 0, sees: Bool = false, key: String?, report: Report) async throws -> (AIProfile, String, [String]) {
        var skipped: [(name: String, why: String)] = []
        for var p in chain {
            try Task.checkCancellation()
            report(Progress(phase: .connecting, model: p.name))
            do {
                if p.isBuiltin {
                    let k = try await startBuiltin(&p, characters: characters, extra: extra, sees: sees, report: report)
                    return (p, k, skipped.map(\.name))
                }
                var k = key ?? ""
                if key == nil, p.hasKey {
                    do { k = try AIKeys.read(p.id) } catch { throw AIFailure("Its API key couldn't be read from your keychain: \(error.localizedDescription)") }
                }
                // Anything the server answers (even an error page) means it can be reached.
                let probe = await AIStream.probe(AIRules.reachabilityURL(p), key: k, limit: 4)
                try Task.checkCancellation()
                if let problem = probe.problem, probe.status == 0 { throw AIFailure(AIRules.connectionProblem(p.endpoint, problem, status: 0, body: Data())) }
                return (p, k, skipped.map(\.name))
            } catch let f as AIFailure {
                skipped.append((p.name, f.message))
            }
        }
        guard let first = skipped.first else { throw AIFailure("There's no model to use yet. Add one in Settings.") }
        var m = "\u{201C}\(first.name)\u{201D} can't be used. \(first.why)"
        if skipped.count > 1 {
            m += " The backup model\(skipped.count > 2 ? "s" : "") \(skipped.dropFirst().map { "\u{201C}\($0.name)\u{201D}" }.joined(separator: ", ")) couldn't be used either."
        }
        throw AIFailure(m)
    }

    /// Starts the helper program (or reuses it) and waits until it's ready. Returns its key.
    private static func startBuiltin(_ p: inout AIProfile, characters: Int, extra: Int, sees: Bool, report: Report) async throws -> String {
        if characters > BuiltinModel.maxCharacters {
            throw AIFailure("The text is too long for it: the built-in model takes up to 4,000 characters (about a page). Use a model on a server for long texts, or copy part of the text.")
        }
        guard let file = BuiltinModel.file(p.model), BuiltinModel.isDownloaded(p.model) else {
            let dir = BuiltinModel.folder(for: p.model)
            if AIStore.shared.config.modelFolders[p.model] != nil, !FileManager.default.fileExists(atPath: dir.path) {
                throw AIFailure("Its model's folder can't be found (\(dir.path)). If it's on a drive that isn't connected, connect it; or download the model again in Settings.")
            }
            throw AIFailure(BuiltinModel.entry(p.model) == nil ? "Its model file isn't there any more. Choose it again in Settings." : "Its model isn't downloaded yet. Download it in Settings.")
        }
        let (port, key) = try BuiltinServer.shared.ensure(file, context: BuiltinModel.context(for: characters, extra: extra), eyes: sees ? BuiltinModel.eyes(p.model) : nil)
        p.endpoint = "http://127.0.0.1:\(port)/v1"
        let started = Date()
        while true {
            let probe = await AIStream.probe(AIRules.reachabilityURL(p), key: key, limit: 2)
            try Task.checkCancellation()
            if probe.status == 200 { BuiltinServer.shared.touch(); return key }
            try BuiltinServer.shared.checkAlive()
            if p.firstReplySecs > 0, Date().timeIntervalSince(started) > Double(p.firstReplySecs) {
                throw AIFailure("It didn't finish loading the model within \(AIRules.durationWords(p.firstReplySecs)).")
            }
            report(Progress(phase: .loading, model: p.name))
            try await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    // MARK: One request

    private struct Reply {
        var answer = "", thinkingChars = 0, cutOff = false, switchRefused = false
        var thoughtSeconds = 0.0, totalSeconds = 0.0
        var notes: [String] = []
        var calls: [TileTools.Call] = []
    }

    /// Sends the request and reads the answer. `untilClear`: stop once it shows whether the model thinks first.
    private static func ask(_ p: AIProfile, key: String, instruction: String, text: String, temperature: Double, untilClear: Bool = false, tools: Bool = false,
                            system: String? = nil, user: String? = nil, picture: Data? = nil, report: Report) async throws -> Reply {
        let id = "\(p.endpoint) \(p.model)"
        var retried = false
        while true {
            let no = refused[id] ?? (false, false)
            let sampling = AIRules.Sampling(temperature: no.sampling ? nil : AIRules.clampTemperature(temperature), sendSwitch: !no.thinking)
            let (address, body) = AIRules.transformRequest(p, key: key, instruction: instruction, text: text, sampling: sampling, tools: tools, system: system, user: user, picture: picture)
            guard let url = URL(string: address) else { throw AIFailure("The address of \u{201C}\(p.name)\u{201D} isn't valid.") }
            var request = AIRules.authorized(url, key: key)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])

            var reader = AIStreamReader(ollama: p.engine == "ollama")
            var status = 0, problem: NetProblem?
            let started = Date()
            var firstToken: Date?, firstAnswer: Date?, lastReport = Date.distantPast
            let http = AIStream()
            do {
                for try await piece in http.start(request, limit: Double(p.firstReplySecs)) {
                    switch piece {
                    case .status(let s): status = s
                    case .data(let d):
                        guard reader.feed(d) else { break }
                        http.extend(Double(p.quietSecs))
                        let now = Date()
                        firstToken = firstToken ?? now
                        if firstAnswer == nil, !reader.isThinking { firstAnswer = now }
                        if p.isBuiltin {
                            BuiltinServer.shared.touch()
                            if BuiltinModel.looping(reader.content) {
                                throw AIFailure("The built-in model got stuck repeating itself, so it was stopped. Try again, or word the request differently.")
                            }
                        }
                        if now.timeIntervalSince(lastReport) > 0.15 {
                            lastReport = now
                            report(Progress(phase: reader.isThinking ? .thinking : .writing, preview: reader.preview, model: p.name))
                        }
                    }
                    if reader.error != nil { break }
                    if untilClear, reader.thinkingChars > 0 || AIRules.clean(reader.content).count >= 20 { break }
                }
            } catch let n as NetProblem { problem = n }
            try Task.checkCancellation()
            reader.finish()

            if tools, status == 400 || status == 404 || status == 422 || status == 500 || status == 501,
               (reader.error ?? reader.other).range(of: #"\btools?\b|tool_choice|function call"#, options: [.regularExpression, .caseInsensitive]) != nil { throw NoTools() }

            // A "bad request" naming the thinking switch or the sampling settings: try once more without them, and
            // leave them out for this model from now on.
            if status == 400, !retried {
                let parts = AIRules.rejectedParts(reader.error ?? reader.other)
                let thinking = parts.thinking && p.thinking != "default"
                if thinking || parts.sampling {
                    refused[id] = (no.thinking || thinking, no.sampling || parts.sampling)
                    retried = true
                    continue
                }
            }
            if problem == .silent {
                throw AIFailure(firstToken == nil
                    ? "\u{201C}\(p.name)\u{201D} didn't start answering within \(AIRules.durationWords(p.firstReplySecs)). It may still be loading the model, or be busy. You can give it longer in its setup (Wait for the first reply)."
                    : "\u{201C}\(p.name)\u{201D} went quiet for \(AIRules.durationWords(p.quietSecs)) \(reader.isThinking ? "while thinking" : "partway through its answer"), so it was stopped. You can allow longer pauses in its setup (Stop if it goes quiet for).")
            }
            if let e = reader.error { throw AIFailure(serverProblem(p, status: status == 200 ? 500 : status, e)) }
            if let problem {
                throw AIFailure(reader.content.isEmpty ? AIRules.connectionProblem(p.endpoint, problem, status: status, body: Data())
                                : "The connection to \(AIRules.host(p.endpoint)) was lost before the answer was finished.")
            }
            if status / 100 != 2 { throw AIFailure(serverProblem(p, status: status, AIRules.serverErrorText(Data(reader.other.utf8)))) }

            var r = Reply()
            r.answer = AIRules.clean(reader.content)
            r.calls = reader.calls
            if p.isBuiltin { r.answer = BuiltinModel.trimLineEnds(r.answer) }
            r.thinkingChars = reader.thinkingChars
            r.cutOff = reader.cutOff
            r.totalSeconds = Date().timeIntervalSince(started)
            if reader.thinkingChars > 0, let t = firstToken { r.thoughtSeconds = (firstAnswer ?? Date()).timeIntervalSince(t) }
            r.switchRefused = refused[id]?.thinking ?? false
            if retried, r.switchRefused { r.notes.append("\(AIRules.engineTitle(p.engine)) didn't accept the thinking switch, so it was sent without it.") }
            if r.cutOff { r.notes.append("The answer reached the length limit, so it may be cut short.") }
            return r
        }
    }

    private static func serverProblem(_ p: AIProfile, status: Int, _ server: String) -> String {
        let l = server.lowercased()
        if l.contains("not found"), l.contains("model") || status == 404 {
            return "\(AIRules.host(p.endpoint)) doesn't have the model \u{201C}\(p.model)\u{201D}. Pick another one in the model's setup (Settings)."
        }
        if status == 400, p.thinking != "default", AIRules.rejectedParts(server).thinking {
            return "\u{201C}\(p.name)\u{201D} didn't accept the thinking switch (\(server)). Change the switch in the model's setup (Settings), or set Thinking to \u{201C}Model default\u{201D}."
        }
        let body = server.isEmpty ? Data() : (try? JSONSerialization.data(withJSONObject: ["error": server])) ?? Data()
        return AIRules.connectionProblem(p.endpoint, nil, status: status, body: body)
    }
}
#endif
