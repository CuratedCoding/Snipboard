import AppKit

/// Reads a plainly worded request about the look of the text ("make Saturday bold", "Georgia, size 14, centred") without
/// a model: exact and instant. Every word has to be understood, otherwise the answer is nil and the model gets the
/// request. (Small models got about 7 of 10 such requests right on their own, 2026-12-18.)
struct PlainLook {
    var calls: [TileTools.Call]
    /// The parts of the text the request names; nil for all of it.
    var places: [NSRange]?
    /// The request says which part it's for, or plainly says all of it.
    var clear = false

    /// A request as steps: the whole of it, or its halves around an "and" or a comma when each says what it's for
    /// ("make the title bold and underline the last line").
    static func steps(_ request: String, text: String, find: (String) -> [NSRange]) -> [String]? {
        var tried: [String: [String]?] = [:]
        return request.count < 200 ? steps(request, text: text, find: find, tried: &tried) : nil
    }
    /// `tried`: what's been worked out, so a long list of steps isn't read over and over.
    private static func steps(_ request: String, text: String, find: (String) -> [NSRange], tried: inout [String: [String]?]) -> [String]? {
        if let known = tried[request] { return known }
        let r = split(request, text: text, find: find, tried: &tried)
        tried[request] = .some(r)
        return r
    }
    private static func split(_ request: String, text: String, find: (String) -> [NSRange], tried: inout [String: [String]?]) -> [String]? {
        if read(request, text: text, find: find) != nil { return [request] }
        guard let re = try? NSRegularExpression(pattern: #",? and |, "#, options: .caseInsensitive) else { return nil }
        // The last place first, so "make it Georgia and bold, and highlight Saturday" keeps Georgia and bold together.
        for m in re.matches(in: request, range: NSRange(request.startIndex..., in: request)).reversed() {
            guard let cut = Range(m.range, in: request), let first = read(String(request[..<cut.lowerBound]), text: text, find: find),
                  first.clear || request[..<cut.lowerBound].range(of: #"\b(it|this|list)\b"#, options: [.regularExpression, .caseInsensitive]) != nil else { continue }
            let rest = String(request[cut.upperBound...])
            guard let more = steps(rest, text: text, find: find, tried: &tried), more.allSatisfy({ read($0, text: text, find: find)?.clear == true }) else { continue }
            return [String(request[..<cut.lowerBound])] + more
        }
        return nil
    }

    /// "Translate it and make it bold": the part that rewrites, for the model, and the look to give the result.
    static func afterRewriting(_ request: String, text: String, find: (String) -> [NSRange]) -> (rewrite: String, look: String)? {
        guard let re = try? NSRegularExpression(pattern: #",? (and|then)( then)? |, "#, options: .caseInsensitive) else { return nil }
        for m in re.matches(in: request, range: NSRange(request.startIndex..., in: request)) {
            guard let cut = Range(m.range, in: request) else { continue }
            let rewrite = String(request[..<cut.lowerBound]), look = String(request[cut.upperBound...])
            if rewrite.split(whereSeparator: \.isWhitespace).count > 1, !TileTools.wanted(for: rewrite),
               rewrite.range(of: #"translat|fix|correct|re-?(write|word|phrase)|short|long|summar|expand|simpl|formal|friend|polite|tone|casual|professional|spell|gramm|typo|proofread|improve|capital|upper ?case|lower ?case"#, options: [.regularExpression, .caseInsensitive]) != nil, let p = read(look, text: text, find: find), p.places == nil { return (rewrite, look) }
        }
        return nil
    }

    private static let fillers: Set<String> = Set("""
        a an the this it its to in into as of with and also then please can could would you i i'd i'll id like want let's lets me my for
        make turn put set change use give have get be show format style text font fonts typeface colour color coloured colored colours colors
        word words phrase letters letter type written all both tile note message is on result
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let looks: Set<String> = Set("""
        bold italic italics underline underlined strikethrough highlight highlighted center centre centered centred left right justify justified
        heading list bullet bulleted numbered size spacing spaced single double aligned align dark light bright
        """.split(whereSeparator: \.isWhitespace).map(String.init)).union(TileColors.names.keys.flatMap { $0.split(separator: " ").map(String.init) })

    /// `find`: where words are in the text.
    static func read(_ request: String, text: String, find: (String) -> [NSRange]) -> PlainLook? {
        guard !text.isEmpty, request.count < 200, !TileTools.isQuestion(request) else { return nil }
        let cut = "\u{1}"       // stands where something was taken out, so the words around it aren't read as one
        var r = request.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        for q in ["\u{201C}", "\u{201D}"] { r = r.replacingOccurrences(of: q, with: "\"") }
        r = " " + r.split(whereSeparator: \.isWhitespace).joined(separator: " ") + " "

        /// Takes the first match out of the request and gives its groups ("" for one that didn't take part).
        func take(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: r, range: NSRange(r.startIndex..., in: r)), let whole = Range(m.range, in: r) else { return nil }
            let g = (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: r).map { String(r[$0]) } ?? "" }
            r.replaceSubrange(whole, with: " \(cut) ")
            return g
        }
        func has(_ pattern: String) -> Bool { r.range(of: pattern, options: .regularExpression) != nil }
        func call(_ name: String, _ args: [String: String]) -> TileTools.Call { .init(name: name, args: args) }

        // Links: the words and the address.
        for (p, w, u) in [(#"^\W*(?:please )?(?:hyper)?link (?:the (?:words?|phrase) )?(.+?) to (https?://\S+|www\.\S+) $"#, 1, 2),
                          (#"^\W*(?:please )?make (?:the (?:words?|phrase) )?(.+?) (?:a )?link to (https?://\S+|www\.\S+) $"#, 1, 2),
                          (#"^\W*(?:please )?add (?:a )?link to (https?://\S+|www\.\S+) (?:on|to) (?:the (?:words?|phrase) )?(.+?) $"#, 2, 1)] {
            if let g = take(p) {
                let spots = find(g[w].trimmingCharacters(in: CharacterSet(charactersIn: "\"'")))
                return spots.isEmpty ? nil : PlainLook(calls: [call("add_link", ["url": g[u].trimmingCharacters(in: CharacterSet(charactersIn: ".,"))])], places: spots)
            }
        }
        // Pictures.
        if let g = take(#"^\W*(?:please |can you |could you )?(?:draw|sketch|doodle) (?:me )?(.+?)\W*$"#)
            ?? take(#"^\W*(?:please |can you |could you )?(?:add|put|insert|make|include) (?:a |an )?(?:new |little |small |simple )?(?:drawing|picture|image|sketch|doodle|illustration) of (.+?)(?: (?:to|on|in|under) (?:it|this|the (?:tile|text|note)))?\W*$"#) {
            if g[1].range(of: #"\b(and|then|bold|font)\b"#, options: .regularExpression) != nil { return nil }
            return PlainLook(calls: [call("draw_picture", ["subject": g[1].replacingOccurrences(of: #" on (it|this)$"#, with: "", options: .regularExpression)])], places: nil)
        }
        if take(#"^\W*(?:please |can you |could you )?(?:add|put|insert|include|attach) (?:the |my )?(?:last|latest|newest|most recent) (?:picture|image|photo|screenshot|snip)(?: (?:i |that i |i've |i just )?(?:copied|took|made))?(?: (?:to|on|in|under|below) (?:it|this|here|the (?:tile|text|note)))?\W*$"#) != nil {
            return PlainLook(calls: [call("insert_picture", ["which": "last_copied"])], places: nil)
        }
        // "Change bold to italic" takes one off.
        if has(#"\b(bold|itali\w*|underlin\w*)\b.{0,12}\b(to|into)\b.{0,8}\b(bold|itali|underl|plain|normal)"#) { return nil }

        var calls: [TileTools.Call] = [], places: [NSRange] = [], targets = 0
        if let g = take(#""([^"]+)""#) {
            let spots = find(g[1])
            if spots.isEmpty { return nil }
            places += spots; targets += 1
        }
        if take(#"\b(?:remove|clear|strip|take off) (?:all |any )?(?:of )?(?:the |its )?formatting\b"#) != nil { calls.append(call("clear_formatting", [:])) }

        // Numbers, unless the text has the same words ("make 20 points bold").
        let number = #"(\d+(?:\.\d+)?)"#
        for p in [#"\b\#(number.dropLast())|single|double)[- ]?(?:line )?spac(?:e|ed|ing)\b"#, #"\bline spacing (?:of |to |at )?\#(number.dropLast())|single|double)(?![\d.]*\d)"#] {
            if let g = take(p) {
                if !find(g[0]).isEmpty { return nil }
                calls.append(call("set_line_spacing", ["multiple": ["single": "1", "double": "2"][g[1]] ?? g[1]])); break
            }
        }
        for p in [#"\b(?:font |text )?size (?:of |to |at )?\#(number)(?: ?-?(?:pt|points?)\b)?"#, #"\b\#(number) ?-?(?:pt|points?)\b(?: size)?"#] {
            if let g = take(p) {
                if !find(g[0].trimmingCharacters(in: .whitespaces)).isEmpty { return nil }
                calls.append(call("set_size", ["points": g[1]])); break
            }
        }
        let list = take(#"\b(bullet|number)(?:ed|s)?(?: ?points?)? list\b|\b(bullet)(?:s|ed)?(?: ?points?)?\b"#)
        if let list { calls.append(call("make_list", ["kind": list[1] == "number" ? "numbered" : "bulleted"])) }
        let heading = take(#"\b(?:a|as|into) (?:big |large )?(?:heading|headline)\b"#) != nil
        if heading { calls.append(call("make_heading", [:])) }

        // Which part: a line or sentence by its place, the title, or everything.
        let ns = text as NSString
        func parts(_ by: NSString.EnumerationOptions) -> [NSRange] {
            var out: [NSRange] = []
            ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: by) { s, range, _, _ in
                let body = (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !body.isEmpty { let f = ns.range(of: body, range: range); if f.location != NSNotFound { out.append(f) } }
            }
            return out
        }
        if let g = take(#"\b(?:the )?(?:very )?(first|second|third|fourth|fifth|last|1st|2nd|3rd|4th|5th) (line|sentence|paragraph)\b"#) {
            let all = parts(g[2] == "sentence" ? .bySentences : .byLines)
            let i = g[1] == "last" ? all.count - 1 : ["first": 0, "1st": 0, "second": 1, "2nd": 1, "third": 2, "3rd": 2, "fourth": 3, "4th": 3, "fifth": 4, "5th": 4][g[1]]!
            guard targets == 0, all.indices.contains(i) else { return nil }
            places.append(all[i]); targets += 1
        }
        if take(#"\b(?:the |its )?(?:title|heading|headline)\b"#) != nil {
            let all = parts(.byLines)
            guard all.count > 1 else { return nil }
            if targets > 0 { return nil }
            places.append(all[0]); targets += 1
        }
        let everything = take(#"\b(?:all of (?:it|this|the text)|(?:the |this )?(?:whole|entire) (?:thing|text|note|message|tile)|everything|it all|all the text)\b"#) != nil

        let highlight = take(#"\bhighlight(?:ed)?\b"#) != nil
        // The font, by name or by kind.
        if let family = TileFonts.named(in: r) {
            var name = family.lowercased()
            for end in [" mt", " ms", " std", " pro"] where name.hasSuffix(end) && !r.contains(name) { name = String(name.dropLast(end.count)) }
            guard take("\\b\(NSRegularExpression.escapedPattern(for: name))\\b") != nil else { return nil }
            calls.append(call("set_font", ["font": family]))
        } else if let g = take(#"\b(typewriter|handwriting|handwritten|cursive|sans[- ]serif|serif|monospaced?|calligraphy|comic) (?:font|typeface|style|script)\b"#) {
            guard let family = TileFonts.family(g[1]) else { return nil }
            calls.append(call("set_font", ["font": family]))
        }

        // Words of the text, the longest run first; more of them only when they're listed ("bank and parcel").
        func bare(_ s: Substring) -> String { s.trimmingCharacters(in: .punctuationCharacters) }
        let words = " " + text.lowercased().split(whereSeparator: \.isWhitespace).map(bare).joined(separator: " ") + " "
        while true {
            let t = r.split(separator: " ")
            var best: Range<Int>?
            for i in t.indices where !t[i].contains(cut) {
                for j in stride(from: t.count, to: i, by: -1) where j - i > (best?.count ?? 0) {
                    var a = i, b = j
                    while a < b, fillers.contains(bare(t[a])) { a += 1 }
                    while b > a, fillers.contains(bare(t[b - 1])) { b -= 1 }
                    let run = t[a..<b].map(bare)
                    if b - a > (best?.count ?? 0), !t[a..<b].contains(where: { $0.contains(cut) }), !run.contains(""), !run.allSatisfy({ looks.contains($0) || fillers.contains($0) }),
                       words.contains(" " + run.joined(separator: " ") + " ") { best = a..<b }
                }
            }
            guard let b = best else { break }
            let before = t[..<b.lowerBound].joined(separator: " "), listed = before.range(of: "\u{2}(,| ,)?( and)?$", options: .regularExpression) != nil
                || t[b.upperBound...].joined(separator: " ").range(of: "^(, |and )+\u{2}", options: .regularExpression) != nil || (t[b.upperBound - 1].hasSuffix(",") && t[b.upperBound...].first == "\u{2}")
            if targets > 0 && !listed { return nil }
            let run = t[b].map(bare).joined(separator: " ")
            // "The names Priya and Tom" are two names, even where the text has "Priya and Tom".
            let spots = has(#"\b(names|words)\b"#) ? run.components(separatedBy: " and ").flatMap(find) : find(run)
            if spots.isEmpty { return nil }
            places += spots; targets += 1
            r = " " + before + " \u{2} " + t[b.upperBound...].joined(separator: " ") + " "
        }
        r = r.replacingOccurrences(of: "\u{2}", with: cut)
        if everything && targets > 0 { return nil }
        // "Make it Georgia, and the word Saturday bold" is two steps: Georgia is for everything.
        if targets > 0, calls.count > 0 || has(#"\band\b|,"#), request.range(of: #"^\W*(please )?(make|put|set|turn|change) (it|this)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return nil }

        // Styles, alignment and colours.
        for (p, s) in [(#"\bbold(?:ed)?\b"#, "bold"), (#"\bitali(?:cs?|ci[sz]e[ds]?)\b"#, "italic"), (#"\bunderlin(?:e|ed|ing)\b"#, "underline"),
                       (#"\b(?:strike ?through|struck through|(?:strike|cross|crossed|struck) (?:it |this )?out)\b"#, "strikethrough")] {
            if take(p) != nil { calls.append(call("set_style", ["style": s])) }
        }
        var sides: [String] = []
        if take(#"\bcent(?:er|re)(?:ed|d)?\b"#) != nil { sides.append("center") }
        if let g = take(#"\b(left|right)[- ]?align(?:ed)?\b"#) ?? take(#"\balign(?:ed)?(?: (?:it|this|\#(cut)))?(?: to| on)?(?: the)? (left|right)\b"#) { sides.append(g[1]) }
        if take(#"\bjustif(?:y|ied)\b"#) != nil { sides.append("justified") }
        if sides.count > 1 { return nil }
        if let s = sides.first { calls.append(call("set_alignment", ["alignment": s])); _ = take(#"\balign(?:ed)?\b"#) }
        let names = TileColors.names.keys.sorted { $0.count > $1.count }.map { $0.replacingOccurrences(of: " ", with: "[- ]?") }.joined(separator: "|")
        if let g = take("(?:\\b(?:\(names))\\b|#(?:[0-9a-f]{6}|[0-9a-f]{3})\\b)") { calls.append(call(highlight ? "set_highlight" : "set_color", ["color": g[0]])) }
        else if highlight { calls.append(call("set_highlight", ["color": "yellow"])) }

        // Anything left that isn't a small word: the model's job.
        let left = r.replacingOccurrences(of: cut, with: " ").split(whereSeparator: { $0.isWhitespace || ",.!?;:&".contains($0) })
        guard !calls.isEmpty, left.allSatisfy({ fillers.contains(String($0)) || (targets > 0 && ["name", "names"].contains($0)) }) else { return nil }
        if calls.contains(where: { $0.name == "clear_formatting" }), calls.count > 1 || targets > 0 { return nil }
        if targets > 0, calls.contains(where: { ["make_list", "set_line_spacing"].contains($0.name) }) { return nil }
        return PlainLook(calls: calls, places: targets > 0 ? places : nil, clear: targets > 0 || everything)
    }
}
