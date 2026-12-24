import AppKit

/// `--clipboard-selftest`: exercises clipboard storage, ordering, search, selection order and monitoring against
/// a temporary folder and a private pasteboard (never the real clipboard or the real history). Prints PASS/FAIL.
enum ClipSelfTest {
    private static var failures = 0
    private static var passes = 0

    private static func check(_ name: String, _ ok: Bool) {
        if ok { passes += 1; print("PASS  \(name)") } else { failures += 1; print("FAIL  \(name)") }
    }

    private static func text(_ s: String) -> ClipSnapshot { ClipSnapshot(items: [[.init(type: .string, data: Data(s.utf8))]]) }

    private static func pngData(w: Int, h: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemTeal.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    static func run() -> Bool {
        setvbuf(stdout, nil, _IONBF, 0)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("snipboard-selftest-\(ProcessInfo.processInfo.processIdentifier)")
        try? FileManager.default.removeItem(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ClipStore(root: root)
        store.postsNotifications = false

        // Adding and describing
        let tA = store.add(text("Alpha note"), sourceApp: "com.test.a")!
        check("text entry stored", store.items.count == 1 && tA.kind == .text && tA.preview == "Alpha note")
        _ = store.add(text("Alpha note"), sourceApp: "com.test.a")
        check("identical copy isn't duplicated", store.items.count == 1)
        let img = store.add(ClipSnapshot(items: [[.init(type: .png, data: pngData(w: 40, h: 30))]]), sourceApp: nil)!
        check("image entry with size and thumbnail", img.kind == .image && img.pixelWidth == 40 && img.pixelHeight == 30 && store.thumbnail(of: img) != nil)
        let tmpFile = root.appendingPathComponent("Report 2026.pdf")
        try? Data("x".utf8).write(to: tmpFile)
        let file = store.add(ClipSnapshot(items: [[.init(type: .fileURL, data: tmpFile.dataRepresentation)]]), sourceApp: nil)!
        check("file reference shows its file name", file.kind == .files && file.fileNames == ["Report 2026.pdf"])
        let url = store.add(text("https://example.com/page"), sourceApp: nil)!
        check("URL recognised", url.kind == .url && url.canPasteAsPlainText)
        let rtf = NSAttributedString(string: "Bold words", attributes: [.font: NSFont.boldSystemFont(ofSize: 12)])
        let rtfData = rtf.rtf(from: NSRange(location: 0, length: rtf.length), documentAttributes: [:])!
        let rich = store.add(ClipSnapshot(items: [[.init(type: .rtf, data: rtfData), .init(type: .string, data: Data("Bold words".utf8))]]), sourceApp: nil)!
        check("rich text offers plain-text paste", rich.kind == .richText && rich.canPasteAsPlainText)
        check("menu offers Paste as Plain Text on every text tile, not images or files", tA.offersPlainTextPaste && rich.offersPlainTextPaste && url.offersPlainTextPaste && !tA.canPasteAsPlainText && !img.offersPlainTextPaste && !file.offersPlainTextPaste)
        check("rich text keeps both representations", store.snapshot(of: rich).items.first?.count == 2)
        check("newest first", store.items.map { $0.id } == [rich.id, url.id, file.id, img.id, tA.id])

        // Pinning and ordering
        store.pin(tA.id)
        store.pin(img.id)
        check("pinned entries come first, newest pin on top", store.items.prefix(2).map { $0.id } == [img.id, tA.id] && store.pinnedCount == 2)
        let fresh = store.add(text("Fresh copy"), sourceApp: nil)!
        check("new copy goes below the pins", store.items[2].id == fresh.id)
        store.sendToTop(file.id)
        check("Send to Top: just below the pins, not pinned", store.items[2].id == file.id && store.item(file.id)?.pinned == false)
        store.sendToTop(tA.id)
        check("Send to Top ignores pinned entries", store.items.prefix(2).map { $0.id } == [img.id, tA.id])
        store.move(tA.id, toSectionIndex: 0)
        check("reorder within pinned section", store.pinned.map { $0.id } == [tA.id, img.id])
        store.move(file.id, toSectionIndex: 3)
        check("reorder within history", store.history.map { $0.id } == [fresh.id, rich.id, url.id, file.id])
        store.unpin(img.id)
        check("unpinning goes to the top of history", store.items[1].id == img.id && store.pinnedCount == 1)

        // Persistence
        let order = store.items.map { $0.id }
        let reopened = ClipStore(root: root)
        check("order and pins survive a restart", reopened.items.map { $0.id } == order && reopened.item(tA.id)?.pinned == true)
        check("bytes survive a restart", reopened.plainText(of: reopened.item(rich.id)!) == "Bold words")

        // Search
        check("search finds by text", store.search("example").map { $0.id } == [url.id])
        check("search finds by file name", store.search("report").map { $0.id } == [file.id])
        check("search needs every word", store.search("bold zebra").isEmpty)
        check("search leaves the order alone", store.items.map { $0.id } == order)
        store.appendSearchText("invoice total", to: img.id)
        check("recognised text is searchable", store.search("invoice").map { $0.id } == [img.id])

        // Tagged copies (editor) replace each other
        _ = store.add(text("Edit 1"), sourceApp: nil, tag: "edit-x")
        let e2 = store.add(text("Edit 2"), sourceApp: nil, tag: "edit-x")!
        check("tagged copies replace each other", store.items.filter { $0.tag == "edit-x" }.map { $0.id } == [e2.id])

        // Deleting
        store.delete([url.id])
        check("delete removes the entry and its files", store.item(url.id) == nil
              && !FileManager.default.fileExists(atPath: root.appendingPathComponent("items/\(url.id.uuidString)").path))

        // Selection order
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        var sel = ClipSelectionOrder()
        sel.toggle(c); sel.toggle(a); sel.toggle(d)
        check("selection numbered in click order", sel.order == [c, a, d] && sel.number(of: a) == 2)
        sel.toggle(a)
        check("unchecking removes from the sequence", sel.order == [c, d])
        sel.toggle(a)
        check("re-checking goes to the end", sel.order == [c, d, a])
        sel.selectAll([a, b, c, d])
        check("Select All numbers top to bottom", sel.order == [a, b, c, d])

        // Monitoring, on a private pasteboard
        let pb = NSPasteboard(name: NSPasteboard.Name("snipboard.selftest.\(ProcessInfo.processInfo.processIdentifier)"))
        defer { pb.releaseGlobally() }
        let mon = ClipboardMonitor(pasteboard: pb, store: store)
        mon.frontmostApp = { "com.test.editor" }
        mon.excludedApps = { ["com.test.passwords"] }
        let before = store.items.count
        pb.clearContents(); pb.setString("Copied in another app", forType: .string)
        check("another app's copy is recorded", mon.poll() && store.items.count == before + 1 && store.items[store.pinnedCount].preview == "Copied in another app")
        check("no change, nothing recorded", !mon.poll())
        let older = store.item(rich.id)!
        check("restoring an entry puts it on the clipboard", mon.restore(older) && pb.string(forType: .string) == "Bold words" && pb.data(forType: .rtf) != nil)
        check("restoring isn't recorded again", !mon.poll() && store.items.count == before + 1)
        check("plain-text restore drops formatting", mon.restore(older, plainTextOnly: true) && pb.data(forType: .rtf) == nil && pb.string(forType: .string) == "Bold words")
        pb.clearContents()
        pb.setString("secret", forType: .string)
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        check("concealed (password) copies are skipped", !mon.poll() && store.search("secret").isEmpty)
        mon.frontmostApp = { "com.test.passwords" }
        pb.clearContents(); pb.setString("from excluded app", forType: .string)
        check("copies in excluded apps are skipped", !mon.poll() && store.search("excluded").isEmpty)
        mon.frontmostApp = { "com.test.editor" }
        mon.start()
        pb.clearContents(); pb.setString("SnipBoard own copy", forType: .string)
        mon.adoptOwnWrite(text("SnipBoard own copy"))
        check("SnipBoard's own copy recorded once", store.search("own copy").count == 1 && !mon.poll())
        mon.stop()

        // Panel placement (synthetic windows on the main display)
        if let screen = NSScreen.screens.first {
            let vf = screen.visibleFrame, sf = screen.frame
            let size = NSSize(width: 360, height: 500)
            let win = NSRect(x: vf.minX + 40, y: vf.maxY - 640, width: 700, height: 600)
            let (r1, p1) = ClipPanelPositioner.frame(size: size, window: win, mouse: NSPoint(x: vf.midX, y: vf.midY))
            check("A: beside the active window, 8 pt gap, top-aligned", p1 == .besideWindow && r1.minX == win.maxX + 8 && r1.maxY == win.maxY)
            let wide = NSRect(x: vf.minX, y: vf.minY, width: vf.width - 100, height: vf.height)
            let mouse = NSPoint(x: vf.midX, y: vf.midY)
            let (r2, p2) = ClipPanelPositioner.frame(size: size, window: wide, mouse: mouse)
            check("C: no room beside it, opens by the mouse", p2 == .nearMouse && vf.contains(r2))
            let (r3, p3) = ClipPanelPositioner.frame(size: size, window: sf, mouse: mouse)
            check("B: full-screen app, bottom-right of its display", p3 == .fullScreen && abs(r3.maxX - (sf.maxX - 16)) < 0.5 && abs(r3.minY - (sf.minY + 16)) < 0.5)
            let (r4, p4) = ClipPanelPositioner.frame(size: size, window: nil, mouse: NSPoint(x: vf.maxX - 5, y: vf.minY + 5))
            check("C: mouse in a corner, panel stays fully on screen", p4 == .nearMouse && vf.contains(r4))
            let (r5, _) = ClipPanelPositioner.frame(size: NSSize(width: 360, height: 5000), window: win, mouse: mouse)
            check("panel taller than the screen is shortened to fit", vf.contains(r5))
        }

        // Full text beside the clipboard
        let quote = "I never worry about\ndiets. The only carrots\nthat interest me are the\nnumber you get in a\ndiamond."
        let five5 = store.add(text(quote), sourceApp: nil)!, three = store.add(text("First\nSecond\nThird"), sourceApp: nil)!
        let long = String(repeating: "A very long document that goes on. ", count: 600)
        let longItem = store.add(text(long), sourceApp: nil)!
        let cut = { (i: ClipItem) in ClipTileMetrics.isCutOff(i, tileWidth: 340, selectMode: false) }
        check("only tiles with more than three lines have more to show", cut(five5) && cut(longItem) && !cut(three) && !cut(img))
        check("a tile's full text is all there", store.plainText(of: five5) == quote)
        let whole = ClipFullTextView(text: quote, theme: .light, maxWidth: 420, maxHeight: 600)
        let start = ClipFullTextView(text: long, theme: ClipTheme(dark: true), maxWidth: 420, maxHeight: 600)
        check("a short text is shown whole, a very long one says it's the start", !whole.isPartial && start.isPartial && start.frame.height <= 600 && start.frame.width <= 420)
        let desk = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let atLeft = NSRect(x: 40, y: 300, width: 360, height: 500), atRight = NSRect(x: 1070, y: 300, width: 360, height: 500)
        let l = ClipFullText.side(of: atLeft, in: desk), r = ClipFullText.side(of: atRight, in: desk)
        let lf = ClipFullText.frame(size: start.frame.size, beside: atLeft, right: l.right, top: 340, in: desk)
        let rf = ClipFullText.frame(size: start.frame.size, beside: atRight, right: r.right, top: 700, in: desk)
        check("it opens on the side with room, on the screen, off the clipboard", l.right && !r.right && desk.contains(lf) && desk.contains(rf)
              && !lf.intersects(atLeft) && !rf.intersects(atRight))
        // Pictures of both, drawn without a window.
        if let out = ProcessInfo.processInfo.environment["SNIPBOARD_FULLTEXT_PICTURES"] {
            for (name, v) in [("short", whole), ("long", start)] {
                guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("fulltext-\(name).png"))
            }
        }

        // Panel height
        let now = Date()
        let five = ClipPanelPositioner.height(forTiles: 5)
        check("opens at 5 tiles by default", ClipPanelPositioner.preferredSize(fixedTiles: 0, stretch: nil, now: now).height == five)
        check("a stretched size is kept within 2 hours",
              ClipPanelPositioner.preferredSize(fixedTiles: 0, stretch: (700, now.addingTimeInterval(-3600)), now: now).height == 700)
        check("a stretched size reverts to 5 tiles after 2 hours",
              ClipPanelPositioner.preferredSize(fixedTiles: 0, stretch: (700, now.addingTimeInterval(-7300)), now: now).height == five)
        check("a fixed tile count overrides the stretched size",
              ClipPanelPositioner.preferredSize(fixedTiles: 10, stretch: (700, now), now: now).height == ClipPanelPositioner.height(forTiles: 10))

        // Clear everything
        store.clearAll()
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("items").path)) ?? []
        check("Clear All removes pinned and unpinned entries", store.items.isEmpty && leftovers.isEmpty && ClipStore(root: root).items.isEmpty)

        formatting(store)
        print("\n\(passes) passed, \(failures) failed")
        return failures == 0
    }

    /// The AI's writing tools, without a model: what each call does to a tile.
    private static func formatting(_ store: ClipStore) {
        let picnic = "Summer picnic\nJoin us on Saturday at noon. Bring a blanket, snacks and water."
        func run(_ request: String, _ calls: [(String, [String: String])], on t: String = picnic, rich: NSAttributedString? = nil) -> TileEditor {
            let e = TileEditor(text: t, rich: rich, request: request) { NSImage(data: pngData(w: 40, h: 30)) }
            e.apply(calls.map { TileTools.Call(name: $0.0, args: $0.1) })
            return e
        }
        func look(_ e: TileEditor, _ words: String) -> [NSAttributedString.Key: Any] {
            let r = (e.text.string as NSString).range(of: words)
            return r.location == NSNotFound ? [:] : e.text.attributes(at: r.location, effectiveRange: nil)
        }
        func bold(_ e: TileEditor, _ w: String) -> Bool { (look(e, w)[.font] as? NSFont).map { NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } ?? false }

        check("requests about the look get the tools", ["Change it to Georgia", "make it bold", "in red please", "use size 18", "Turn it into a bulleted list", "add the last picture I copied", "Draw a sun", "Can you make it bold?", "turn this into bullet points", "double line spacing"].allSatisfy(TileTools.wanted))
        check("other requests are rewritten as before", ["Make it shorter", "Translate it into French", "Fix the spelling", "Make this sound friendlier", "What is in this picture?", "What colour is the heading?", "how many links are there", "Summarize this text as a short list of bullet points.",
            "Rewrite this text in a more formal, professional tone.", "Make this text shorter. Keep its meaning and tone.", "Translate this text into English."].allSatisfy { !TileTools.wanted(for: $0) })

        var e = run("Make it bold", [("set_style", ["style": "bold", "phrase": "Summer picnic"])])
        check("a whole-text change isn't narrowed to the first line", bold(e, "Summer") && bold(e, "water") && e.plainWords == picnic)
        e = run("Underline the word saturday", [("set_style", ["style": "underline", "phrase": "Saturday"])])
        check("a change to a word touches only that word", look(e, "Saturday")[.underlineStyle] != nil && look(e, "Join")[.underlineStyle] == nil && look(e, " at noon")[.underlineStyle] == nil)
        e = run("make the word zebra bold", [("set_style", ["style": "bold", "phrase": "zebra"])])
        check("words that aren't there are reported, and nothing changes", e.done.isEmpty && e.notes.count == 1 && !e.isFormatted)
        e = run("Use Georgia", [("set_font", ["font": "georgia"]), ("set_style", ["style": "bold"]), ("set_color", ["color": "black"])])
        check("changes nobody asked for are left out", e.done == ["Georgia"] && (look(e, "Join")[.font] as? NSFont)?.familyName == "Georgia")
        e = run("cross out noon", [("set_font", ["font": "Courier", "phrase": "noon"])])
        check("a font nobody asked for is left out", e.done.isEmpty && !e.isFormatted)
        e = run("Set the font to Times New Roman, 14 point", [("set_size", ["points": "14", "phrase": "Summer picnic"])])
        check("a font the model forgot is still set", (look(e, "Join")[.font] as? NSFont).map { $0.familyName == "Times New Roman" && $0.pointSize == 14 } == true)
        e = run("The whole thing in bold italics", [("set_style", ["style": "bold", "phrase": "The whole thing"])])
        check("two styles named together are both set", e.done.count == 2 && bold(e, "Join"))
        e = run("italicize noon", [("set_style", ["style": "italic", "phrase": picnic])])
        check("words named outright are the ones changed", (look(e, "noon")[.font] as? NSFont).map { NSFontManager.shared.traits(of: $0).contains(.italicFontMask) } == true && look(e, "Join")[.font] as? NSFont == TileEditor.plainFont)
        check("words are named outright only when the text has them", TileTools.plainlyNamed(in: "make ten minutes orange and underlined", text: "Wait ten minutes") == "ten minutes"
            && ["make it bold", "make this text red", "bold the title", "make everything italic", "Make the text red", "center this"].allSatisfy { TileTools.plainlyNamed(in: $0, text: "The text is this title, it's red") == nil })
        e = run("1.5 line spacing", [("set_line_spacing", ["multiple": "2"])])
        check("the number in the request wins", (look(e, "Join")[.paragraphStyle] as? NSParagraphStyle)?.lineHeightMultiple == 1.5)
        e = run("Translate to German, put it in Georgia and make it bold", [("replace_text", ["new_text": "Sommerpicknick"])])
        check("a look the model forgot after translating is still set", bold(e, "Sommer") && (look(e, "Sommer")[.font] as? NSFont)?.familyName == "Georgia")
        e = run("Center the first line and underline it", [("set_alignment", ["alignment": "center", "phrase": "Summer picnic"]), ("set_style", ["style": "underline", "phrase": "Summer picnic"])])
        check("one line can be aligned on its own", (look(e, "Summer")[.paragraphStyle] as? NSParagraphStyle)?.alignment == .center && (look(e, "Join")[.paragraphStyle] as? NSParagraphStyle)?.alignment != .center && look(e, "Join")[.underlineStyle] == nil)
        e = run("bold the last sentence", [("set_style", ["style": "bold", "phrase": "Bring a blanket, snacks and water"])])
        check("a line's own full stop belongs to it", bold(e, ".") == false && (e.text.attribute(.font, at: e.text.length - 1, effectiveRange: nil) as? NSFont).map { NSFontManager.shared.traits(of: $0).contains(.boldFontMask) } == true)
        func plain(_ request: String, _ t: String = picnic) -> TileEditor? { let e = TileEditor(text: t, request: request); return e.applyPlainly() == nil ? nil : e }
        e = plain("Make the title bold and underline the last line") ?? e
        check("a plainly worded request needs no model", e.plainly && bold(e, "Summer") && !bold(e, "Join") && look(e, "Summer")[.underlineStyle] == nil && look(e, "Join")[.underlineStyle] != nil)
        e = plain("make it a numbered list and highlight buy stamps", "wash car, buy stamps, ring Dad") ?? e
        check("a list and a highlight together", e.plainWords == "1. wash car\n2. buy stamps\n3. ring Dad" && look(e, "buy")[.backgroundColor] != nil && look(e, "wash")[.backgroundColor] == nil)
        check("anything not fully understood goes to the model", ["make it bold but not the title", "everything bold except noon", "change bold to italic", "make it less red", "bold the date", "translate it and make it bold",
            "make noon bold and water italic then swap them", "no bold", "bold every other word", "make the first line bold and the rest italic", "underline the first word", "make Saturday Sunday in red", ""].allSatisfy { plain($0) == nil })
        e = plain("Make it Georgia, and the word noon bold") ?? e
        check("a look for everything and one for a word", (look(e, "Join")[.font] as? NSFont)?.familyName == "Georgia" && bold(e, "noon") && !bold(e, "Join"))
        check("a font is enough to be about the look", TileEditor(text: picnic, request: "Make it Georgia").isForTools && TileEditor(text: picnic, request: "Courier New").isForTools)
        check("questions and the saved actions aren't", (["Is this in bold?", "Are these on a list?"] + ["Make this text shorter. Keep its meaning and tone.", "Fix the spelling, grammar and punctuation. Change nothing else.", "Rewrite this text in a more formal, professional tone.",
            "Rewrite this text in a warmer, friendlier tone.", "Summarize this text as a short list of bullet points.", "Translate this text into English."]).allSatisfy { !TileEditor(text: picnic, request: $0).isForTools })
        e = run("make the title a heading and highlight noon", [("make_heading", ["phrase": "Summer picnic"]), ("set_highlight", ["color": "yellow", "phrase": "noon"])])
        check("a word in a sentence doesn't take the full stop", look(e, "noon")[.backgroundColor] != nil && look(e, ". Bring")[.backgroundColor] == nil)
        e = plain("make it Georgia and bold, and highlight noon") ?? e
        check("looks for everything stay together", bold(e, "Join") && bold(e, "noon") && look(e, "noon")[.backgroundColor] != nil && look(e, "Join")[.backgroundColor] == nil)
        let began = Date()
        _ = plain("everything bold" + String(repeating: ", everything bold", count: 10) + " zz")
        check("a long list of steps is read quickly", Date().timeIntervalSince(began) < 2)
        check("a font that isn't there isn't taken for rewriting", TileEditor(text: picnic, request: "put this into Nosuchfont, 13 pt").rewriteThenLook == nil)
        check("\"draw a picture for this\" is a picture of what the tile says", plain("draw a picture for this")?.drawings.first?.contains("Saturday") == true && plain("add a picture of this")?.drawings.first?.contains("Saturday") == true && plain("Draw me a little teapot")?.drawings.first?.contains("Saturday") == false)
        check("messages about a picture of the tile don't repeat its words", TileDrawing.describe(plain("draw this")?.drawings.first ?? "") == "a picture for this tile" && TileDrawing.describe("a cat") == "a picture of a cat")
        check("new and copied pictures are understood", plain("Draw me a little teapot")?.drawings == ["a little teapot"] && plain("add a picture of a lighthouse to it")?.drawings == ["a lighthouse"])
        let two = TileEditor(text: picnic, request: "Translate into Portuguese and centre it").rewriteThenLook
        check("rewriting, then a look", two?.rewrite == "Translate into Portuguese" && two?.look == "centre it"
            && ["Make it shorter and friendlier", "make it bold and red", "bold noon and translate it", "Translate it and bold noon"].allSatisfy { TileEditor(text: picnic, request: $0).rewriteThenLook == nil })
        _ = plain("\u{1} bold \u{2}")
        check("long and odd requests are survived", plain(String(repeating: "bold ", count: 5000)) == nil && plain("\"\" bold") == nil && plain("make it bold", "") == nil && plain("bold 😀", "😀 hi") != nil)
        check("a font that isn't installed is reported", run("use Nosuchfont font", [("set_font", ["font": "Nosuchfont"])]).notes.count == 1)
        check("fonts are found by everyday names", TileFonts.family("times new roman font") == "Times New Roman" && TileFonts.family("COURIER NEW") == "Courier New" && TileFonts.family("") == nil)
        check("colours are read", TileColors.color("Dark-Blue") != nil && TileColors.color("#1a2B3c") != nil && TileColors.color("#fff") != nil && TileColors.color("nonsense") == nil)
        e = run("bulleted list", [("make_list", ["kind": "bulleted"])], on: "eggs, milk and flour, bread, and butter.")
        check("one line of things becomes a list", e.plainWords == "\u{2022} eggs\n\u{2022} milk and flour\n\u{2022} bread\n\u{2022} butter")
        e = run("numbered list", [("make_list", ["kind": "numbered"])], on: "- Open\n- Close")
        check("old list marks are replaced", e.plainWords == "1. Open\n2. Close")
        e = run("Translate to French and make it bold", [("set_style", ["style": "bold", "phrase": "ALL"]), ("replace_text", ["new_text": "<<<\nBonjour\n>>>"])])
        check("new words come first, then their look", e.plainWords == "Bonjour" && bold(e, "Bonjour"))
        e = run("link noon to example.com", [("add_link", ["url": "example.com", "phrase": "noon"])])
        check("a link from the request is made", (look(e, "noon")[.link] as? URL)?.absoluteString == "https://example.com")
        check("a link the model made up isn't", run("add a link", [("add_link", ["url": "https://evil.test", "phrase": "noon"])]).done.isEmpty
            && run("link it to file:///etc", [("add_link", ["url": "file:///etc/passwd"])]).done.isEmpty)
        e = run("make the title a heading and centre everything", [("make_heading", ["phrase": "Summer picnic"]), ("set_alignment", ["alignment": "center"])])
        check("a heading and alignment", bold(e, "Summer") && !bold(e, "Join") && (look(e, "Join")[.paragraphStyle] as? NSParagraphStyle)?.alignment == .center)
        check("odd values are survived", run("size 9999999 spacing red", [("set_size", ["points": "nan"]), ("set_size", ["points": "1e30"]), ("set_line_spacing", ["multiple": "-4"]), ("set_color", [:]), ("nonsense", ["a": "b"])]).plainWords == picnic)
        check("an empty text is survived", run("make it bold", [("set_style", ["style": "bold"]), ("make_list", ["kind": "bulleted"]), ("make_heading", [:])], on: "").plainWords.isEmpty)

        // On a tile and back
        let plain = TileEditor(text: "hello", request: "x"); plain.replaceWords("bye")
        check("a plain rewrite stays a plain tile", plain.snapshot().items.first?.map(\.type) == [.string])
        let source = NSAttributedString(string: "hello", attributes: [.font: NSFont(name: "Georgia", size: 20)!])
        let kept = TileEditor(text: "hello", rich: source, request: "x"); kept.replaceWords("bye")
        check("a rewrite keeps the tile's own font", (kept.snapshot().rich?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.familyName == "Georgia")
        e = run("Make it Georgia and add the last picture", [("set_font", ["font": "Georgia"]), ("insert_picture", ["which": "last_copied"])])
        let item = store.add(e.snapshot(), sourceApp: Bundle.main.bundleIdentifier)!
        check("a formatted tile keeps its look and its words", item.kind == .richText && item.hasPlainText && store.plainText(of: item) == picnic
            && (store.snapshot(of: item).rich?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.familyName == "Georgia")
        check("a picture on a tile is kept and shown", store.snapshot(of: item).data(.rtfd) != nil && ClipTileMetrics.hasPicture(item) && store.thumbnail(of: item) != nil)
        check("only real drawings are let through", TileDrawing.image(from: "Here: <svg viewBox=\"0 0 200 200\"><circle cx=\"100\" cy=\"100\" r=\"50\" fill=\"black\"/></svg>") != nil
            && TileDrawing.image(from: "<svg viewBox=\"0 0 9 9\"><image href=\"file:///etc/passwd\"/></svg>") == nil && TileDrawing.image(from: "<svg viewBox=\"0 0 9 9\"></svg>") == nil && TileDrawing.image(from: "no") == nil)
        store.delete([item.id])
    }

    /// Tiles the AI has formatted, for pictures of them.
    static func populateFormatted(_ store: ClipStore, image: CGImage) {
        let t = "Summer picnic\nJoin us on Saturday at noon. Bring a blanket, snacks and water."
        for (request, calls) in [
            ("add the last picture", [("insert_picture", ["which": "last_copied"])]),
            ("brush script, size 24, blue", [("set_font", ["font": "Brush Script"]), ("set_size", ["points": "24"]), ("set_color", ["color": "blue"])]),
            ("bulleted list", [("make_list", ["kind": "bulleted"])]),
            ("title a bold heading in Georgia, underline Saturday, highlight noon yellow", [("set_font", ["font": "Georgia"]), ("make_heading", ["phrase": "Summer picnic"]),
                ("set_style", ["style": "underline", "phrase": "Saturday"]), ("set_highlight", ["color": "yellow", "phrase": "noon"])]),
            ("make it black", [("set_color", ["color": "black"])]),
        ] as [(String, [(String, [String: String])])] {
            let e = TileEditor(text: t, request: request) { NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2)) }
            e.apply(calls.map { TileTools.Call(name: $0.0, args: $0.1) })
            _ = store.add(e.snapshot(), sourceApp: Bundle.main.bundleIdentifier)
        }
    }

    /// Example history for screenshots of the clipboard (never used with the real history).
    static func populateSamples(_ store: ClipStore, image: CGImage) {
        store.postsNotifications = false
        let file = store.root.appendingPathComponent("Quarterly report 2026.pdf")
        try? Data("%PDF-1.4".utf8).write(to: file)
        let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
        let samples: [ClipSnapshot] = [
            text("Pick up dry cleaning before 5 pm and email the venue about the projector"),
            ClipSnapshot(items: [[.init(type: .fileURL, data: file.dataRepresentation)]]),
            text("https://www.example.com/articles/windows-clipboard-history"),
            ClipSnapshot(items: [[.init(type: .png, data: png)]]),
            text("4 Tips to Get More Out of the Clipboard: pin the things you paste every day, search instead of scrolling, and paste several items at once in the order you pick them."),
            text("pat@example.com"),
            text("✔︎"),
        ]
        for s in samples { _ = store.add(s, sourceApp: nil) }
        if let pinned = store.items.first(where: { $0.preview == "pat@example.com" }) { store.pin(pinned.id) }
        store.postsNotifications = true
    }
}
