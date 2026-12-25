// The screenshot editor (Mac: EditorView + CanvasView + Annotations): the snip on
// a light canvas with ballpoint pen, highlighter, eraser, shapes, text and crop, undo / redo, zoom, Save as and Copy.
// The picture and its mark-ups are drawn by one Canvas at the picture's full size, so what you see is exactly what
// gets copied or saved. Crop only changes which part of the original is shown, so undo can bring it back.
import QtQuick
import QtQuick.Controls
import QtQuick.Shapes
import QtQuick.Dialogs

Item {
    id: ed
    required property var theme
    required property var snipper
    required property var ctl
    required property var host
    clip: true

    // ---- Document ----
    property string doc: ""
    property string baseUrl: ""
    property real imgW: 0
    property real imgH: 0
    property real pointScale: 1
    property var crop: ({ x: 0, y: 0, w: 0, h: 0 })
    property var items: []
    property var undoStack: []
    property var redoStack: []
    property int undoCount: 0
    property int redoCount: 0
    property bool unsaved: false
    property string session: ""
    readonly property bool canUndo: undoCount > 0
    readonly property bool canRedo: redoCount > 0
    readonly property bool loaded: doc !== ""

    // ---- Tools (Mac defaults) ----
    property string tool: "none"          // none | pen | highlighter | eraser | shape | text
    property string penColor: "#000000"
    property real penSize: 2
    property string highlighterColor: "#FFF100"
    property real highlighterSize: 16
    property string shapeKind: "rectangle" // line | arrow | rectangle | oval
    property string shapeColor: "#E81123"
    property string shapeFill: ""
    property string textColor: "#000000"
    property real textSize: 20
    property bool cropping: false
    property var cropRect: ({ x: 0, y: 0, w: 0, h: 0 })   // while cropping, in the shown picture's pixels
    readonly property bool editingText: textBox.visible
    // Scan text (Mac: EditorView.toggleTextActions / TextActionsBar): the text found in the picture, its lines in
    // the picture's pixels, and the bar's status line while scanning.
    property bool textActionsVisible: false
    property var ocrLines: []
    property string ocrText: ""
    property string textStatus: ""
    property int scanRequest: 0

    // ---- Zoom ----
    property real zoom: 1
    property bool fitMode: true

    readonly property var swatches: [
        ["Black", "#000000"], ["White", "#FFFFFF"], ["Silver", "#C0C0C0"], ["Gray", "#808080"], ["Iron gray", "#4C4A48"], ["Dark gray", "#3B3A39"],
        ["Red", "#E81123"], ["Red-orange", "#F7630C"], ["Orange", "#FF8C00"], ["Gold", "#FFB900"], ["Yellow", "#FFF100"], ["Beige", "#F0E6D2"],
        ["Grass green", "#8CBD18"], ["Green", "#107C10"], ["Dark green", "#004B1C"], ["Teal", "#00B7C3"], ["Blue", "#0078D4"], ["Indigo", "#3A0CA3"],
        ["Violet", "#8764B8"], ["Purple", "#5C2D91"], ["Magenta", "#E3008C"], ["Light brown", "#C19C6F"], ["Brown", "#8E562E"], ["Dark brown", "#4D2E14"],
        ["Pastel pink", "#F4B7D5"], ["Pastel orange", "#FFC89A"], ["Pastel yellow", "#FFF3A3"], ["Pastel green", "#B8E6B0"], ["Pastel blue", "#A9D3F5"], ["Pastel purple", "#D2B8F0"]
    ]
    readonly property var penSizes: [1, 2, 4, 8, 12]
    readonly property var highlighterSizes: [8, 12, 16, 24, 32]
    readonly property var textSizes: [12, 16, 20, 28, 40]

    signal toolsChanged()

    Rectangle { anchors.fill: parent; color: ed.theme.canvasBg }

    // ---- Loading ----

    function load(newDoc, scale) {
        const info = JSON.parse(snipper.docInfo(newDoc))
        if (!info.ok) return false
        textBox.cancel()
        flyout.close()
        if (doc !== "" && doc !== newDoc) {
            canvas.unloadImage(baseUrl)
            snipper.dropDoc(doc)
        }
        doc = newDoc
        baseUrl = info.url
        imgW = info.w
        imgH = info.h
        pointScale = Math.max(1, scale)
        crop = { x: 0, y: 0, w: info.w, h: info.h }
        items = []
        undoStack = []
        redoStack = []
        undoCount = 0
        redoCount = 0
        unsaved = false
        tool = "none"
        cropping = false
        hideTextActions()
        session = "edit-" + Date.now() + "-" + Math.floor(Math.random() * 1e6)
        fitMode = true
        canvas.loadImage(baseUrl)
        Qt.callLater(zoomFit)
        redraw()
        toolsChanged()
        return true
    }

    function clear() {
        textBox.cancel()
        flyout.close()
        copyTimer.stop()
        if (doc !== "") {
            canvas.unloadImage(baseUrl)
            snipper.dropDoc(doc)
        }
        doc = ""
        baseUrl = ""
        items = []
        undoStack = []
        redoStack = []
        undoCount = 0
        redoCount = 0
        unsaved = false
        tool = "none"
        cropping = false
        hideTextActions()
        toolsChanged()
    }

    // ---- Zoom (Ctrl + Plus / Minus / 0 / 1) ----

    function zoomFit() {
        if (crop.w <= 0) return
        fitMode = true
        const aw = Math.max(50, flick.width - 48), ah = Math.max(50, flick.height - 48)
        zoom = Math.min(1 / pointScale, aw / crop.w, ah / crop.h)
    }
    function zoomActual() { fitMode = false; zoom = 1 / pointScale }
    function zoomBy(f) { fitMode = false; zoom = Math.min(8, Math.max(0.05, zoom * f)) }
    onWidthChanged: if (fitMode) zoomFit()
    onHeightChanged: if (fitMode) zoomFit()

    // ---- Editing ----

    function snapshot() { return { crop: Object.assign({}, crop), items: items.slice() } }
    function pushUndo() {
        undoStack.push(snapshot())
        if (undoStack.length > 100) undoStack.shift()
        redoStack = []
        undoCount = undoStack.length
        redoCount = 0
    }
    function add(a) {
        pushUndo()
        items = items.concat([a])
        didEdit()
    }
    function removeAt(i) {
        pushUndo()
        const n = items.slice()
        n.splice(i, 1)
        items = n
        didEdit()
    }
    function eraseAll() {
        if (!items.length) return
        pushUndo()
        items = []
        didEdit()
        showBanner("All mark-ups have been successfully erased.")
    }
    function restore(s) {
        const cropChanged = s.crop.w !== crop.w || s.crop.h !== crop.h || s.crop.x !== crop.x || s.crop.y !== crop.y
        crop = s.crop
        items = s.items
        if (cropChanged && fitMode) Qt.callLater(zoomFit)
    }
    function undo() {
        if (!undoStack.length) return
        commitText()
        redoStack.push(snapshot())
        restore(undoStack.pop())
        undoCount = undoStack.length
        redoCount = redoStack.length
        didEdit()
    }
    function redo() {
        if (!redoStack.length) return
        commitText()
        undoStack.push(snapshot())
        restore(redoStack.pop())
        undoCount = undoStack.length
        redoCount = redoStack.length
        didEdit()
    }
    function didEdit() {
        unsaved = true
        redraw()
        toolsChanged()
        // "Automatically copy changes": each edit goes to the clipboard, replacing this session's earlier copy in
        // clipboard history.
        if (ctl.cfg.autoCopy) copyTimer.restart()
    }

    // Choosing the active pen / highlighter / shapes / text again opens its colour and size flyout.
    function selectTool(t, anchor) {
        commitText()
        if (cropping) cancelCrop()
        if (tool === t) {
            if (t === "eraser") showEraserMenu(anchor)
            else showFlyout(t, anchor)
            return
        }
        tool = t
        flyout.close()
        toolsChanged()
    }

    // ---- Crop (Apply = Enter, Cancel = Esc) ----

    function beginCrop() {
        if (!loaded) return
        commitText()
        hideTextActions()
        cropping = true
        cropRect = { x: 0, y: 0, w: crop.w, h: crop.h }
        tool = "none"
        flyout.close()
        toolsChanged()
        mouse.forceActiveFocus()
    }
    function applyCrop() {
        if (!cropping) return
        cropping = false
        const r = cropRect
        const x0 = Math.max(0, Math.round(r.x)), y0 = Math.max(0, Math.round(r.y))
        const x1 = Math.min(crop.w, Math.round(r.x + r.w)), y1 = Math.min(crop.h, Math.round(r.y + r.h))
        if (x1 - x0 >= 1 && y1 - y0 >= 1 && (x1 - x0 !== crop.w || y1 - y0 !== crop.h)) {
            pushUndo()
            crop = { x: crop.x + x0, y: crop.y + y0, w: x1 - x0, h: y1 - y0 }
            if (fitMode) Qt.callLater(zoomFit)
            didEdit()
        } else {
            toolsChanged()
        }
    }
    function cancelCrop() {
        cropping = false
        toolsChanged()
    }

    // ---- Scan text ----

    function hideTextActions() {
        textActionsVisible = false
        ocrLines = []
        ocrText = ""
        textStatus = ""
        scanRequest++
    }
    function toggleTextActions() {
        if (!loaded) return
        commitText()
        if (cropping) cancelCrop()
        if (textActionsVisible) { hideTextActions(); toolsChanged(); return }
        textActionsVisible = true
        ocrLines = []
        ocrText = ""
        textStatus = "Scanning image for text."
        toolsChanged()
        // The picture as it is now (with its markup), read on a worker thread. Ids stay clear of Text Extractor's.
        const req = 1000000 + (++scanRequest)
        whenPainted(function () {
            if (!ed.textActionsVisible || req !== 1000000 + ed.scanRequest) return
            const path = snipper.tempPath("snipboard-scan-" + Date.now() + ".png")
            if (!renderTo(path)) { ed.textStatus = "No text detected."; return }
            snipper.scanRendered(path, ed.pointScale, req)
        })
    }
    Connections {
        target: ed.snipper
        function onOcrFinished(request, result) {
            if (!ed.textActionsVisible || request !== 1000000 + ed.scanRequest) return
            const r = JSON.parse(result)
            // Boxes come back in the shown part's pixels; markup uses the whole picture's.
            ed.ocrLines = (r.lines || []).map(l => ({ text: l.text, x: l.rect.x + ed.crop.x, y: l.rect.y + ed.crop.y, w: l.rect.w, h: l.rect.h }))
            ed.ocrText = r.ok ? r.text : ""
            ed.textStatus = ed.ocrLines.length ? "" : "No text detected."
        }
    }
    function copyAllText() {
        if (ocrText === "") { showBanner("There was no text detected."); return }
        snipper.copyText(ocrText)
        showBanner("Text copied")
    }
    // Quick redact: covers email addresses and phone numbers (PowerToys OcrRedactEMailAddresses / PhoneNumbers).
    // A match's box is its share of the line's width.
    function quickRedact() {
        const email = /[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi
        const phone = /\+?\d[\d ().-]{6,}\d/g
        let boxes = [], emails = 0, phones = 0
        for (const l of ocrLines) {
            const n = Math.max(1, l.text.length)
            const hits = []
            for (const m of l.text.matchAll(email)) hits.push([m.index, m[0].length, true])
            for (const m of l.text.matchAll(phone)) hits.push([m.index, m[0].length, false])
            for (const h of hits) {
                const x0 = l.x + l.w * h[0] / n, w = l.w * h[1] / n
                boxes.push({ type: "redact", x: x0 - 2, y: l.y - 2, w: w + 4, h: l.h + 4 })
                if (h[2]) emails++
                else phones++
            }
        }
        if (!boxes.length) { showBanner("There was no text to quick redact"); return }
        pushUndo()
        items = items.concat(boxes)
        didEdit()
        showBanner(phones + " phone numbers and " + emails + " emails redacted.")
    }

    // ---- Output ----

    // The Canvas paints on the next frame; exports wait for that.
    property bool dirty: false
    property var afterPaint: []
    function redraw() {
        dirty = true
        canvas.requestPaint()
    }
    function whenPainted(f) {
        if (!dirty && canvas.isImageLoaded(baseUrl)) f()
        else afterPaint.push(f)
    }
    // Not canvas.save(): it takes a path in some versions of Qt and a file address in others.
    function renderTo(path) {
        return snipper.savePicture(path, canvas.toDataURL(/\.jpe?g$/i.test(path) ? "image/jpeg" : "image/png"))
    }

    function copyToClipboard(tag, banner) {
        if (!loaded) return
        whenPainted(function () {
            const path = snipper.tempPath("snipboard-copy-" + Date.now() + ".png")
            const ok = renderTo(path) && snipper.copyRendered(path, tag)
            if (banner) showBanner(ok ? "Copied to clipboard" : "Couldn't copy the picture")
        })
    }

    Timer {
        id: copyTimer
        interval: 500
        onTriggered: ed.copyToClipboard(ed.session, false)
    }

    property var afterSave: null
    function saveAs(then) {
        if (!loaded) return
        commitText()
        afterSave = then || null
        saveDialog.currentFolder = snipper.folderUrl()
        saveDialog.selectedFile = snipper.folderUrl() + "/" + encodeURIComponent(snipper.saveName())
        saveDialog.open()
    }

    FileDialog {
        id: saveDialog
        title: "Save as"
        fileMode: FileDialog.SaveFile
        defaultSuffix: "png"
        nameFilters: ["PNG (*.png)", "JPEG (*.jpg *.jpeg)"]
        onAccepted: {
            let path = ed.snipper.urlToPath(selectedFile.toString())
            if (!/\.(png|jpe?g)$/i.test(path)) path += ".png"
            ed.whenPainted(function () {
                if (ed.renderTo(path)) {
                    ed.unsaved = false
                    ed.showBanner("File saved")
                    if (ed.afterSave) ed.afterSave()
                } else {
                    ed.showBanner("The file couldn't be saved")
                }
                ed.afterSave = null
            })
        }
        onRejected: ed.afterSave = null
    }

    FileDialog {
        id: openDialog
        title: "Open file"
        fileMode: FileDialog.OpenFile
        nameFilters: ["Images (*.png *.jpg *.jpeg *.gif *.bmp *.tif *.tiff *.webp)"]
        onAccepted: {
            const d = ed.snipper.openImage(selectedFile.toString())
            if (d === "") ed.showBanner("That file couldn't be opened")
            else ed.host.showEditor(d, 0)
        }
    }
    function openFile() {
        openDialog.currentFolder = snipper.folderUrl()
        openDialog.open()
    }

    // ---- Drawing (image pixels of the original snip) ----

    function rgba(hex, a) {
        return "rgba(" + parseInt(hex.substr(1, 2), 16) + "," + parseInt(hex.substr(3, 2), 16) + "," + parseInt(hex.substr(5, 2), 16) + "," + a + ")"
    }

    function strokePath(ctx, p) {
        ctx.beginPath()
        ctx.moveTo(p[0], p[1])
        if (p.length === 2) { ctx.lineTo(p[0] + 0.01, p[1]); return }
        for (let i = 2; i < p.length; i += 2) {
            const mx = (p[i - 2] + p[i]) / 2, my = (p[i - 1] + p[i + 1]) / 2
            ctx.quadraticCurveTo(p[i - 2], p[i - 1], mx, my)
        }
        ctx.lineTo(p[p.length - 2], p[p.length - 1])
    }

    function arrowHead(it) {
        const ang = Math.atan2(it.y2 - it.y1, it.x2 - it.x1)
        const head = Math.max(10, it.width * 4)
        return [[it.x2 + head * Math.cos(ang + Math.PI * 0.82), it.y2 + head * Math.sin(ang + Math.PI * 0.82)],
                [it.x2 + head * Math.cos(ang - Math.PI * 0.82), it.y2 + head * Math.sin(ang - Math.PI * 0.82)]]
    }

    function drawItem(ctx, it) {
        ctx.save()
        if (it.type === "stroke") {
            ctx.lineWidth = it.width
            ctx.lineCap = it.hl ? "square" : "round"
            ctx.lineJoin = "round"
            if (it.hl) {
                ctx.globalCompositeOperation = "qt-multiply"
                ctx.strokeStyle = rgba(it.color, 0.55)
            } else {
                ctx.strokeStyle = it.color
            }
            strokePath(ctx, it.points)
            ctx.stroke()
        } else if (it.type === "shape") {
            const x = Math.min(it.x1, it.x2), y = Math.min(it.y1, it.y2), w = Math.abs(it.x2 - it.x1), h = Math.abs(it.y2 - it.y1)
            ctx.beginPath()
            if (it.kind === "line" || it.kind === "arrow") {
                ctx.moveTo(it.x1, it.y1)
                ctx.lineTo(it.x2, it.y2)
                if (it.kind === "arrow") {
                    for (const hp of arrowHead(it)) { ctx.moveTo(it.x2, it.y2); ctx.lineTo(hp[0], hp[1]) }
                }
            } else if (it.kind === "rectangle") {
                ctx.rect(x, y, w, h)
            } else {
                ctx.ellipse(x, y, w, h)
            }
            if (it.fill !== "" && (it.kind === "rectangle" || it.kind === "oval")) {
                ctx.fillStyle = it.fill
                ctx.fill()
            }
            ctx.lineWidth = it.width
            ctx.lineCap = "round"
            ctx.lineJoin = "round"
            ctx.strokeStyle = it.color
            ctx.stroke()
        } else if (it.type === "text") {
            ctx.font = Math.round(it.size) + "px \"" + theme.fontFamily + "\""
            ctx.textBaseline = "top"
            ctx.fillStyle = it.color
            ctx.fillText(it.text, it.x, it.y)
        } else if (it.type === "redact") {
            ctx.fillStyle = "#000000"
            ctx.beginPath()
            ctx.roundedRect(it.x, it.y, it.w, it.h, 2, 2)
            ctx.fill()
        }
        ctx.restore()
    }

    // The same shapes as SVG paths, for the live preview while dragging (offset to the shown part).
    function previewPath(it) {
        if (!it) return "M0,0"
        const ox = crop.x, oy = crop.y
        if (it.type === "stroke") {
            const p = it.points
            let s = "M" + (p[0] - ox) + "," + (p[1] - oy)
            if (p.length === 2) return s + " L" + (p[0] - ox + 0.01) + "," + (p[1] - oy)
            for (let i = 2; i < p.length; i += 2) s += " L" + (p[i] - ox) + "," + (p[i + 1] - oy)
            return s
        }
        const x1 = it.x1 - ox, y1 = it.y1 - oy, x2 = it.x2 - ox, y2 = it.y2 - oy
        if (it.kind === "line" || it.kind === "arrow") {
            let s = "M" + x1 + "," + y1 + " L" + x2 + "," + y2
            if (it.kind === "arrow") {
                for (const hp of arrowHead(it)) s += " M" + x2 + "," + y2 + " L" + (hp[0] - ox) + "," + (hp[1] - oy)
            }
            return s
        }
        const x = Math.min(x1, x2), y = Math.min(y1, y2), w = Math.max(0.01, Math.abs(x2 - x1)), h = Math.max(0.01, Math.abs(y2 - y1))
        if (it.kind === "rectangle") return "M" + x + "," + y + " L" + (x + w) + "," + y + " L" + (x + w) + "," + (y + h) + " L" + x + "," + (y + h) + " Z"
        const rx = w / 2, ry = h / 2, cx = x + rx, cy = y + ry
        return "M" + (cx - rx) + "," + cy + " A" + rx + "," + ry + " 0 1 0 " + (cx + rx) + "," + cy + " A" + rx + "," + ry + " 0 1 0 " + (cx - rx) + "," + cy + " Z"
    }

    // ---- Eraser hit test ----

    function segDist(px, py, ax, ay, bx, by) {
        const dx = bx - ax, dy = by - ay, l2 = dx * dx + dy * dy
        if (l2 === 0) return Math.hypot(px - ax, py - ay)
        const t = Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / l2))
        return Math.hypot(px - (ax + t * dx), py - (ay + t * dy))
    }
    function hit(it, px, py, t) {
        if (it.type === "stroke") {
            const p = it.points
            for (let i = 0; i < p.length; i += 2) {
                const bx = i + 2 < p.length ? p[i + 2] : p[i], by = i + 2 < p.length ? p[i + 3] : p[i + 1]
                if (segDist(px, py, p[i], p[i + 1], bx, by) <= t + it.width / 2) return true
            }
            return false
        }
        if (it.type === "shape") {
            if (it.kind === "line" || it.kind === "arrow") return segDist(px, py, it.x1, it.y1, it.x2, it.y2) <= t + it.width
            const x = Math.min(it.x1, it.x2), y = Math.min(it.y1, it.y2), w = Math.abs(it.x2 - it.x1), h = Math.abs(it.y2 - it.y1)
            const outer = px >= x - t && px <= x + w + t && py >= y - t && py <= y + h + t
            if (it.fill !== "") return outer
            const i = t + it.width
            const inner = px > x + i && px < x + w - i && py > y + i && py < y + h - i
            return outer && !inner
        }
        if (it.type === "text") {
            metrics.font.pixelSize = Math.max(1, Math.round(it.size))
            metrics.text = it.text
            return px >= it.x - t && px <= it.x + metrics.advanceWidth + t && py >= it.y - t && py <= it.y + it.size * 1.3 + t
        }
        if (it.type === "redact") return px >= it.x && px <= it.x + it.w && py >= it.y && py <= it.y + it.h
        return false
    }
    TextMetrics { id: metrics; font.family: ed.theme.fontFamily }

    function eraseAt(px, py) {
        for (let i = items.length - 1; i >= 0; i--) {
            if (hit(items[i], px, py, 6 / zoom)) { removeAt(i); return }
        }
    }

    // ---- Text tool ----

    function beginText(ix, iy) {
        textBox.ix = ix
        textBox.iy = iy
        textBox.size = textSize * pointScale
        textBox.color = textColor
        input.text = ""
        textBox.visible = true
        input.forceActiveFocus()
    }
    function commitText() {
        if (!textBox.visible) return
        const s = input.text
        textBox.visible = false
        if (s.length) add({ type: "text", x: textBox.ix, y: textBox.iy, text: s, color: textBox.color, size: textBox.size })
        mouse.forceActiveFocus()
    }

    // ---- The canvas ----

    Flickable {
        id: flick
        anchors.fill: parent
        interactive: false
        clip: true
        readonly property real fw: ed.crop.w * ed.zoom
        readonly property real fh: ed.crop.h * ed.zoom
        contentWidth: Math.max(width, fw + 48)
        contentHeight: Math.max(height, fh + 48)
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
        ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded }

        Item {
            id: frame
            visible: ed.loaded
            x: Math.round((flick.contentWidth - flick.fw) / 2)
            y: Math.round((flick.contentHeight - flick.fh) / 2)
            width: flick.fw
            height: flick.fh

            // A soft shadow behind the snip.
            Repeater {
                model: 4
                Rectangle {
                    required property int index
                    x: -index * 2
                    y: -index * 2 + 2
                    width: frame.width + index * 4
                    height: frame.height + index * 4
                    radius: index * 2
                    color: Qt.rgba(0, 0, 0, 0.045 - index * 0.01)
                }
            }
            Rectangle { anchors.fill: parent; color: "white" }

            Item {
                id: stage
                width: ed.crop.w
                height: ed.crop.h
                scale: ed.zoom
                transformOrigin: Item.TopLeft
                clip: true

                Canvas {
                    id: canvas
                    width: ed.crop.w
                    height: ed.crop.h
                    renderTarget: Canvas.Image
                    renderStrategy: Canvas.Immediate
                    smooth: ed.zoom < 1
                    layer.enabled: ed.zoom < 0.99
                    layer.mipmap: true
                    layer.smooth: true
                    onImageLoaded: ed.redraw()
                    onWidthChanged: ed.redraw()
                    onHeightChanged: ed.redraw()
                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.reset()
                        ctx.clearRect(0, 0, width, height)
                        if (ed.baseUrl === "" || !isImageLoaded(ed.baseUrl)) return
                        ctx.drawImage(ed.baseUrl, -ed.crop.x, -ed.crop.y)
                        ctx.translate(-ed.crop.x, -ed.crop.y)
                        for (const it of ed.items) ed.drawItem(ctx, it)
                    }
                    onPainted: {
                        if (ed.baseUrl === "" || !isImageLoaded(ed.baseUrl)) return
                        ed.dirty = false
                        const fs = ed.afterPaint
                        ed.afterPaint = []
                        for (const f of fs) f()
                    }
                }

                // Scan text: each line of text found, lightly filled in the accent colour.
                Repeater {
                    model: ed.textActionsVisible ? ed.ocrLines : []
                    Rectangle {
                        required property var modelData
                        x: modelData.x - ed.crop.x - 2
                        y: modelData.y - ed.crop.y - 2
                        width: modelData.w + 4
                        height: modelData.h + 4
                        radius: 2
                        color: Qt.rgba(0, 0x67 / 255, 0xBF / 255, 0.16)
                        border.color: Qt.rgba(0, 0x67 / 255, 0xBF / 255, 0.7)
                        border.width: 1 / ed.zoom
                    }
                }

                // The stroke or shape being drawn, until the mouse is let go.
                Shape {
                    id: live
                    property var item: null
                    visible: item !== null
                    anchors.fill: parent
                    opacity: item && item.hl ? 0.55 : 1
                    ShapePath {
                        strokeColor: live.item ? live.item.color : "transparent"
                        strokeWidth: live.item ? live.item.width : 1
                        fillColor: live.item && live.item.type === "shape" && live.item.fill !== ""
                                   && (live.item.kind === "rectangle" || live.item.kind === "oval") ? live.item.fill : "transparent"
                        capStyle: live.item && live.item.hl ? ShapePath.SquareCap : ShapePath.RoundCap
                        joinStyle: ShapePath.RoundJoin
                        PathSvg { path: ed.previewPath(live.item) }
                    }
                }

                // Typing a text mark-up.
                Item {
                    id: textBox
                    visible: false
                    property real ix: 0
                    property real iy: 0
                    property real size: 20
                    property string color: "#000000"
                    x: ix - ed.crop.x
                    y: iy - ed.crop.y
                    width: Math.max(240 / ed.zoom, input.contentWidth + size)
                    height: size * 1.4
                    function cancel() { visible = false }
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: -2 / ed.zoom
                        color: "transparent"
                        border.color: ed.theme.accent
                        border.width: 1 / ed.zoom
                    }
                    TextInput {
                        id: input
                        anchors.fill: parent
                        color: textBox.color
                        font.family: ed.theme.fontFamily
                        font.pixelSize: Math.max(1, Math.round(textBox.size))
                        selectByMouse: true
                        Keys.onReturnPressed: ed.commitText()
                        Keys.onEnterPressed: ed.commitText()
                        Keys.onEscapePressed: { textBox.visible = false; mouse.forceActiveFocus() }
                        onActiveFocusChanged: if (!activeFocus && textBox.visible) Qt.callLater(ed.commitText)
                        Text {
                            visible: input.text === ""
                            text: "Add text"
                            color: Qt.rgba(0, 0, 0, 0.4)
                            font: input.font
                        }
                    }
                }
            }

            // Crop: the picture outside the crop box is dimmed; white edge, L-shaped corner handles, edge bars.
            Item {
                id: cropLayer
                visible: ed.cropping
                anchors.fill: parent
                readonly property real cx: ed.cropRect.x * ed.zoom
                readonly property real cy: ed.cropRect.y * ed.zoom
                readonly property real cw: ed.cropRect.w * ed.zoom
                readonly property real ch: ed.cropRect.h * ed.zoom
                readonly property color dim: Qt.rgba(0, 0, 0, 0.5)
                Rectangle { x: 0; y: 0; width: parent.width; height: cropLayer.cy; color: cropLayer.dim }
                Rectangle { x: 0; y: cropLayer.cy + cropLayer.ch; width: parent.width; height: parent.height - y; color: cropLayer.dim }
                Rectangle { x: 0; y: cropLayer.cy; width: cropLayer.cx; height: cropLayer.ch; color: cropLayer.dim }
                Rectangle { x: cropLayer.cx + cropLayer.cw; y: cropLayer.cy; width: parent.width - x; height: cropLayer.ch; color: cropLayer.dim }
                Rectangle {
                    x: cropLayer.cx
                    y: cropLayer.cy
                    width: cropLayer.cw
                    height: cropLayer.ch
                    color: "transparent"
                    border.color: "white"
                    border.width: 1
                }
                Shape {
                    anchors.fill: parent
                    ShapePath {
                        strokeColor: "white"
                        strokeWidth: 4
                        fillColor: "transparent"
                        capStyle: ShapePath.RoundCap
                        PathSvg {
                            path: {
                                const x0 = cropLayer.cx, y0 = cropLayer.cy, x1 = x0 + cropLayer.cw, y1 = y0 + cropLayer.ch
                                const mx = (x0 + x1) / 2, my = (y0 + y1) / 2, L = 16
                                const seg = (a, b, c, d) => "M" + a + "," + b + " L" + c + "," + d + " "
                                return "M" + (x0 + L) + "," + y0 + " L" + x0 + "," + y0 + " L" + x0 + "," + (y0 + L) + " "
                                     + "M" + (x1 - L) + "," + y0 + " L" + x1 + "," + y0 + " L" + x1 + "," + (y0 + L) + " "
                                     + "M" + (x1 - L) + "," + y1 + " L" + x1 + "," + y1 + " L" + x1 + "," + (y1 - L) + " "
                                     + "M" + (x0 + L) + "," + y1 + " L" + x0 + "," + y1 + " L" + x0 + "," + (y1 - L) + " "
                                     + seg(mx - 8, y0, mx + 8, y0) + seg(mx - 8, y1, mx + 8, y1)
                                     + seg(x0, my - 8, x0, my + 8) + seg(x1, my - 8, x1, my + 8)
                            }
                        }
                    }
                }
            }
        }

        MouseArea {
            id: mouse
            width: flick.contentWidth
            height: flick.contentHeight
            enabled: ed.loaded
            focus: true
            acceptedButtons: Qt.LeftButton
            preventStealing: true
            cursorShape: ed.cropping ? Qt.ArrowCursor
                       : ed.tool === "pen" || ed.tool === "highlighter" || ed.tool === "shape" ? Qt.CrossCursor
                       : ed.tool === "text" ? Qt.IBeamCursor
                       : ed.tool === "eraser" ? Qt.PointingHandCursor : Qt.ArrowCursor
            property var cropDrag: null    // {handle, sx, sy, rect}

            function ix(mx) { return ed.crop.x + (mx - frame.x) / ed.zoom }
            function iy(my) { return ed.crop.y + (my - frame.y) / ed.zoom }

            function handleAt(mx, my) {
                const c = { x: frame.x + cropLayer.cx, y: frame.y + cropLayer.cy, w: cropLayer.cw, h: cropLayer.ch }
                const pts = [[c.x, c.y], [c.x + c.w / 2, c.y], [c.x + c.w, c.y], [c.x + c.w, c.y + c.h / 2],
                             [c.x + c.w, c.y + c.h], [c.x + c.w / 2, c.y + c.h], [c.x, c.y + c.h], [c.x, c.y + c.h / 2]]
                for (let i = 0; i < pts.length; i++) {
                    if (Math.abs(mx - pts[i][0]) <= 10 && Math.abs(my - pts[i][1]) <= 10) return i
                }
                if (mx >= c.x && mx <= c.x + c.w && my >= c.y && my <= c.y + c.h) return 8
                return -1
            }

            onPressed: function (m) {
                forceActiveFocus()
                const px = ix(m.x), py = iy(m.y)
                if (ed.cropping) {
                    const h = handleAt(m.x, m.y)
                    cropDrag = h >= 0 ? { handle: h, sx: px - ed.crop.x, sy: py - ed.crop.y, rect: Object.assign({}, ed.cropRect) } : null
                    return
                }
                if (ed.tool === "pen") {
                    live.item = { type: "stroke", points: [px, py], color: ed.penColor, width: ed.penSize * ed.pointScale, hl: false }
                } else if (ed.tool === "highlighter") {
                    live.item = { type: "stroke", points: [px, py], color: ed.highlighterColor, width: ed.highlighterSize * ed.pointScale, hl: true }
                } else if (ed.tool === "shape") {
                    live.item = { type: "shape", kind: ed.shapeKind, x1: px, y1: py, x2: px, y2: py, color: ed.shapeColor, fill: ed.shapeFill,
                                  width: 3 * ed.pointScale }
                } else if (ed.tool === "eraser") {
                    ed.eraseAt(px, py)
                } else if (ed.tool === "text") {
                    if (textBox.visible) { ed.commitText(); return }
                    ed.beginText(px, py)
                }
            }
            onPositionChanged: function (m) {
                if (!pressed) return
                let px = ix(m.x), py = iy(m.y)
                if (cropDrag) {
                    const d = cropDrag, W = ed.crop.w, H = ed.crop.h
                    const lx = Math.min(Math.max(0, px - ed.crop.x), W), ly = Math.min(Math.max(0, py - ed.crop.y), H)
                    let r = Object.assign({}, d.rect)
                    const minS = 10
                    if (d.handle === 8) {
                        r.x = Math.min(Math.max(0, d.rect.x + lx - d.sx), W - r.w)
                        r.y = Math.min(Math.max(0, d.rect.y + ly - d.sy), H - r.h)
                    } else {
                        let x0 = r.x, y0 = r.y, x1 = r.x + r.w, y1 = r.y + r.h
                        if ([0, 6, 7].indexOf(d.handle) >= 0) x0 = Math.min(lx, x1 - minS)
                        if ([2, 3, 4].indexOf(d.handle) >= 0) x1 = Math.max(lx, x0 + minS)
                        if ([0, 1, 2].indexOf(d.handle) >= 0) y0 = Math.min(ly, y1 - minS)
                        if ([4, 5, 6].indexOf(d.handle) >= 0) y1 = Math.max(ly, y0 + minS)
                        r = { x: x0, y: y0, w: x1 - x0, h: y1 - y0 }
                    }
                    ed.cropRect = r
                    return
                }
                const it = live.item
                if (it && it.type === "stroke") {
                    // Shift draws a straight line.
                    const pts = (m.modifiers & Qt.ShiftModifier) ? [it.points[0], it.points[1], px, py] : it.points.concat([px, py])
                    live.item = Object.assign({}, it, { points: pts })
                } else if (it && it.type === "shape") {
                    if ((m.modifiers & Qt.ShiftModifier) && (it.kind === "rectangle" || it.kind === "oval")) {
                        const dd = Math.max(Math.abs(px - it.x1), Math.abs(py - it.y1))
                        px = it.x1 + (px >= it.x1 ? dd : -dd)
                        py = it.y1 + (py >= it.y1 ? dd : -dd)
                    }
                    live.item = Object.assign({}, it, { x2: px, y2: py })
                } else if (ed.tool === "eraser") {
                    ed.eraseAt(px, py)
                }
            }
            onReleased: {
                cropDrag = null
                const it = live.item
                live.item = null
                if (!it) return
                if (it.type === "stroke") ed.add(it)
                else if (Math.hypot(it.x2 - it.x1, it.y2 - it.y1) > 3) ed.add(it)
            }
            onCanceled: { cropDrag = null; live.item = null }
            onWheel: function (w) {
                if (w.modifiers & Qt.ControlModifier) {
                    ed.zoomBy(w.angleDelta.y > 0 ? 1.1 : 1 / 1.1)
                } else {
                    const dy = w.pixelDelta.y !== 0 ? w.pixelDelta.y : w.angleDelta.y / 2
                    const dx = w.pixelDelta.x !== 0 ? w.pixelDelta.x : w.angleDelta.x / 2
                    flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, flick.contentY - dy))
                    flick.contentX = Math.max(0, Math.min(flick.contentWidth - flick.width, flick.contentX - dx))
                }
                w.accepted = true
            }
            Keys.onPressed: function (e) {
                if (!ed.cropping) return
                if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) { ed.applyCrop(); e.accepted = true }
                else if (e.key === Qt.Key_Escape) { ed.cancelCrop(); e.accepted = true }
            }
        }
    }

    // ---- Scan text bar (Mac: TextActionsBar): Copy all text, Quick redact; a status line while scanning ----

    Rectangle {
        id: textActionsBar
        objectName: "textActionsBar"
        visible: ed.textActionsVisible
        x: Math.round(ed.width / 2 - 150)
        y: ed.height - 64
        width: 300
        height: 48
        radius: 8
        color: ed.theme.flyout
        border.color: ed.theme.flyoutStroke
        border.width: 1
        Text {
            visible: ed.textStatus !== ""
            anchors.centerIn: parent
            text: ed.textStatus
            color: ed.theme.secondary
            font.family: ed.theme.fontFamily
            font.pointSize: ed.theme.pt(14)
        }
        FluentButton {
            visible: ed.textStatus === ""
            theme: ed.theme
            style: "standard"
            x: 8
            y: 8
            width: 136
            glyph: "copy"
            title: "Copy all text"
            onClicked: ed.copyAllText()
        }
        FluentButton {
            visible: ed.textStatus === ""
            theme: ed.theme
            style: "standard"
            x: 152
            y: 8
            width: 140
            glyph: "stop"
            title: "Quick redact"
            onClicked: ed.quickRedact()
        }
    }

    // ---- Shapes bar (line, arrow, square, oval, fill, outline colour) ----

    Rectangle {
        id: shapesBar
        visible: ed.tool === "shape" && !ed.cropping
        x: Math.round(ed.width / 2 - 140)
        y: 8
        width: 280
        height: 44
        radius: 8
        color: ed.theme.flyout
        border.color: ed.theme.flyoutStroke
        border.width: 1
        readonly property var kinds: [["line", "Straight line"], ["arrow", "Arrow"], ["rectangle", "Square"], ["oval", "Oval"]]
        Repeater {
            model: 6
            Item {
                id: slot
                required property int index
                x: 6 + index * 44
                y: 4
                width: 40
                height: 36
                readonly property bool on: index < 4 ? ed.shapeKind === shapesBar.kinds[index][0] : index === 4 && ed.shapeFill !== ""
                Rectangle {
                    anchors.fill: parent
                    radius: 4
                    visible: slot.on || sma.containsMouse
                    color: slot.on ? Qt.rgba(0, 0, 0, 0.06) : ed.theme.subtleHover
                }
                Glyph {
                    visible: slot.index < 4
                    name: slot.index < 4 ? shapesBar.kinds[slot.index][0] : ""
                    color: ed.theme.text
                    x: 12
                    y: 10
                }
                Rectangle {
                    visible: slot.index === 4
                    x: 13
                    y: 11
                    width: 14
                    height: 14
                    color: ed.shapeFill !== "" ? ed.shapeFill : "transparent"
                    border.color: ed.theme.text
                    border.width: 1
                }
                Rectangle {
                    visible: slot.index === 5
                    x: 11
                    y: 9
                    width: 18
                    height: 18
                    radius: 9
                    color: ed.shapeColor
                    border.color: Qt.rgba(0, 0, 0, 0.2)
                    border.width: 1
                }
                MouseArea {
                    id: sma
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: {
                        if (slot.index < 4) ed.shapeKind = shapesBar.kinds[slot.index][0]
                        else if (slot.index === 4) ed.shapeFill = ed.shapeFill === "" ? ed.shapeColor : ""
                        else ed.showFlyout("shape", slot)
                    }
                }
                Tip {
                    theme: ed.theme
                    text: slot.index < 4 ? shapesBar.kinds[slot.index][1] : slot.index === 4 ? "Fill" : "Outline color"
                    want: sma.containsMouse && !sma.pressed
                }
            }
        }
    }

    // ---- Colour and size flyout (pen, highlighter, shapes, text) ----

    property string flyoutTool: "pen"
    function showFlyout(t, anchor) {
        flyoutTool = t
        const p = anchor.mapToItem(ed, anchor.width / 2, anchor.height)
        flyout.x = Math.round(Math.min(Math.max(4, p.x - flyout.width / 2), ed.width - flyout.width - 4))
        flyout.y = Math.round(p.y + 6)
        flyout.open()
    }
    function flyoutColor() {
        return flyoutTool === "highlighter" ? highlighterColor : flyoutTool === "shape" ? shapeColor : flyoutTool === "text" ? textColor : penColor
    }
    function flyoutSizes() { return flyoutTool === "highlighter" ? highlighterSizes : flyoutTool === "text" ? textSizes : penSizes }
    function flyoutSize() { return flyoutTool === "highlighter" ? highlighterSize : flyoutTool === "text" ? textSize : penSize }
    function setColor(c) {
        if (flyoutTool === "highlighter") highlighterColor = c
        else if (flyoutTool === "shape") { shapeColor = c; if (shapeFill !== "") shapeFill = c }
        else if (flyoutTool === "text") textColor = c
        else penColor = c
    }
    function setSize(s) {
        if (flyoutTool === "highlighter") highlighterSize = s
        else if (flyoutTool === "text") textSize = s
        else penSize = s
    }

    Popup {
        id: flyout
        width: 6 * 32 + 24
        height: 5 * 32 + 24 + (ed.flyoutTool === "text" ? 44 : 52)
        padding: 0
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        background: Rectangle {
            radius: 8
            color: ed.theme.flyout
            border.color: ed.theme.flyoutStroke
            border.width: 1
        }
        contentItem: Item {
            Repeater {
                model: ed.swatches
                Item {
                    id: sw
                    required property var modelData
                    required property int index
                    x: 12 + (index % 6) * 32 + 3
                    y: 12 + Math.floor(index / 6) * 32 + 3
                    width: 26
                    height: 26
                    readonly property bool current: ed.flyoutColor().toUpperCase() === modelData[1]
                    Rectangle {
                        visible: sw.current
                        anchors.fill: parent
                        anchors.margins: -3.5
                        radius: width / 2
                        color: "transparent"
                        border.color: ed.theme.accent
                        border.width: 2
                    }
                    Rectangle {
                        anchors.fill: parent
                        radius: 13
                        color: sw.modelData[1]
                        border.color: Qt.rgba(0, 0, 0, 0.15)
                        border.width: 1
                    }
                    MouseArea {
                        id: swma
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: ed.setColor(sw.modelData[1])
                    }
                    Tip { theme: ed.theme; text: sw.modelData[0]; want: swma.containsMouse }
                }
            }
            Text {
                visible: ed.flyoutTool === "shape"
                x: 14
                y: 12 + 5 * 32 + 14
                text: "Choose the outline color"
                color: ed.theme.secondary
                font.family: ed.theme.fontFamily
                font.pointSize: ed.theme.pt(12)
            }
            Repeater {
                model: ed.flyoutTool === "shape" ? [] : ed.flyoutSizes()
                Item {
                    id: sz
                    required property var modelData
                    required property int index
                    x: 12 + index * 39
                    y: 12 + 5 * 32 + 12
                    width: 36
                    height: 32
                    Rectangle {
                        anchors.fill: parent
                        radius: 4
                        visible: sz.modelData === ed.flyoutSize() || szma.containsMouse
                        color: sz.modelData === ed.flyoutSize() ? Qt.rgba(0, 0, 0, 0.06) : ed.theme.subtleHover
                    }
                    Text {
                        visible: ed.flyoutTool === "text"
                        anchors.centerIn: parent
                        text: sz.modelData
                        color: ed.theme.text
                        font.family: ed.theme.fontFamily
                        font.pointSize: ed.theme.pt(12)
                    }
                    Rectangle {
                        visible: ed.flyoutTool !== "text"
                        readonly property real d: Math.min(22, Math.max(3, sz.modelData * (ed.flyoutTool === "highlighter" ? 0.7 : 1.4)))
                        width: d
                        height: d
                        radius: d / 2
                        anchors.centerIn: parent
                        color: ed.flyoutColor()
                        border.color: ed.flyoutColor().toUpperCase() === "#FFFFFF" ? Qt.rgba(0, 0, 0, 0.2) : "transparent"
                        border.width: 1
                    }
                    MouseArea {
                        id: szma
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: ed.setSize(sz.modelData)
                    }
                }
            }
        }
    }

    FluentMenu { id: eraserMenu; theme: ed.theme }
    function showEraserMenu(anchor) {
        const p = anchor.mapToItem(ed, 0, anchor.height)
        eraserMenu.show([{ glyph: "eraser", title: "Erase all mark-ups", action: () => ed.eraseAll() }], p.x, p.y, true)
    }

    // ---- Banner ("Copied to clipboard", "File saved") ----

    function showBanner(text) {
        bannerText.text = text
        banner.visible = true
        bannerTimer.restart()
    }
    Rectangle {
        id: banner
        visible: false
        width: bannerText.implicitWidth + 40
        height: 44
        x: Math.round(ed.width / 2 - width / 2)
        y: ed.height - 60
        radius: 8
        color: "#F4F4F4"
        border.color: Qt.rgba(0, 0, 0, 0.1)
        border.width: 1
        Text {
            id: bannerText
            anchors.centerIn: parent
            color: ed.theme.text
            font.family: ed.theme.fontFamily
            font.pointSize: ed.theme.pt(14)
        }
    }
    Timer { id: bannerTimer; interval: 2500; onTriggered: banner.visible = false }
}
