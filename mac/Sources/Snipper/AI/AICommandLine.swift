#if arch(x86_64) || MODEL_AI
import Foundation
import ImageIO

/// Hidden checks that run without any window (tests/ai-test.sh):
///   --ai-selftest
///   --ai-detect <address>
///   --ai-ask <address|builtin> <model> <instruction|--test> [--engine e] [--thinking off|on|default] [--first secs]
///            [--quiet secs] [--switch json] [--prompt-switch text] [--temperature t] [--backup address model]   < text
///   --ai-format <address|builtin> <model> <instruction> [the same options]   < text: the writing tools; prints the calls
///   --ai-download <model id> [folder]
/// --ai-folder <dir> keeps settings and models somewhere else; the key comes from SNIPBOARD_AI_KEY.
enum AICommandLine {
    static func runIfAsked() {
        let a = CommandLine.arguments
        if let dir = argValue("--ai-folder") { AIStore.folderOverride = URL(fileURLWithPath: dir, isDirectory: true) }
        guard let mode = ["--ai-selftest", "--ai-detect", "--ai-ask", "--ai-format", "--ai-download"].first(where: a.contains) else { return }
        if mode == "--ai-selftest" { exit(AISelfTest.run() ? 0 : 1) }
        let rest = Array(a[(a.firstIndex(of: mode)! + 1)...])
        Task { @MainActor in
            do { try await run(mode, rest); BuiltinServer.shared.stop(); exit(0) } catch {
                say("FAILED: \(error.localizedDescription)")
                BuiltinServer.shared.stop()
                exit(1)
            }
        }
        RunLoop.main.run()
    }

    private static func say(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

    @MainActor
    private static func run(_ mode: String, _ args: [String]) async throws {
        let key = ProcessInfo.processInfo.environment["SNIPBOARD_AI_KEY"] ?? ""
        guard let first = args.first else { throw AIFailure("Something is missing after \(mode).") }
        switch mode {
        case "--ai-detect":
            let d = await AIRunner.detect(try AIRules.normalizeEndpoint(first), key: key)
            print("ok=\(d.ok) engine=\(d.engine) needsKey=\(d.needsKey) models=\(d.models.joined(separator: ","))\n\(d.message)")
        case "--ai-download":
            let folder = args.count > 1 && !args[1].hasPrefix("--") ? URL(fileURLWithPath: args[1], isDirectory: true) : nil
            print(try await BuiltinModel.download(first, to: folder) { say("downloaded \(Int($0 * 100))%") })
        default:
            guard args.count > 2 else { throw AIFailure("Usage: --ai-ask <address> <model> <instruction>") }
            var p = AIProfile()
            p.name = args[1]; p.model = args[1]
            if first == "builtin" { p.engine = "builtin" } else { p.endpoint = try AIRules.normalizeEndpoint(first) }
            if let v = argValue("--engine") { p.engine = v }
            if let v = argValue("--thinking") { p.thinking = v }
            if let v = argValue("--first") { p.firstReplySecs = Int(v) ?? 120 }
            if let v = argValue("--quiet") { p.quietSecs = Int(v) ?? 60 }
            if let v = argValue("--switch") { p.offSwitch = v }
            if let v = argValue("--prompt-switch") { p.promptSwitch = v }
            // (Not sanitized, so a test can send an empty switch.)
            if argValue("--switch") == nil { p.sanitize() }
            let report: AIRunner.Report = { say("[\($0.model)] \($0.phase.rawValue): \($0.preview)") }
            if args[2] == "--test" { say(try await AIRunner.test(p, key: key, report: report)); return }
            var chain = [p]
            if let i = args.firstIndex(of: "--backup"), i + 2 < args.count {
                var b = p
                b.id = "backup"; b.endpoint = try AIRules.normalizeEndpoint(args[i + 1]); b.model = args[i + 2]; b.name = b.model
                chain.append(b)
            }
            let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .newlines)
            if mode == "--ai-format" {
                // --pictures <address> <model>: a picture server (in the folder of --ai-folder only).
                if AIStore.folderOverride != nil, let i = args.firstIndex(of: "--pictures"), args.count > i + 2 {
                    var s = PictureServer(); s.endpoint = try AIRules.normalizeEndpoint(args[i + 1]); s.model = args[i + 2]
                    AIStore.shared.update { $0.pictures = s }
                }
                let ed = TileEditor(text: text, request: args[2])
                let wanted = ed.isForTools
                let t = Date()
                if wanted {
                    let r = try await AIRunner.format(chain: chain, instruction: args[2], editor: ed, text: text, temperature: AIRules.balanced, key: key, report: { _ in })
                    ed.printResult(calls: r.calls, note: r.note, seconds: Date().timeIntervalSince(t))
                } else {
                    let r = try await AIRunner.transform(chain: chain, instruction: args[2], text: text, temperature: AIRules.balanced, key: key, report: { _ in })
                    ed.replaceWords(r.text)
                    ed.printResult(calls: nil, note: r.note, seconds: Date().timeIntervalSince(t))
                }
                return
            }
            // --picture <file>: the request is about a picture; the text comes from standard input.
            let pic = argValue("--picture").flatMap { CGImageSourceCreateWithURL(URL(fileURLWithPath: $0) as CFURL, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            let r = try await AIRunner.transform(chain: chain, instruction: args[2], text: text,
                                                 temperature: argValue("--temperature").flatMap(Double.init) ?? AIRules.balanced, picture: pic, key: key, report: report)
            print(r.text)
            if !r.note.isEmpty { say("note: \(r.note)") }
        }
    }
}

/// `--ai-selftest`: the rules, without any network (the same cases as the Linux version's tests).
enum AISelfTest {
    static func run() -> Bool {
        var pass = 0, fail = 0
        func check(_ name: String, _ ok: Bool) { if ok { pass += 1; print("PASS  \(name)") } else { fail += 1; print("FAIL  \(name)") } }
        func norm(_ s: String) -> String? { try? AIRules.normalizeEndpoint(s) }

        check("addresses are tidied", norm("localhost:11434") == "http://localhost:11434/v1" && norm(" https://api.example.com/v1/chat/completions/ ") == "https://api.example.com/v1"
            && norm("http://10.0.0.5:8000/openai/v1") == "http://10.0.0.5:8000/openai/v1" && norm("http://h:1/api/chat") == "http://h:1/v1")
        check("bad addresses are refused", norm("") == nil && norm("ftp://x") == nil && norm("a b") == nil && norm("http://") == nil)
        check("local addresses are known", AIRules.isLocal("http://localhost:1/v1") && AIRules.isLocal("http://127.0.0.1/v1") && !AIRules.isLocal("http://localhost.evil.com/v1"))

        func off(_ e: String) -> JSONObject { jsonObject(AIRules.defaultOffSwitch(e)) ?? [:] }
        check("each engine has its own off switch", off("ollama")["think"] as? Bool == false && off("lmstudio")["reasoning_effort"] as? String == "none"
            && (off("vllm")["chat_template_kwargs"] as? JSONObject)?["enable_thinking"] as? Bool == false)
        let on = AIRules.onSwitch(["chat_template_kwargs": ["enable_thinking": false], "reasoning_effort": "none", "n": 0] as JSONObject) as? JSONObject
        check("the on switch is the off switch turned round", (on?["chat_template_kwargs"] as? JSONObject)?["enable_thinking"] as? Bool == true
            && on?["reasoning_effort"] as? String == "medium" && (on?["n"] as? NSNumber)?.intValue == 0 && AIRules.onPromptSwitch("/no_think") == "/think")
        check("model families get their hint", AIRules.familyHint(model: "qwen3:8b", engine: "ollama")?.prompt == "/no_think" && AIRules.familyHint(model: "qwen3.5-4b", engine: "ollama") == nil
            && AIRules.familyHint(model: "GLM-5", engine: "vllm")?.prompt == "/nothink" && AIRules.familyHint(model: "llama-3", engine: "vllm") == nil)

        var p = AIProfile()
        p.engine = "ollama"; p.model = "m"; p.endpoint = "http://h:1/v1"; p.sanitize()
        var r = AIRules.transformRequest(p, key: "", instruction: "I", text: "T", sampling: .init())
        check("Ollama uses its own chat address and options", r.url == "http://h:1/api/chat" && r.body["think"] as? Bool == false
            && (r.body["options"] as? JSONObject)?["num_predict"] as? Int == 1024 && (r.body["options"] as? JSONObject)?["num_ctx"] == nil)
        r = AIRules.transformRequest(p, key: "", instruction: "I", text: String(repeating: "word ", count: 6000), sampling: .init())
        check("Ollama gets a larger context for long text", (r.body["options"] as? JSONObject)?["num_ctx"] as? Int == 16384)
        p.engine = "openai"; p.offSwitch = ""; p.sanitize()
        r = AIRules.transformRequest(p, key: "", instruction: "I", text: "T", sampling: .init())
        check("online services get no top_k or limit", r.url == "http://h:1/v1/chat/completions" && r.body["top_k"] == nil && r.body["max_tokens"] == nil && r.body["temperature"] as? Double == 0.3)
        p.thinking = "default"
        r = AIRules.transformRequest(p, key: "", instruction: "I", text: "T", sampling: .init())
        check("Model default says nothing about thinking", r.body["reasoning_effort"] == nil)

        var s = AIStreamReader(ollama: false)
        _ = s.feed(Data("data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"hmm\"}}]}\n\ndata: {\"choi".utf8))
        check("thinking is kept apart", s.isThinking && s.thinkingChars == 3)
        _ = s.feed(Data("ces\":[{\"delta\":{\"content\":\"Héllo\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n".utf8))
        check("pieces split anywhere are joined", s.content == "Héllo" && s.cutOff && !s.isThinking)
        var e = AIStreamReader(ollama: true)
        _ = e.feed(Data("{\"error\":\"model not found\"}".utf8)); e.finish()
        check("an error in the stream is seen", e.error == "model not found")
        var t = AIStreamReader(ollama: false)
        for d in [#"{"index":0,"id":"a","function":{"name":"set_font","arguments":""}}"#, #"{"index":0,"function":{"arguments":"{\"font\":\"Geo"}}"#, #"{"index":0,"function":{"arguments":"rgia\"}"}}"#, #"{"index":1,"function":{"name":"set_size","arguments":"{\"points\":18}"}}"#] {
            _ = t.feed(Data("data: {\"choices\":[{\"delta\":{\"tool_calls\":[\(d)]}}]}\n\n".utf8))
        }
        check("tool calls in pieces are joined", t.calls == [.init(name: "set_font", args: ["font": "Georgia"]), .init(name: "set_size", args: ["points": "18"])])
        var o = AIStreamReader(ollama: true)
        _ = o.feed(Data((#"{"message":{"tool_calls":[{"function":{"name":"set_style","arguments":{"style":"bold"}}},{"function":{"name":"set_font","arguments":{"font":"Arial"}}}]}}"# + "\n").utf8))
        check("Ollama's tool calls are read", o.calls.map(\.name) == ["set_style", "set_font"] && o.calls.first?.args["style"] == "bold")
        check("a broken tool call is dropped", { var b = AIStreamReader(ollama: false); _ = b.feed(Data("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"name\":\"x\",\"arguments\":\"{oops\"}}]}}]}\n".utf8)); return b.calls.isEmpty }())
        p.engine = "builtin"
        r = AIRules.transformRequest(p, key: "", instruction: "I", text: "T", sampling: .init(), tools: true)
        check("the writing tools are sent with a formatting request", (r.body["tools"] as? [[String: Any]])?.count == TileTools.all.count)
        r = AIRules.transformRequest(p, key: "", instruction: "I", text: "", sampling: .init(), picture: Data([1, 2, 3]))
        check("a picture is sent beside the request", (((r.body["messages"] as? [[String: Any]])?.last?["content"] as? [[String: Any]])?.first?["image_url"] as? [String: String])?["url"] == "data:image/png;base64,AQID")
        p.engine = "openai"
        check("thinking is cleaned out of answers", AIRules.clean("<think>a</think>\n\nB") == "B" && AIRules.clean("plan</think>B") == "B" && AIRules.clean("B<think>more") == "B"
            && AIRules.clean("<|channel>thought\n<channel|>B") == "B" && AIRules.clean("<<<\nB\n>>>") == "B")

        check("refusals are understood", AIRules.rejectedParts("Unrecognized request argument supplied: chat_template_kwargs") == (true, false)
            && AIRules.rejectedParts("'temperature' is not supported") == (false, true) && AIRules.rejectedParts("extra inputs are not permitted") == (true, true))
        check("durations in words", AIRules.durationWords(90) == "1 minute 30 seconds" && AIRules.durationWords(120) == "2 minutes" && AIRules.limitTitle(0) == "No limit")
        check("error replies are read", AIRules.serverErrorText(Data("{\"error\":{\"message\":\"Invalid\\n key\"}}".utf8)) == "Invalid key" && AIRules.serverErrorText(Data("<html>".utf8)) == "")

        check("the built-in model's limits", BuiltinModel.context(for: 1000) == 2048 && BuiltinModel.context(for: 2000) == 4096 && BuiltinModel.outputCap(10) == 512
            && BuiltinModel.outputCap(4000) == 2048)
        check("a stuck model is noticed", BuiltinModel.looping("Bonjour. " + String(repeating: "la la ", count: 40)) && !BuiltinModel.looping("A normal answer that does not repeat itself at all, with some ordinary words.")
            && !BuiltinModel.looping("x" + String(repeating: " ", count: 200)))
        check("line ends are trimmed", BuiltinModel.trimLineEnds("- one  \n- two \n\n- three") == "- one\n- two\n\n- three")

        var c = AIConfig()
        c.profiles = [p]
        let back = try? JSONDecoder().decode(AIConfig.self, from: JSONEncoder().encode(c))
        check("settings survive saving", back == c)
        let odd = try? JSONDecoder().decode(AIConfig.self, from: Data(#"{"profiles":[{"id":"a","engine":"nonsense","model":"x"},{"model":"no id"}]}"#.utf8))
        check("odd settings are repaired", odd?.profiles.count == 1 && odd?.profiles.first?.engine == "openai" && odd?.profiles.first?.name == "x" && odd?.actions.count == 6)
        var b = p; b.id = "b"; b.backup = false
        var d = p; d.id = "d"
        c.profiles = [p, b, d]
        check("backups follow the chosen model", c.chain("b").map(\.id) == ["b", p.id, "d"] && c.chain("").map(\.id) == [p.id, "d"])
        print("\n\(pass) passed, \(fail) failed")
        return fail == 0
    }
}
#endif
