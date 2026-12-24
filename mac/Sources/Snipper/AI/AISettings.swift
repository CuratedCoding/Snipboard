#if arch(x86_64) || MODEL_AI
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The AI cards in Settings, and the windows they open.
enum AISettings {
    static let firstCard = "AI button"

    static func cards(refresh: @escaping () -> Void) -> [NSView] {
        let s = AppSettings.shared, store = AIStore.shared, c = store.config
        var r: [NSView] = [SectionHeader("AI")]
        r.append(SettingsCard.toggle(firstCard, "Shows the AI button in the clipboard: describe a change to a tile's text, and the model you choose writes a new tile.",
                                     s.clipboardShowIntelligence) { s.clipboardShowIntelligence = $0; refresh() })
        for (i, p) in c.profiles.enumerated() {
            let ready = !p.isBuiltin || BuiltinModel.isDownloaded(p.model)
            r.append(SettingsCard.dropdown(p.name + (i == 0 ? " (main model)" : ""), p.summary + (ready ? "" : "\nIts model isn't downloaded yet."), value: "Options") { anchor in
                var items = [FluentMenuItem(glyph: .pen, title: "Edit…") { edit(p) }]
                if i > 0 {
                    items.append(FluentMenuItem(glyph: .sendToTop, title: "Make Main Model") {
                        store.update { c in c.profiles.removeAll { $0.id == p.id }; c.profiles.insert(p, at: 0) }
                    })
                }
                items.append(.separator)
                items.append(FluentMenuItem(glyph: .trash, title: "Remove…") { remove(p) })
                FluentMenu.show(items, below: anchor, alignLeft: false)
            })
        }
        r.append(SettingsCard.button("Add a model from a server", "Ollama, LM Studio or any OpenAI-compatible service: on this Mac, on another computer, or online. The tile's text is sent to the server you choose.",
                                     buttonTitle: "Add") { edit(nil) })
        if BuiltinServer.engine != nil {
            r.append(SettingsCard.button("Built-in model", "A small model that runs on this Mac with no server to set up. Nothing leaves this Mac. Best for short texts; slower than a good server.",
                                         buttonTitle: "Set up") { AIWindow.open("Built-in model", BuiltinSetupView(existing: c.profiles.first { $0.isBuiltin })) })
        }
        r.append(SettingsCard.button("Picture server", c.pictures.map { "Makes new pictures in the AI box. " + [$0.model, AIRules.host($0.endpoint)].filter { !$0.isEmpty }.joined(separator: " on ") }
                                        ?? "Optional: makes new pictures when you ask the AI box for one, such as \u{201C}add a picture of a lighthouse\u{201D}.",
                                     buttonTitle: c.pictures == nil ? "Add" : "Edit") { AIWindow.open("Picture server", PictureServerView(existing: c.pictures)) })
        r.append(SettingsCard.dropdown("Saved actions", "Ready-made requests in the clipboard's AI box. The first nine also have \u{2318}1 to \u{2318}9.",
                                       value: c.actions.isEmpty ? "None" : "\(c.actions.count) action\(c.actions.count == 1 ? "" : "s")") { anchor in
            var items = c.actions.map { a in FluentMenuItem(glyph: nil, title: a.name) { AIWindow.open("Edit action", ActionView(action: a, isNew: false)) } }
            if !items.isEmpty { items.append(.separator) }
            items.append(FluentMenuItem(glyph: .add, title: "Add Action…") { AIWindow.open("New action", ActionView(action: AIAction(), isNew: true)) })
            FluentMenu.show(items, below: anchor, alignLeft: false)
        })
        // The same help page as the Linux version (help/ai-help.html, copied into the Intel app by make-app.sh).
        if let help = Bundle.main.url(forResource: "ai-help", withExtension: "html") {
            r.append(SettingsCard.button("Help with AI models", "Addresses for each kind of server, API keys, and how the thinking switches work.",
                                         buttonTitle: "Open help") { NSWorkspace.shared.open(help) })
        }
        return r
    }

    private static func edit(_ p: AIProfile?) {
        if let p, p.isBuiltin { AIWindow.open("Built-in model", BuiltinSetupView(existing: p)) }
        else { AIWindow.open(p == nil ? "Add a model" : "Edit model", ServerSetupView(existing: p)) }
    }

    private static func remove(_ p: AIProfile) {
        let a = NSAlert()
        a.messageText = "Remove \u{201C}\(p.name)\u{201D}?"
        a.informativeText = p.isBuiltin && BuiltinModel.entry(p.model) != nil ? "The downloaded model file stays on this Mac. To delete it, use Set up next to Built-in model."
            : p.hasKey ? "Its API key is removed from your keychain too." : "You can add it again later."
        a.addButton(withTitle: "Remove")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if p.hasKey { AIKeys.remove(p.id) }
        AIStore.shared.update { c in
            c.profiles.removeAll { $0.id == p.id }
            for i in c.actions.indices where c.actions[i].model == p.id { c.actions[i].model = "" }
        }
    }
}

/// One setup window at a time.
enum AIWindow {
    private static var window: NSWindow?
    static func open(_ title: String, _ view: some View) {
        window?.close()
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = title
        w.styleMask = [.titled, .closable]
        w.appearance = NSAppearance(named: .aqua)
        w.isReleasedWhenClosed = false
        window = w
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    static func close() { window?.close(); window = nil }
}

// MARK: - Shared pieces
//
// (Each window's values are in an ObservableObject, not @State: in current SDKs @State is a macro whose plug-in only
// comes with Xcode, and SnipBoard has to build with Apple's command line tools alone.)

/// Runs one job for a window at a time (Detect, Test, Download) and shows how it went.
@MainActor
private final class AIJob: ObservableObject {
    @Published var busy = ""
    @Published var message = ""
    @Published var failed = false
    @Published var fraction: Double?
    private var task: Task<Void, Never>?

    func run(_ what: String, _ work: @escaping @MainActor () async throws -> String) {
        cancel()
        busy = what; message = ""; failed = false
        task = Task {
            do { let m = try await work(); if Task.isCancelled { return }; message = m } catch {
                if Task.isCancelled || error is CancellationError { return }
                message = error.localizedDescription; failed = true
            }
            busy = ""; fraction = nil
        }
    }
    func show(_ error: Error) { message = error.localizedDescription; failed = true }
    func cancel() { task?.cancel(); task = nil; busy = ""; fraction = nil }
}

private struct JobStatus: View {
    @ObservedObject var job: AIJob
    var body: some View {
        if !job.busy.isEmpty {
            HStack {
                if let f = job.fraction { ProgressView(value: f).frame(width: 160); Text("\(Int(f * 100))%").monospacedDigit() } else { ProgressView().controlSize(.small) }
                Text(job.busy).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { job.cancel() }
            }
        } else if !job.message.isEmpty {
            Text(job.message).foregroundStyle(job.failed ? Color.red : Color.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct LimitPicker: View {
    let title: String
    @Binding var value: Int
    var body: some View {
        Picker(title, selection: $value) {
            ForEach(AIRules.limitChoices.contains(value) ? AIRules.limitChoices : [value] + AIRules.limitChoices, id: \.self) { Text(AIRules.limitTitle($0)).tag($0) }
        }
    }
}

private func saveProfile(_ p: AIProfile) {
    AIStore.shared.update { c in
        if let i = c.profiles.firstIndex(where: { $0.id == p.id }) { c.profiles[i] = p } else { c.profiles.append(p) }
    }
}

// MARK: - A model on a server

private struct ServerSetupView: View {
    private final class Model: ObservableObject {
        @Published var p: AIProfile
        @Published var address: String
        @Published var key = ""
        @Published var models: [String] = []
        @Published var advanced = false
        init(_ p: AIProfile) { self.p = p; address = p.endpoint }
    }
    @StateObject private var m: Model
    private var p: AIProfile { get { m.p } nonmutating set { m.p = newValue } }
    private var address: String { get { m.address } nonmutating set { m.address = newValue } }
    private var key: String { get { m.key } nonmutating set { m.key = newValue } }
    private var models: [String] { get { m.models } nonmutating set { m.models = newValue } }
    @StateObject private var job = AIJob()
    private let isNew: Bool

    init(existing: AIProfile?) {
        _m = StateObject(wrappedValue: Model(existing ?? AIProfile()))
        isNew = existing == nil
    }

    /// The key to use now: the one typed, or the saved one (never sent to a different server than it was saved for).
    private func currentKey() throws -> String {
        if !key.isEmpty { return key }
        let same = (try? AIRules.normalizeEndpoint(address)).map { AIRules.host($0) == AIRules.host(p.endpoint) } ?? false
        return p.hasKey && same ? try AIKeys.read(p.id) : ""
    }

    private func detect() {
        job.run("Looking for the AI server…") {
            let base = try AIRules.normalizeEndpoint(address)
            let d = await AIRunner.detect(base, key: try currentKey())
            guard d.ok else { throw AIFailure(d.message) }
            try Task.checkCancellation()
            address = base
            // A switch the person wrote themselves is kept; an engine's own one follows the engine.
            if p.offSwitch.isEmpty || jsonObject(p.offSwitch).map({ NSDictionary(dictionary: $0) }) == jsonObject(AIRules.defaultOffSwitch(p.engine)).map({ NSDictionary(dictionary: $0) }) {
                p.offSwitch = AIRules.defaultOffSwitch(d.engine)
            }
            p.engine = d.engine
            models = d.models
            if p.model.isEmpty, let m = d.models.first { p.model = m }
            return d.message
        }
    }

    private func finished() throws -> AIProfile {
        var q = p
        q.endpoint = try AIRules.normalizeEndpoint(address)
        q.model = q.model.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.model.isEmpty { throw AIFailure("Choose a model: press Detect to list what the server has, or type the model's name.") }
        if jsonObject(q.offSwitch) == nil { throw AIFailure("The thinking off switch isn't valid JSON. Press Reset to go back to the engine's own.") }
        q.sanitize()
        return q
    }

    private func save() {
        do {
            var q = try finished()
            if !key.isEmpty { try AIKeys.write(q.id, key.trimmingCharacters(in: .whitespacesAndNewlines)); q.hasKey = true }
            saveProfile(q)
            job.cancel()
            AIWindow.close()
        } catch { job.show(error) }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    HStack {
                        TextField("Address", text: $m.address, prompt: Text("http://localhost:11434/v1")).onSubmit(detect)
                        Menu("Presets") { ForEach(AIRules.presets, id: \.1) { t, u in Button(t) { address = u; detect() } } }.fixedSize()
                        Button("Detect", action: detect)
                    }
                    SecureField("API key", text: $m.key, prompt: Text(p.hasKey ? "Saved in your keychain" : "Only if the service needs one"))
                    if p.hasKey { Button("Remove the saved key") { AIKeys.remove(p.id); p.hasKey = false; if !isNew { AIStore.shared.update { c in if let i = c.profiles.firstIndex(where: { $0.id == p.id }) { c.profiles[i].hasKey = false } } } } }
                    if AIRules.host(address).isEmpty == false, !AIRules.isLocal(address), address.lowercased().hasPrefix("http://"), !key.isEmpty || p.hasKey {
                        Text("This address isn't encrypted (http), so the key and your text can be read on the way. That's fine on your own network, but not over the internet.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    HStack {
                        TextField("Model", text: $m.p.model, prompt: Text("Press Detect to list the models"))
                        if !models.isEmpty { Menu("Choose") { ForEach(models, id: \.self) { m in Button(m) { p.model = m } } }.fixedSize() }
                    }
                    TextField("Name", text: $m.p.name, prompt: Text(p.model.isEmpty ? "Shown in the AI box" : p.model))
                    Picker("Server type", selection: $m.p.engine) { ForEach(AIRules.engines.filter { $0.0 != "builtin" }, id: \.0) { Text($0.1).tag($0.0) } }
                        .onChange(of: p.engine) { old, new in
                            if p.offSwitch.isEmpty || p.offSwitch == AIRules.defaultOffSwitch(old) { p.offSwitch = AIRules.defaultOffSwitch(new) }
                        }
                }
                Section {
                    Picker("Thinking", selection: $m.p.thinking) { Text("Off (faster)").tag("off"); Text("On").tag("on"); Text("Model default").tag("default") }
                    Toggle("Use as a backup when another model can't be used", isOn: $m.p.backup)
                    DisclosureGroup("Advanced", isExpanded: $m.advanced) {
                        LimitPicker(title: "Wait for the first reply", value: $m.p.firstReplySecs)
                        LimitPicker(title: "Stop if it goes quiet for", value: $m.p.quietSecs)
                        HStack(alignment: .top) {
                            TextField("Thinking off switch", text: $m.p.offSwitch, axis: .vertical).font(.system(.caption, design: .monospaced)).lineLimit(2...6)
                            Button("Reset") { p.offSwitch = AIRules.defaultOffSwitch(p.engine); p.promptSwitch = "" }
                        }
                        TextField("Also add to the message", text: $m.p.promptSwitch, prompt: Text("Nothing"))
                        if let h = AIRules.familyHint(model: p.model, engine: p.engine) {
                            HStack(alignment: .top) {
                                Text(h.text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                if !h.offSwitch.isEmpty || !h.prompt.isEmpty {
                                    Spacer()
                                    Button("Use this") { if !h.offSwitch.isEmpty { p.offSwitch = h.offSwitch }; if !h.prompt.isEmpty { p.promptSwitch = h.prompt } }
                                }
                            }
                        }
                    }
                }
                Section { JobStatus(job: job) }
            }
            .formStyle(.grouped)
            HStack {
                Button("Test") {
                    job.run("Testing with a short rewrite…") { try await AIRunner.test(try finished(), key: try currentKey(), report: { _ in }) }
                }
                Spacer()
                Button("Cancel") { job.cancel(); AIWindow.close() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 580, height: m.advanced ? 800 : 620)
        .onDisappear { job.cancel() }
    }
}

// MARK: - A server that makes pictures

private struct PictureServerView: View {
    private final class Model: ObservableObject {
        @Published var s: PictureServer
        @Published var address: String
        @Published var key = ""
        @Published var made: NSImage?
        init(_ s: PictureServer) { self.s = s; address = s.endpoint }
    }
    @StateObject private var m: Model
    @StateObject private var job = AIJob()
    private let isNew: Bool

    init(existing: PictureServer?) {
        _m = StateObject(wrappedValue: Model(existing ?? PictureServer()))
        isNew = existing == nil
    }

    private func finished() throws -> PictureServer {
        var s = m.s
        s.endpoint = try AIRules.normalizeEndpoint(m.address)
        s.model = s.model.trimmingCharacters(in: .whitespacesAndNewlines)
        // A saved key is never sent to another server than it was saved for.
        if AIRules.host(s.endpoint) != AIRules.host(m.s.endpoint) { s.hasKey = false }
        return s
    }
    private var typedKey: String { m.key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Address", text: $m.address, prompt: Text("http://localhost:8080/v1"))
                    TextField("Model", text: $m.s.model, prompt: Text("The server's own, if it has only one"))
                    SecureField("API key", text: $m.key, prompt: Text(m.s.hasKey ? "Saved in your keychain" : "Only if the service needs one"))
                    Text("Any server with OpenAI's images/generations address. What you ask for is sent to it. The start of the tile's text goes along only when you ask for a picture of it, as in \u{201C}draw this\u{201D}.").font(.caption).foregroundStyle(.secondary)
                    if !AIRules.host(m.address).isEmpty, !AIRules.isLocal(m.address), m.address.lowercased().hasPrefix("http://"), !m.key.isEmpty || m.s.hasKey {
                        Text("This address isn't encrypted (http), so the key can be read on the way. That's fine on your own network, but not over the internet.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    JobStatus(job: job)
                    if let made = m.made { Image(nsImage: made).resizable().scaledToFit().frame(height: 140) }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Test") {
                    job.run("Making a picture of a lighthouse…") {
                        let s = try finished()
                        m.made = nil
                        m.made = try await s.draw("a lighthouse", key: typedKey.isEmpty ? try s.key : typedKey)
                        return "It works."
                    }
                }.disabled(!job.busy.isEmpty)
                if !isNew {
                    Button("Remove", role: .destructive) {
                        if m.s.hasKey { AIKeys.remove(PictureServer.keyID) }
                        AIStore.shared.update { $0.pictures = nil }
                        job.cancel(); AIWindow.close()
                    }
                }
                Spacer()
                Button("Cancel") { job.cancel(); AIWindow.close() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do {
                        var s = try finished()
                        if !typedKey.isEmpty { try AIKeys.write(PictureServer.keyID, typedKey); s.hasKey = true }
                        else if m.s.hasKey, !s.hasKey { AIKeys.remove(PictureServer.keyID) }
                        AIStore.shared.update { $0.pictures = s }
                        job.cancel(); AIWindow.close()
                    } catch { job.show(error) }
                }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 470)
        .onDisappear { job.cancel() }
    }
}

// MARK: - The built-in model

private struct BuiltinSetupView: View {
    private final class Model: ObservableObject {
        @Published var p: AIProfile
        @Published var ownFile: String
        /// Looked at again after a download or a deletion.
        @Published var files = 0
        init(_ p: AIProfile) { self.p = p; ownFile = BuiltinModel.entry(p.model) == nil ? p.model : "" }
    }
    @StateObject private var m: Model
    private var p: AIProfile { get { m.p } nonmutating set { m.p = newValue } }
    private var ownFile: String { get { m.ownFile } nonmutating set { m.ownFile = newValue } }
    private var files: Int { get { m.files } nonmutating set { m.files = newValue } }
    @StateObject private var job = AIJob()

    init(existing: AIProfile?) {
        var q = existing ?? AIProfile()
        if existing == nil { q.engine = "builtin"; q.model = BuiltinModel.catalog[0].id; q.sanitize() }
        let first = q
        _m = StateObject(wrappedValue: Model(first))
    }

    private func choose(_ model: String) {
        // The name follows the model unless the person changed it.
        if p.name == BuiltinModel.title(p.model) || p.name.isEmpty { p.name = BuiltinModel.title(model) }
        p.model = model
    }

    private func download(_ e: BuiltinModel.Entry) {
        let panel = NSOpenPanel()
        try? FileManager.default.createDirectory(at: BuiltinModel.modelsFolder(), withIntermediateDirectories: true)
        panel.directoryURL = BuiltinModel.modelsFolder()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        panel.message = "Choose where to keep the model (\(BuiltinModel.sizeText(BuiltinModel.missing(e, in: BuiltinModel.modelsFolder()).reduce(0) { $0 + $1.size }))). This is \(AppInfo.name)'s own folder; another drive works too."
        panel.prompt = "Download Here"
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        fetch(e, to: dir)
    }

    private func fetch(_ e: BuiltinModel.Entry, to dir: URL) {
        choose(e.id)
        job.run("Downloading \(e.title) from Hugging Face…") {
            let m = try await BuiltinModel.download(e.id, to: dir) { f in Task { @MainActor in if !job.busy.isEmpty { job.fraction = f } } }
            files += 1
            return m
        }
    }

    private func finished() throws -> AIProfile {
        var q = p
        if BuiltinModel.entry(q.model) == nil { try BuiltinModel.checkFile(q.model) }
        else if !BuiltinModel.isDownloaded(q.model) { throw AIFailure("Download \(BuiltinModel.title(q.model)) first.") }
        q.sanitize()
        return q
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Model") {
                    ForEach(BuiltinModel.catalog, id: \.id) { e in
                        let have = files >= 0 && BuiltinModel.isDownloaded(e.id)
                        HStack(alignment: .top) {
                            Image(systemName: p.model == e.id ? "largecircle.fill.circle" : "circle").foregroundStyle(p.model == e.id ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.title + (e.id == BuiltinModel.catalog[0].id ? " (recommended)" : ""))
                                Text(e.detail).font(.caption).foregroundStyle(.secondary)
                                if have { Text("Stored in \((BuiltinModel.folder(for: e.id).path as NSString).abbreviatingWithTildeInPath)").font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            if have {
                                // Downloaded before SnipBoard 2.3, without the part that sees pictures.
                                if let eyes = e.eyes, BuiltinModel.eyes(e.id) == nil {
                                    Button("Add Pictures (\(BuiltinModel.sizeText(eyes.size)))") { fetch(e, to: BuiltinModel.folder(for: e.id)) }
                                        .help("Lets the model look at pictures in the clipboard and answer questions about them")
                                }
                                Button("Delete File") {
                                    do { try BuiltinModel.deleteDownload(e.id); files += 1 } catch { job.show(error) }
                                }
                            } else { Button("Download (\(BuiltinModel.sizeText(e.size + (e.eyes?.size ?? 0))))") { download(e) } }
                        }
                        .disabled(!job.busy.isEmpty)
                        .contentShape(Rectangle())
                        .onTapGesture { if job.busy.isEmpty { choose(e.id) } }
                        .accessibilityElement(children: .contain)
                    }
                    HStack(alignment: .top) {
                        Image(systemName: BuiltinModel.entry(p.model) == nil ? "largecircle.fill.circle" : "circle").foregroundStyle(BuiltinModel.entry(p.model) == nil ? Color.accentColor : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("A model file of your own")
                            Text(ownFile.isEmpty ? "A GGUF file already on this Mac." : (ownFile as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Choose…") {
                            let panel = NSOpenPanel()
                            panel.allowedContentTypes = [UTType(filenameExtension: "gguf")].compactMap { $0 }
                            guard panel.runModal() == .OK, let u = panel.url else { return }
                            do { try BuiltinModel.checkFile(u.path); ownFile = u.path; choose(u.path) } catch { job.show(error) }
                        }
                    }
                }
                Section {
                    TextField("Name", text: $m.p.name, prompt: Text(BuiltinModel.title(p.model)))
                    Toggle("Use as a backup when another model can't be used", isOn: $m.p.backup)
                }
                Section {
                    Text("It takes texts up to about a page. It starts when you use it, and gives its memory back after 5 minutes without use.").font(.caption).foregroundStyle(.secondary)
                    JobStatus(job: job)
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Test") { job.run("Starting the model…") { try await AIRunner.test(try finished(), key: nil, report: { _ in }) } }.disabled(!job.busy.isEmpty)
                Spacer()
                Button("Cancel") { job.cancel(); AIWindow.close() }.keyboardShortcut(.cancelAction)
                Button("Save") { do { saveProfile(try finished()); job.cancel(); AIWindow.close() } catch { job.show(error) } }.keyboardShortcut(.defaultAction).disabled(!job.busy.isEmpty)
            }
            .padding(16)
        }
        .frame(width: 580, height: 560)
        .onDisappear { job.cancel() }
    }
}

// MARK: - A saved action

private struct ActionView: View {
    private final class Model: ObservableObject {
        @Published var action: AIAction
        init(_ a: AIAction) { action = a }
    }
    @StateObject private var m: Model
    private var action: AIAction { m.action }
    private let isNew: Bool
    init(action: AIAction, isNew: Bool) { _m = StateObject(wrappedValue: Model(action)); self.isNew = isNew }
    private var valid: Bool { !action.name.trimmingCharacters(in: .whitespaces).isEmpty && !action.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Name", text: $m.action.name, prompt: Text("Make it shorter"))
                TextField("What should it do?", text: $m.action.prompt, prompt: Text("Make this text shorter. Keep its meaning and tone."), axis: .vertical).lineLimit(3...6)
                Picker("Wording", selection: $m.action.temperature) {
                    ForEach(AIRules.freedom, id: \.0) { Text($0.1).tag($0.0) }
                    if !AIRules.freedom.contains(where: { $0.0 == action.temperature }) { Text("Custom (\(action.temperature.formatted()))").tag(action.temperature) }
                }
                if let f = AIRules.freedom.first(where: { $0.0 == action.temperature }) { Text(f.2).font(.caption).foregroundStyle(.secondary) }
                Picker("Model", selection: $m.action.model) {
                    Text("The one picked in the AI box").tag("")
                    ForEach(AIStore.shared.config.profiles) { Text($0.name).tag($0.id) }
                }
            }
            .formStyle(.grouped)
            HStack {
                if !isNew { Button("Delete", role: .destructive) { AIStore.shared.update { $0.actions.removeAll { $0.id == action.id } }; AIWindow.close() } }
                Spacer()
                Button("Cancel") { AIWindow.close() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    AIStore.shared.update { c in
                        if let i = c.actions.firstIndex(where: { $0.id == action.id }) { c.actions[i] = action } else { c.actions.append(action) }
                    }
                    AIWindow.close()
                }.keyboardShortcut(.defaultAction).disabled(!valid)
            }
            .padding(16)
        }
        .frame(width: 520, height: 340)
    }
}

extension AISettings {
    /// The setup windows with sample contents, for pictures.
    static func sampleWindow(_ which: String) -> NSViewController {
        var a = AIProfile()
        a.id = "sample-1"; a.name = "Qwen3 8B on my server"; a.endpoint = "http://192.168.0.20:11434/v1"; a.engine = "ollama"; a.model = "qwen3:8b"; a.sanitize()
        var b = AIProfile()
        b.id = "sample-2"; b.engine = "builtin"; b.model = "qwen3-1.7b"; b.sanitize()
        AIStore.shared.update { $0.profiles = [a, b] }
        switch which {
        case "server": return NSHostingController(rootView: ServerSetupView(existing: a))
        case "builtin": return NSHostingController(rootView: BuiltinSetupView(existing: b))
        case "pictures": var s = PictureServer(); s.endpoint = "http://192.168.0.20:8080/v1"; s.model = "flux"; return NSHostingController(rootView: PictureServerView(existing: s))
        case "action": return NSHostingController(rootView: ActionView(action: AIRules.defaultActions[0], isNew: false))
        default: return NSViewController()
        }
    }
}
#endif
