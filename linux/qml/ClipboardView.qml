// The clipboard history (Mac: ClipboardView): the same view in the floating panel opened with the shortcut and on
// the clipboard page of the Snipper Interface. Top row: Search, Text extractor (floating panel only), AI, ··· (Select
// Mode, Clear Entire History, Clipboard Settings) and, in the floating panel, Close. Below: the search field or the
// AI box, the title, a notice, then the tiles.
import QtQuick
import QtQuick.Controls

FocusScope {
    id: panel
    focus: true

    // ---- Set by the floating panel or the Snipper Interface ----
    required property var engine           // a Clipboard (each view has its own, so each has its own search)
    required property var ai
    required property var aiCfg
    required property var appTheme
    required property var snipping
    required property var fullTextWindow
    required property var hostWindow
    // In the Snipper Interface (Mac: ClipboardView .embedded): no grab handle, Close or Text extractor button (the
    // window has its own), one click chooses a tile and a double-click pastes it.
    property bool embedded: false
    property bool shot: false
    signal closeRequested()
    signal settingsRequested(string section)
    signal editorRequested(string itemId)
    readonly property string noticeMessage: !engine.clipboardEnabled ? "Clipboard history is off, so new copies aren't recorded." : engine.notice
    readonly property real topY: embedded ? 8 : 14
    // For the tiles (their own "panel" property would hide the id).
    readonly property Item clipView: panel

    Connections {
        target: panel.engine
        function onItemsChanged() { panel.applyItems() }
    }
    Connections {
        target: panel.ai
        function onProgress(request, phase, preview, model) { panel.aiProgress(request, phase, preview, model) }
        function onFinished(request, ok, message, item, model) { panel.aiFinished(request, ok, message, item, model) }
    }

    // ---- State ----
    property bool selectMode: false
    property var selection: []          // checked ids, in click order (the paste order)
    property string selectAnchor: ""
    property bool searchActive: false
    property bool searchFromTyping: false
    property bool typeToSearch: false
    property string query: ""
    property string focusedId: ""
    property string focusArea: "list"   // list, search or control
    property int controlIndex: 0
    readonly property bool dragEnabled: !searchActive && !selectMode
    readonly property var highlightTerms: searchActive ? query.toLowerCase().split(/\s+/).filter(s => s !== "") : []
    // The AI box (Mac: Write): open, the tile it works on, the request on its way, the newest result tile.
    property bool aiActive: false
    property string aiSourceId: ""
    property string aiProfileId: ""
    property int aiRequest: 0
    property bool aiBusy: false
    property string aiResultId: ""
    readonly property bool aiShown: panel.aiCfg.showButton === true
    readonly property var controls: {
        let c = [searchButton]
        if (!embedded) c.push(textButton)
        if (aiShown) c.push(aiButton)
        c.push(moreButton)
        if (!embedded) c.push(closeButton)
        if (selectMode) c = c.concat([selectAllButton, pasteAllButton, deleteSelectedButton, cancelSelectButton])
        if (panel.noticeMessage !== "") c.push(noticeButton)
        return c
    }
    readonly property string title: aiActive ? "AI — works on the selected tile"
                                  : selectMode ? (selection.length ? selection.length + " selected" : "Select items")
                                  : (searchActive && query !== "") ? (rows.count === 1 ? "1 match" : rows.count + " matches")
                                  : "Clipboard"

    function isFocusedControl(b) { return focusArea === "control" && controls[controlIndex] === b }

    // ---- Rows (the engine's JSON applied item by item, so scrolling and hover survive updates) ----
    ListModel { id: rows }

    function rowIndex(id, from) {
        for (let i = from || 0; i < rows.count; i++) if (rows.get(i).itemId === id) return i
        return -1
    }

    function applyItems() {
        const list = JSON.parse(engine.items)
        const keep = {}
        for (const r of list) { r.sig = JSON.stringify(r); keep[r.itemId] = true }
        for (let i = rows.count - 1; i >= 0; i--) if (!keep[rows.get(i).itemId]) rows.remove(i)
        for (let i = 0; i < list.length; i++) {
            const j = rowIndex(list[i].itemId, i)
            if (j < 0) { rows.insert(i, list[i]); continue }
            if (j !== i) rows.move(j, i, 1)
            if (rows.get(i).sig !== list[i].sig) rows.set(i, list[i])
        }
        if (!searchActive) {
            const s = selection.filter(id => keep[id])
            if (s.length !== selection.length) selection = s
        }
        if (rowIndex(focusedId) < 0) focusedId = rows.count ? rows.get(0).itemId : ""
    }

    function focusedRow() {
        const i = rowIndex(focusedId)
        return i < 0 ? null : rows.get(i)
    }

    // Called each time the panel is shown: plain list, first entry focused, typing searches.
    function prepareForShow() {
        menu.close()
        if (aiActive && !aiBusy) closeAi()
        if (selectMode) setSelectMode(false)
        if (searchActive) closeSearch()
        typeToSearch = true
        searchFromTyping = false
        engine.refresh()
        applyItems()
        focusedId = rows.count ? rows.get(0).itemId : ""
        list.positionViewAtBeginning()
        setFocus("list")
    }

    readonly property bool menuOpen: menu.visible
    function closePopups() {
        menu.close()
        confirm.close()
    }
    function fullText(t, want) { if (!panel.shot) fullTextWindow.hover(t, want) }

    function focusNewest() {
        for (let i = 0; i < rows.count; i++) {
            if (rows.get(i).pinned) continue
            focusedId = rows.get(i).itemId
            scrollToFocused()
            return
        }
    }

    function applyScreenshotState() {
        if (engine.state === "clipboard-select") {
            setSelectMode(true)
            selection = [rows.get(2).itemId, rows.get(0).itemId, rows.get(3).itemId]
        } else if (engine.state === "clipboard-ai" || engine.state === "clipboard-ai-busy") {
            openAi(rows.get(1).itemId)
            aiBox.field.text = "make it more formal"
            if (engine.state === "clipboard-ai-busy") {
                aiBusy = true
                aiBox.phase = "writing"
                aiBox.busyModel = "Qwen3 8B on my server"
                aiBox.preview = "Please collect the dry cleaning before 5:00 p.m. and"
                aiBox.startedAt = Date.now() - 14000
                aiBox.elapsed = 14
            } else {
                aiResultId = rows.get(0).itemId
                aiBox.status = "“Qwen3 8B on my server” couldn't be reached, so “Gemma 3 on this computer” answered."
            }
        } else if (engine.state === "clipboard-ai-request") {
            openAi(rows.get(1).itemId)
            aiBox.field.text = "fix the spelling and make it polite"
        } else if (engine.state === "clipboard-search") {
            openSearch()
            searchBox.text = "report"
            queryEdited("report")
            searchBox.input.selectAll()
        }
    }

    function setFocus(area, index) {
        focusArea = area
        if (index !== undefined) controlIndex = index
        if (area === "ai") aiBox.field.forceActiveFocus()
        else if (area === "search") searchBox.input.forceActiveFocus()
        else {
            keys.forceActiveFocus()
            if (area === "list") {
                if (focusedId === "" && rows.count) focusedId = rows.get(0).itemId
                scrollToFocused()
            }
        }
    }

    function scrollToFocused() {
        const i = rowIndex(focusedId)
        if (i >= 0) list.positionViewAtIndex(i, ListView.Contain)
    }

    function moveFocus(d) {
        if (!rows.count) return
        const i = rowIndex(focusedId)
        const n = Math.max(0, Math.min(rows.count - 1, i + d))
        focusedId = rows.get(n).itemId
        scrollToFocused()
        if (aiActive) setAiSource(focusedId)
    }

    // ---- Actions ----
    function paste(ids, plain) {
        if (!ids.length) return
        // The floating panel gets out of the way; the Snipper Interface stays where it is, behind the app pasted into.
        if (!panel.shot && !embedded) panel.closeRequested()
        engine.paste(JSON.stringify(ids), plain)
    }

    // One click pastes in the floating panel; on the clipboard page it chooses the tile (a double-click pastes).
    function tileClicked(t) {
        focusedId = t.itemId
        if (aiActive) { setAiSource(t.itemId); setFocus("ai"); return }
        if (embedded) { setFocus("list"); return }
        paste([t.itemId], false)
    }

    // ---- AI (Mac: openWrite / submitWrite; PowerToys Advanced Paste) ----
    function isWritable(r) { return !!r && r.kind !== "files" }
    function openAi(id) {
        if (!aiShown) return
        if (searchActive) closeSearch()
        if (selectMode) setSelectMode(false)
        aiResultId = ""
        aiBox.status = ""
        aiActive = true
        if (id) focusedId = id
        if (aiProfileId === "" || !(panel.aiCfg.profiles || []).some(p => p.id === aiProfileId)) aiProfileId = panel.aiCfg.lastProfile || ""
        setAiSource(focusedId)
        setFocus("ai")
        aiBox.field.selectAll()         // typing replaces the last request
    }
    function closeAi() {
        if (aiBusy) { ai.cancel(aiRequest); aiBusy = false }
        aiActive = false
        aiSourceId = ""
        if (focusArea === "ai") setFocus("list")
    }
    function setAiSource(id) {
        const i = rowIndex(id)
        const r = i < 0 ? null : rows.get(i)
        aiSourceId = isWritable(r) ? id : ""
        aiBox.sourceMissing = r !== null && aiSourceId === ""
        aiBox.sourcePicture = aiSourceId !== "" && r.kind === "image"
        const flat = aiSourceId !== "" && !aiBox.sourcePicture ? r.display.replace(/\s+/g, " ").trim() : ""
        aiBox.sourcePreview = flat.length > 48 ? flat.substring(0, 48) + "…" : flat
    }
    function submitAi(instruction, profileId, temperature) {
        if (aiBusy) return
        instruction = (instruction || "").trim()
        if (instruction === "") { aiBox.field.forceActiveFocus(); return }
        if (aiSourceId === "") { aiBox.status = "Select a text or picture tile to work on."; aiBox.statusIsError = true; return }
        aiBox.status = ""
        aiBox.phase = "connecting"
        aiBox.preview = ""
        aiBox.busyModel = ""
        aiBox.startedAt = Date.now()
        aiBusy = true
        // A saved action's own temperature; a typed instruction uses Balanced (-1).
        aiRequest = ai.run(profileId || aiProfileId, aiSourceId, instruction, temperature === undefined ? -1 : temperature)
    }
    function runAiAction(a) {
        if (!a) return
        submitAi(a.prompt, a.model && (panel.aiCfg.profiles || []).some(p => p.id === a.model) ? a.model : aiProfileId,
                 typeof a.temperature === "number" ? a.temperature : -1)
    }
    function stopAi() {
        if (!aiBusy) return
        ai.cancel(aiRequest)
        aiBusy = false
        aiBox.status = "Stopped."
        aiBox.statusIsError = false
        setFocus("ai")
    }
    function aiProgress(request, phase, preview, model) {
        if (request !== aiRequest || !aiBusy) return
        aiBox.phase = phase
        aiBox.preview = preview
        aiBox.busyModel = model
    }
    function aiFinished(request, ok, message, item, model) {
        if (request !== aiRequest || !aiBusy) return
        aiBusy = false
        aiBox.status = message
        aiBox.statusIsError = !ok
        if (ok) {
            aiResultId = item
            list.positionViewAtBeginning()
        }
        if (aiActive && panel.visible && panel.hostWindow.visible) {
            setFocus("ai")
            // The request stays, selected, so it can be changed and tried again.
            aiBox.field.selectAll()
        }
    }
    function pickAiProfile(button) {
        const items = (panel.aiCfg.profiles || []).map(p => ({
            title: p.name, selected: p.id === (aiBox.profile ? aiBox.profile.id : ""),
            action: () => { aiProfileId = p.id; ai.setLastProfile(p.id); setFocus("ai") }
        }))
        items.push({ separator: true })
        items.push({ glyph: "settings", title: "Set up models…", action: () => panel.settingsRequested("ai") })
        const p = button.mapToItem(panel, button.width, button.height)
        menu.show(items, p.x, p.y, false)
    }

    function togglePin(id) { engine.togglePin(id) }

    function pasteFocused() {
        if (selectMode) pasteSelected()
        else if (focusedId !== "") paste([focusedId], false)
    }

    function showTileMenu(t, px, py, atMouse) {
        focusedId = t.itemId
        const items = [{ glyph: "clipboard", title: "Paste", shortcut: "Enter", action: () => paste([t.itemId], false) }]
        if (t.offersPlain) items.push({ glyph: "plainText", title: "Paste as Plain Text", action: () => paste([t.itemId], true) })
        items.push({ glyph: "copy", title: "Copy to Clipboard", action: () => engine.copyItem(t.itemId, false) })
        items.push({ separator: true })
        items.push({ glyph: t.pinned ? "pin" : "pinFilled", title: t.pinned ? "Unpin" : "Pin", action: () => togglePin(t.itemId) })
        if (!t.pinned && engine.topHistoryId !== t.itemId)
            items.push({ glyph: "sendToTop", title: "Send to Top", action: () => engine.sendToTop(t.itemId) })
        if (t.kind === "image")
            items.push({ glyph: "pen", title: "Open in SnipBoard Editor", action: () => panel.editorRequested(t.itemId) })
        if (aiShown && t.kind !== "files")
            items.push({ glyph: "intelligence", title: "AI…", action: () => openAi(t.itemId) })
        items.push({ separator: true })
        items.push({ glyph: "trash", title: "Delete", action: () => engine.deleteItems(JSON.stringify([t.itemId])) })
        if (atMouse) {
            const p = t.mapToItem(panel, px, py)
            menu.show(items, p.x, p.y - 4, true)
        } else {
            const p = t.mapToItem(panel, px + 30, py + 28)
            menu.show(items, p.x, p.y, false)
        }
    }

    function showGlobalMenu() {
        const items = [
            { glyph: "selectMode", title: selectMode ? "Leave Select Mode" : "Select Mode", action: () => setSelectMode(!selectMode) },
            { glyph: "trash", title: "Clear Entire History…", action: clearAll },
            { separator: true },
            { glyph: "settings", title: "Clipboard Settings", action: () => panel.settingsRequested("clipboard") }
        ]
        const p = moreButton.mapToItem(panel, moreButton.width, moreButton.height)
        menu.show(items, p.x, p.y, false)
    }

    function clearAll() {
        if (engine.count === 0) return
        if (!engine.confirmClear()) { engine.clearAll(); return }
        const n = engine.count, pins = engine.pinnedCount
        confirm.title = "Clear all clipboard history?"
        confirm.message = "This removes all " + n + " item" + (n === 1 ? "" : "s")
                + (pins > 0 ? ", including " + pins + " pinned" : "") + ". It can't be undone."
        confirm.open()
    }

    // ---- Search ----
    function openSearch() {
        if (aiActive) closeAi()
        searchFromTyping = false
        searchActive = true
        setFocus("search")
    }
    function queryEdited(text) {
        query = text
        engine.search(searchActive ? text : "")
        focusedId = rows.count ? rows.get(0).itemId : ""
        list.positionViewAtBeginning()
    }
    function clearSearch() {
        searchBox.text = ""
        queryEdited("")
        setFocus("search")
    }
    function closeSearch() {
        searchActive = false
        searchFromTyping = false
        searchBox.text = ""
        query = ""
        engine.search("")
        setFocus("list")
    }

    function escapeHtml(s) {
        return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    }
    // Text with the search words marked (rich text for the tile).
    function highlighted(s) {
        const low = s.toLowerCase()
        const marks = []
        for (const term of highlightTerms) {
            let i = low.indexOf(term)
            while (i >= 0) { marks.push([i, i + term.length]); i = low.indexOf(term, i + term.length) }
        }
        marks.sort((a, b) => a[0] - b[0])
        const bg = Qt.tint(appTheme.tileFill, appTheme.highlight).toString().substring(0, 7)
        let out = "", at = 0
        for (const m of marks) {
            if (m[0] < at) continue
            out += escapeHtml(s.substring(at, m[0])) + "<span style=\"background-color:" + bg + "\">"
                 + escapeHtml(s.substring(m[0], m[1])) + "</span>"
            at = m[1]
        }
        out += escapeHtml(s.substring(at))
        return "<div style=\"white-space:pre-wrap\">" + out.replace(/\n/g, "<br>") + "</div>"
    }

    // ---- Select mode ----
    function setSelectMode(on) {
        if (on && aiActive) closeAi()
        selectMode = on
        selection = []
        selectAnchor = ""
        if (!on && focusArea === "control") setFocus("list")
    }
    function toggleSelection(id, extend) {
        focusedId = id
        const a = rowIndex(selectAnchor), b = rowIndex(id)
        if (extend && a >= 0 && b >= 0) {
            const s = selection.slice()
            const step = a <= b ? 1 : -1
            for (let i = a; i !== b + step; i += step) {
                const rid = rows.get(i).itemId
                if (s.indexOf(rid) < 0) s.push(rid)
            }
            selection = s
        } else {
            const k = selection.indexOf(id)
            selection = k >= 0 ? selection.filter(x => x !== id) : selection.concat([id])
            selectAnchor = id
        }
    }
    function selectAll() {
        const s = selection.slice()
        for (let i = 0; i < rows.count; i++) if (s.indexOf(rows.get(i).itemId) < 0) s.push(rows.get(i).itemId)
        selection = s
    }
    function pasteSelected() {
        const ids = selection.slice()
        if (!ids.length) return
        setSelectMode(false)
        paste(ids, false)
    }
    function deleteSelected() {
        if (!selection.length) return
        engine.deleteItems(JSON.stringify(selection))
        selection = []
    }

    // ---- Drag to reorder (within the pinned tiles, or within history) ----
    function dragTo(t, y) {
        const i = list.indexAt(20, y)
        if (i < 0 || i === t.index) return
        if (rows.get(i).pinned !== t.pinned) return
        rows.move(t.index, i, 1)
    }
    function endDrag(t) {
        let pins = 0
        for (let i = 0; i < rows.count; i++) if (rows.get(i).pinned) pins++
        const idx = t.pinned ? t.index : t.index - pins
        engine.moveItem(t.itemId, idx)
    }

    // ---- Typing to search ----
    // Any click other than in the search box ends typing-to-search; outside the tiles it also closes a
    // search that typing started.
    function panelMouseDown(where) {
        fullTextWindow.close()
        if (where === "search" || where === "ai") { typeToSearch = false; return }
        typeToSearch = false
        if (where === "searchButton") { searchFromTyping = false; return }
        if (where === "list") return
        if (searchFromTyping && searchActive) closeSearch()
    }

    // ---- Keyboard ----
    function tab(backwards) {
        const stops = controls.map((c, i) => ({ area: "control", i: i }))
        if (searchActive) stops.push({ area: "search" })
        if (aiActive) stops.push({ area: "ai" })
        stops.push({ area: "list" })
        let cur = stops.findIndex(s => s.area === focusArea && (s.area !== "control" || s.i === controlIndex))
        if (cur < 0) cur = stops.length - 1
        const n = stops[(cur + (backwards ? stops.length - 1 : 1)) % stops.length]
        setFocus(n.area, n.i)
    }

    function handleEscape() {
        if (menu.visible) { menu.close(); return }
        if (aiActive) { if (aiBusy) stopAi(); else closeAi(); return }
        if (selectMode) { setSelectMode(false); return }
        if (searchActive) { closeSearch(); return }
        if (focusArea === "control") { setFocus("list"); return }
        if (!panel.shot) panel.closeRequested()
    }

    function isTyping(e) {
        const ch = e.text
        return !(e.modifiers & Qt.ControlModifier) && !(e.modifiers & Qt.AltModifier) && ch.length === 1
                && (ch.toLowerCase() !== ch.toUpperCase() || (ch >= "0" && ch <= "9"))
    }

    function keyPressed(e) {
        fullTextWindow.close()
        const ctrl = (e.modifiers & Qt.ControlModifier) !== 0
        const shift = (e.modifiers & Qt.ShiftModifier) !== 0
        e.accepted = true
        if (ctrl && e.key === Qt.Key_F) { openSearch(); return }
        if (ctrl && aiActive && e.key >= Qt.Key_1 && e.key <= Qt.Key_9) { runAiAction((panel.aiCfg.actions || [])[e.key - Qt.Key_1]); return }
        if (ctrl && e.key === Qt.Key_V && focusArea === "list") { pasteFocused(); return }
        const typing = isTyping(e)
        if (!typing && !searchActive && e.key !== Qt.Key_Escape) typeToSearch = false
        if (e.key === Qt.Key_Tab) { tab(false); return }
        if (e.key === Qt.Key_Backtab) { tab(true); return }
        if (e.key === Qt.Key_Escape) { handleEscape(); return }
        if (focusArea === "control") {
            const i = controlIndex
            switch (e.key) {
            case Qt.Key_Left: setFocus("control", Math.max(0, i - 1)); return
            case Qt.Key_Right: setFocus("control", Math.min(controls.length - 1, i + 1)); return
            case Qt.Key_Down: setFocus(searchActive ? "search" : aiActive ? "ai" : "list"); return
            case Qt.Key_Return: case Qt.Key_Enter: case Qt.Key_Space:
                if (controls[i]) controls[i].clicked()
                return
            }
            e.accepted = false
            return
        }
        switch (e.key) {
        case Qt.Key_Down: moveFocus(1); return
        case Qt.Key_Up:
            if (rowIndex(focusedId) <= 0) setFocus(searchActive ? "search" : aiActive ? "ai" : "control", 0)
            else moveFocus(-1)
            return
        case Qt.Key_Home: if (rows.count) { focusedId = rows.get(0).itemId; scrollToFocused() } return
        case Qt.Key_End: if (rows.count) { focusedId = rows.get(rows.count - 1).itemId; scrollToFocused() } return
        case Qt.Key_Return: case Qt.Key_Enter:
            if (selectMode) pasteSelected()
            else if (aiActive) setFocus("ai")
            else if (focusedId !== "") paste([focusedId], shift)
            return
        case Qt.Key_Space:
            if (selectMode && focusedId !== "") toggleSelection(focusedId, shift)
            return
        case Qt.Key_Delete: case Qt.Key_Backspace:
            if (selectMode) deleteSelected()
            return
        }
        if (typing && aiActive && !aiBusy) {
            // With the AI box open, typing goes into its field.
            setFocus("ai")
            aiBox.field.insert(aiBox.field.cursorPosition, e.text)
            return
        }
        if (typing && (searchActive || typeToSearch)) {
            // Typing starts a search (only until another action has been taken; then Search / Ctrl+F).
            if (!searchActive) { openSearch(); searchFromTyping = true }
            setFocus("search")
            searchBox.text += e.text
            queryEdited(searchBox.text)
            searchBox.input.cursorPosition = searchBox.text.length
            return
        }
        e.accepted = false
    }

    // The keyboard goes here while the list or a toolbar button has focus.
    Item {
        id: keys
        focus: true
        Keys.onPressed: function (e) { panel.keyPressed(e) }
    }

    // ---- Drawing ----

    // Panel background: translucent tint (KWin blurs what's behind), rounded, thin outline. The clipboard page: the
    // window's canvas colour.
    Rectangle {
        anchors.fill: parent
        radius: panel.embedded ? 0 : 10
        color: panel.embedded ? appTheme.embeddedBackground : appTheme.panelTint
        border.color: appTheme.panelStroke
        border.width: panel.embedded ? 0 : 1
    }

    // The top area moves the panel; the top and bottom edges resize it.
    MouseArea {
        x: 0
        y: 0
        width: parent.width
        height: 54
        enabled: !panel.shot && !panel.embedded
        onPressed: { panel.panelMouseDown("toolbar"); panel.hostWindow.startSystemMove() }
    }

    // Grab handle at the top centre.
    Rectangle {
        visible: !panel.embedded
        x: Math.round(panel.width / 2 - 18)
        y: 5
        width: 36
        height: 4
        radius: 2
        color: appTheme.secondary
        opacity: 0.5
    }

    IconButton {
        id: searchButton
        theme: appTheme
        glyph: "search"
        tip: "Search clipboard history"
        x: 8
        y: panel.topY
        focused: panel.isFocusedControl(this)
        onClicked: {
            panel.panelMouseDown("searchButton")
            if (panel.searchActive) panel.closeSearch()
            else panel.openSearch()
        }
    }
    // Text Extractor (both apps): the panel gets out of the way, and comes back with the text in a new tile.
    IconButton {
        id: textButton
        theme: appTheme
        visible: !panel.embedded
        glyph: "ocr"
        tip: "Text extractor (" + (snipping.cfg.textExtractorShortcut || "Meta + Shift + T") + ")"
        x: 46
        y: panel.topY
        focused: panel.isFocusedControl(this)
        onClicked: {
            panel.panelMouseDown("toolbar")
            if (!panel.shot) snipping.startExtractor("panel")
        }
    }
    IconButton {
        id: aiButton
        theme: appTheme
        visible: panel.aiShown
        glyph: "intelligence"
        tip: "AI"
        x: panel.embedded ? 46 : 84
        y: panel.topY
        toggled: panel.aiActive
        focused: panel.isFocusedControl(this)
        onClicked: {
            panel.panelMouseDown("toolbar")
            if (panel.aiActive) panel.closeAi()
            else panel.openAi("")
        }
    }
    IconButton {
        id: moreButton
        theme: appTheme
        glyph: "more"
        tip: "More"
        x: panel.width - (panel.embedded ? 44 : 82)
        y: panel.topY
        focused: panel.isFocusedControl(this)
        onClicked: { panel.panelMouseDown("toolbar"); panel.showGlobalMenu() }
    }
    IconButton {
        id: closeButton
        theme: appTheme
        visible: !panel.embedded
        glyph: "close"
        tip: "Close (Esc)"
        x: panel.width - 44
        y: panel.topY
        focused: panel.isFocusedControl(this)
        onClicked: if (!panel.shot) panel.closeRequested()
    }

    SearchBox {
        id: searchBox
        theme: appTheme
        visible: panel.searchActive
        x: 10
        y: panel.topY + 40
        width: panel.width - 20
        onEdited: function (t) { panel.queryEdited(t) }
        onCleared: panel.clearSearch()
        input.onActiveFocusChanged: if (searchBox.input.activeFocus) panel.focusArea = "search"
        onKeyPressed: function (e) {
            const shift = (e.modifiers & Qt.ShiftModifier) !== 0
            switch (e.key) {
            case Qt.Key_Down: case Qt.Key_Tab: panel.setFocus("list"); e.accepted = true; return
            case Qt.Key_Backtab: panel.setFocus("control", panel.controls.length - 1); e.accepted = true; return
            case Qt.Key_Return: case Qt.Key_Enter:
                if (panel.focusedId !== "") panel.paste([panel.focusedId], shift)
                e.accepted = true
                return
            case Qt.Key_Escape:
                if (panel.query === "") panel.closeSearch()
                else panel.clearSearch()
                e.accepted = true
                return
            }
        }
        TapHandler { onTapped: panel.panelMouseDown("search") }
    }

    readonly property real headerY: searchActive ? topY + 80 : aiActive ? topY + 40 + aiBox.height + 2 : topY + 40

    AiBox {
        id: aiBox
        theme: appTheme
        cfg: panel.aiCfg
        visible: panel.aiActive
        x: 10
        y: panel.topY + 40
        width: panel.width - 20
        profileId: panel.aiProfileId
        busy: panel.aiBusy
        hasResult: panel.aiResultId !== ""
        onSend: panel.submitAi(aiBox.field.text, "")
        onStop: panel.stopAi()
        onCloseRequested: panel.closeAi()
        onPasteResult: if (panel.aiResultId !== "") panel.paste([panel.aiResultId], false)
        onRunAction: function (a) { panel.runAiAction(a) }
        onPickProfile: function (b) { panel.pickAiProfile(b) }
        onSetUpRequested: panel.settingsRequested("ai")
        field.onActiveFocusChanged: if (aiBox.field.activeFocus) panel.focusArea = "ai"
        field.Keys.onPressed: function (e) {
            const ctrl = (e.modifiers & Qt.ControlModifier) !== 0
            if (ctrl && e.key >= Qt.Key_1 && e.key <= Qt.Key_9) { panel.runAiAction((panel.aiCfg.actions || [])[e.key - Qt.Key_1]); e.accepted = true; return }
            switch (e.key) {
            case Qt.Key_Return: case Qt.Key_Enter: panel.submitAi(aiBox.field.text, ""); e.accepted = true; return
            case Qt.Key_Escape: if (panel.aiBusy) panel.stopAi(); else panel.closeAi(); e.accepted = true; return
            case Qt.Key_Down: case Qt.Key_Tab: panel.setFocus("list"); e.accepted = true; return
            case Qt.Key_Backtab: panel.setFocus("control", panel.controls.length - 1); e.accepted = true; return
            }
        }
        TapHandler { onTapped: panel.panelMouseDown("ai") }
    }

    Text {
        x: 14
        y: panel.headerY
        height: 32
        width: panel.width - 28
        verticalAlignment: Text.AlignVCenter
        text: panel.title
        elide: Text.ElideRight
        color: appTheme.text
        font.family: appTheme.fontFamily
        font.pointSize: appTheme.pt(14)
        font.weight: Font.DemiBold
    }

    // Select-mode buttons, right-aligned in the header row.
    Row {
        visible: panel.selectMode
        layoutDirection: Qt.RightToLeft
        anchors.right: parent.right
        anchors.rightMargin: 8
        y: panel.headerY
        spacing: 2
        IconButton {
            id: cancelSelectButton
            theme: appTheme
            glyph: "close"
            tip: "Cancel selection"
            width: 34
            height: 32
            focused: panel.isFocusedControl(this)
            onClicked: panel.setSelectMode(false)
        }
        IconButton {
            id: deleteSelectedButton
            theme: appTheme
            glyph: "trash"
            tip: "Delete selected"
            width: 34
            height: 32
            enabled: panel.selection.length > 0
            focused: panel.isFocusedControl(this)
            onClicked: panel.deleteSelected()
        }
        IconButton {
            id: pasteAllButton
            theme: appTheme
            glyph: "clipboard"
            title: "Paste"
            tip: "Paste all selected, in order"
            height: 32
            enabled: panel.selection.length > 0
            focused: panel.isFocusedControl(this)
            onClicked: panel.pasteSelected()
        }
        IconButton {
            id: selectAllButton
            theme: appTheme
            glyph: "selectMode"
            title: "All"
            tip: "Select all"
            height: 32
            focused: panel.isFocusedControl(this)
            onClicked: panel.selectAll()
        }
    }

    // Notice (for example: the shortcut is taken by another app).
    Rectangle {
        id: noticeBox
        visible: panel.noticeMessage !== ""
        x: 10
        y: panel.headerY + 34
        width: panel.width - 20
        height: visible ? Math.max(40, noticeText.implicitHeight + 16) : 0
        radius: 6
        color: appTheme.dark ? "#3A3320" : "#FFF4CE"
        border.color: appTheme.tileStroke
        border.width: 1
        Text {
            id: noticeText
            x: 10
            width: noticeButton.x - 16
            anchors.verticalCenter: parent.verticalCenter
            text: panel.noticeMessage
            wrapMode: Text.Wrap
            color: appTheme.text
            font.family: appTheme.fontFamily
            font.pointSize: appTheme.pt(12)
        }
        IconButton {
            id: noticeButton
            theme: appTheme
            // History off: "Turn On" (as on the Mac). The shortcut is taken: "Settings", to choose another.
            glyph: !engine.clipboardEnabled ? "power" : "settings"
            title: !engine.clipboardEnabled ? "Turn On" : "Settings"
            height: 30
            x: parent.width - width - 6
            anchors.verticalCenter: parent.verticalCenter
            focused: panel.isFocusedControl(this)
            onClicked: {
                if (!engine.clipboardEnabled) { engine.setHistoryOn(true); panel.setFocus("list") }
                else { engine.dismissNotice(); panel.settingsRequested("") }
            }
        }
    }

    ListView {
        id: list
        x: 10
        y: noticeBox.visible ? noticeBox.y + noticeBox.height + 8 : panel.headerY + 34
        width: panel.width - 20
        height: Math.max(40, panel.height - y - 10)
        clip: true
        spacing: 6
        model: rows
        boundsBehavior: Flickable.StopAtBounds
        interactive: true
        onContentYChanged: fullTextWindow.later()
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
        delegate: Tile {
            panel: clipView
            theme: appTheme
        }
        displaced: Transition { NumberAnimation { properties: "y"; duration: 120; easing.type: Easing.OutCubic } }
        move: Transition { NumberAnimation { properties: "y"; duration: 120; easing.type: Easing.OutCubic } }
    }

    Text {
        visible: rows.count === 0
        x: 24
        y: list.y + 40
        width: panel.width - 48
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        text: panel.searchActive && panel.query !== "" ? "Nothing matches “" + panel.query + "”."
              : "Copied text, images, links and files appear here.\nPin the ones you use often."
        color: appTheme.secondary
        font.family: appTheme.fontFamily
        font.pointSize: appTheme.pt(13)
    }

    // Resize from the top and bottom edges.
    MouseArea {
        enabled: !panel.shot && !panel.embedded
        x: 10
        width: parent.width - 20
        y: 0
        height: 4
        cursorShape: Qt.SizeVerCursor
        onPressed: panel.hostWindow.startSystemResize(Qt.TopEdge)
    }
    MouseArea {
        enabled: !panel.shot && !panel.embedded
        x: 10
        width: parent.width - 20
        y: parent.height - 5
        height: 5
        cursorShape: Qt.SizeVerCursor
        onPressed: panel.hostWindow.startSystemResize(Qt.BottomEdge)
    }

    FluentMenu {
        id: menu
        theme: appTheme
        onClosed: if (panel.focusArea !== "search") keys.forceActiveFocus()
    }

    ConfirmDialog {
        id: confirm
        theme: appTheme
        confirmTitle: "Clear All"
        askAgain: true
        onConfirmed: function (dontAsk) {
            if (dontAsk) engine.setConfirmClear(false)
            engine.clearAll()
        }
        onClosed: panel.setFocus("list")
    }
}
