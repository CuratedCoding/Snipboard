// Runs a snip from start to finish (Mac: CaptureCoordinator and EditorWindows): hides SnipBoard's own windows,
// freezes the screens, shows an overlay on each, takes the chosen area, then copies / saves it and shows the
// notification or opens the editor. Also owns the Snipper Interface windows.
import QtQuick
import QtQuick.Window

Item {
    id: ctl
    required property var snipper
    required property var engine
    required property var panelWindow
    property string fontFamily: Application.font.family
    readonly property var cfg: JSON.parse(snipper.config)
    readonly property Item controller: ctl

    FluentTheme { id: snipTheme; fontFamily: ctl.fontFamily }
    readonly property var theme: snipTheme

    // ---- Capture state ----
    property bool active: false
    property string origin: "hotkey"     // "hotkey" (the shortcut, tray, --snip), "panel" or "main" (the New button)
    property bool hiddenMain: false
    property var screens: []
    property var windows: []
    property int barScreen: 0
    // Toolbars moved by their grip during this capture: {home screen: {screen, x, y}}, the corner in that screen's
    // coordinates. Every capture starts with them back at the top centre.
    property var barMoves: ({})
    property string mode: "rectangle"
    property bool quickMarkup: false
    property bool colorPicker: false
    property bool finishing: false
    // Text Extractor (Mac: TextExtractorController): the same frozen screens, but the chosen area's text is copied.
    property bool extractor: false
    property bool processing: false
    property int ocrRequest: 0
    property var ocrPending: null      // {request, doc, overlay}

    function modeGlyph(m) {
        return m === "window" ? "windowSnip" : m === "fullscreen" ? "fullscreenSnip" : m === "freeform" ? "freeformSnip" : "rectSnip"
    }
    function modeTitle(m) {
        return m === "window" ? "Window" : m === "fullscreen" ? "Full screen" : m === "freeform" ? "Freeform" : "Rectangle"
    }
    function delayGlyph(d) { return d === 3 ? "timer3" : d === 5 ? "timer5" : d === 10 ? "timer10" : "timerOff" }
    function delayTitle(d) { return d === 0 ? "No delay" : d + "-second delay" }

    // The shortcut opens the toolbar at once (no delay, like Win + Shift + S); the New button waits for the delay
    // setting and opens the editor afterwards.
    function start(from, delay) {
        if (active) {
            // The snip shortcut while Text Extractor is open goes back to snipping (Mac: switchToSnip).
            if (extractor && from === "hotkey") backToSnip()
            return
        }
        startCapture(from, delay, false)
    }

    // Meta+Shift+T, "Text extractor" in the tray menu, or the Text extractor button in the clipboard panel or the
    // Snipper Interface. While a snip
    // is open it switches the toolbar over (Mac: switchToTextExtractor).
    function startExtractor(from) {
        if (active) {
            if (!extractor) switchToExtractor()
            return
        }
        startCapture(from, 0, true)
    }

    function switchToExtractor() {
        extractor = true
        snipper.warmUpReader()
        quickMarkup = false
        colorPicker = false
        refreshOverlays()
    }
    function backToSnip() {
        if (processing) return
        extractor = false
        refreshOverlays()
        if (mode === "fullscreen") finishFull()
    }

    function startCapture(from, delay, ext) {
        active = true
        finishing = false
        extractor = ext
        processing = false
        origin = from
        mode = cfg.mode
        quickMarkup = false
        colorPicker = false
        barMoves = {}
        let hid = false
        hiddenMain = false
        if (mainWin && mainWin.visible) { mainWin.hide(); hiddenMain = true; hid = true }
        if (panelWindow.visible) { panelWindow.hidePanel(); hid = true }
        if (toast.visible) { toast.dismiss(); hid = true }
        // Give hidden windows a moment to leave the screen (KWin fades them out) before freezing it.
        if (ext) snipper.warmUpReader()
        freezeTimer.interval = delay > 0 ? delay * 1000 : (hid ? 320 : 30)
        freezeTimer.restart()
    }

    Timer {
        id: freezeTimer
        onTriggered: ctl.freeze()
    }

    function freeze() {
        const info = JSON.parse(snipper.beginCapture())
        if (!info.screens.length) { active = false; restoreMain(); return }
        windows = info.windows
        let b = 0
        if (info.toolbarOnMouse) {
            for (const s of info.screens) {
                if (info.mouse.x >= s.x && info.mouse.x < s.x + s.w && info.mouse.y >= s.y && info.mouse.y < s.y + s.h) b = s.index
            }
        }
        barScreen = b
        screens = info.screens
        if (mode === "fullscreen" && !extractor) Qt.callLater(finishFull)
    }

    Instantiator {
        id: overlays
        model: ctl.screens
        delegate: CaptureOverlay {
            required property var modelData
            scr: modelData
            // Inside a delegate the overlay's own "ctl" would shadow the id, so the controller is passed by another name.
            ctl: controller
            theme: controller.theme
            showBar: modelData.index === controller.barScreen
        }
        onObjectAdded: function (i, o) { o.present() }
    }

    function eachOverlay(f) {
        for (let i = 0; i < overlays.count; i++) {
            const o = overlays.objectAt(i)
            if (o) f(o)
        }
    }
    // The grip of `home`'s toolbar was dragged to (px, py) in overlay ov, which can be outside it: the pointer is then
    // on another screen. The toolbar stays whole on the screen the pointer is on. Works in real pixels, because
    // screens keep their real corner but are measured in scaled units.
    function moveBar(home, ov, px, py, grab, w, h) {
        const gx = ov.scr.x + px * ov.pxScale, gy = ov.scr.y + py * ov.pxScale
        const old = barMoves[home]
        let s = screens.find(t => t.index === (old ? old.screen : home))
        for (const t of screens) {
            if (gx >= t.x && gx < t.x + t.pw && gy >= t.y && gy < t.y + t.ph) { s = t; break }
        }
        if (!s) return
        const k = s.w > 0 ? s.pw / s.w : 1
        const x = Math.round(Math.max(0, Math.min((gx - s.x) / k - grab.x, s.w - w)))
        const y = Math.round(Math.max(0, Math.min((gy - s.y) / k - grab.y, s.h - h)))
        barMoves = Object.assign({}, barMoves, { [home]: { screen: s.index, x: x, y: y } })
    }
    // Let go on another screen: the keyboard (Esc, a menu's keys) follows the toolbar there.
    function barDropped(home) {
        const m = barMoves[home]
        if (m) eachOverlay(o => { if (o.scr.index === m.screen) o.takeKeyboard() })
    }
    function refreshOverlays() { eachOverlay(o => o.reset()) }

    function setMode(m) {
        mode = m
        snipper.setOption("mode", JSON.stringify(m))
        refreshOverlays()
        if (m === "fullscreen") finishFull()
    }
    function toggleMarkup() {
        quickMarkup = !quickMarkup
        colorPicker = false
        if (quickMarkup && mode !== "rectangle") setMode("rectangle")
        else refreshOverlays()
    }
    function togglePicker() {
        colorPicker = !colorPicker
        quickMarkup = false
        refreshOverlays()
    }
    function pixelColor(screen, x, y) { return snipper.pixelColor(screen, x, y) }
    function grabKeyboard(title) { return snipper.grabKeyboard(title) }

    function pickedColor(hex) {
        if (hex !== "") {
            snipper.copyText(hex)
            toast.showText("Color copied", hex)
        }
        cancel()
    }

    function finishRegion(ov, r, mask) {
        if (finishing) return
        finishing = true
        const doc = snipper.captureRegion(ov.scr.index, r.x, r.y, r.w, r.h, JSON.stringify(mask), JSON.stringify(ov.ink))
        if (doc === "") { cancel(); return }
        ov.flash(r, function () { ctl.close(); ctl.deliver(doc) })
    }

    function finishFull() {
        if (finishing || !screens.length) return
        finishing = true
        const doc = snipper.captureFull()
        if (doc === "") { cancel(); return }
        let first = true
        eachOverlay(o => o.flash({ x: 0, y: 0, w: o.width, h: o.height }, function () {
            if (!first) return
            first = false
            ctl.close()
            ctl.deliver(doc)
        }))
    }

    function cancel() {
        close()
        restoreMain()
    }

    function close() {
        if (ocrPending) { snipper.dropDoc(ocrPending.doc); ocrPending = null }
        screens = []
        windows = []
        active = false
        extractor = false
        processing = false
        snipper.endCapture()
    }

    // ---- Text Extractor ----
    // A dragged area, or for a click (under 3 pixels) a 600 × 120 band round it and the word under the pointer
    // (Mac: TextExtractorController.extract).
    function extract(ov, r, click) {
        if (processing) return
        let band = r
        let px = 0, py = 0
        if (click) {
            const x0 = Math.max(0, click.x - 300), y0 = Math.max(0, click.y - 60)
            const x1 = Math.min(ov.width, click.x + 300), y1 = Math.min(ov.height, click.y + 60)
            band = { x: Math.floor(x0), y: Math.floor(y0), w: Math.ceil(x1 - Math.floor(x0)), h: Math.ceil(y1 - Math.floor(y0)) }
            px = (click.x - band.x) * ov.pxScale
            py = (click.y - band.y) * ov.pxScale
        }
        const doc = snipper.captureRegion(ov.scr.index, band.x, band.y, band.w, band.h, "[]", "[]")
        if (doc === "") return
        const m = click ? "word" : cfg.extractorTable ? "table" : cfg.extractorSingleLine ? "singleLine" : "region"
        ocrRequest++
        ocrPending = { request: ocrRequest, doc: doc, overlay: ov }
        processing = true
        snipper.recognize(doc, m, px, py, ov.pxScale, ocrRequest)
    }

    Connections {
        target: ctl.snipper
        function onOcrFinished(request, result) {
            if (!ctl.ocrPending || request !== ctl.ocrPending.request) return
            const p = ctl.ocrPending
            ctl.ocrPending = null
            ctl.snipper.dropDoc(p.doc)
            ctl.processing = false
            const r = JSON.parse(result)
            if (r.ok && r.text !== "") {
                ctl.snipper.copyText(r.text)
                ctl.textCopied(r.text)
            } else {
                p.overlay.showError(r.ok ? "No text was found in this selection." : r.error)
            }
        }
    }

    // The text is on the clipboard: the clipboard panel opens with it. The Snipper Interface stays away, also when it
    // was open before (both apps). With clipboard history off there's nothing to show there, so a notification says it.
    function textCopied(text) {
        close()
        hiddenMain = false
        if (engine.clipboardEnabled) panelWindow.showNewest()
        else toast.showText("Text copied", text.replace(/\s+/g, " ").substring(0, 80))
    }

    function extractorSettings() {
        cancel()
        engine.settingsRequested("textExtractor")
    }

    function restoreMain() {
        if (hiddenMain && mainWin) { mainWin.show(); mainWin.raise(); mainWin.requestActivate() }
        hiddenMain = false
    }

    // What happens right after a snip: clipboard and auto-save (in Rust), then the editor (from the main window,
    // or if it was open) or the notification.
    function deliver(doc) {
        const r = JSON.parse(snipper.deliver(doc))
        const editor = origin === "main" || hiddenMain
        hiddenMain = false
        if (editor) openInEditor(doc, 0)
        else if (!r.snipThenClose) toast.showSnip(r)
        else snipper.dropDoc(doc)
    }

    // ---- The Snipper Interface windows ----
    property var mainWin: null
    property var extraWins: []
    Component {
        id: windowComponent
        SnipperWindow {}
    }

    function makeWindow() {
        return windowComponent.createObject(null, { snipper: ctl.snipper, engine: ctl.engine, ctl: ctl, fontFamily: ctl.fontFamily })
    }
    function getMain() {
        if (!mainWin) mainWin = makeWindow()
        return mainWin
    }
    function openMain() {
        const w = getMain()
        w.present()
    }
    // Settings: a page of the main window (the tray menu, the clipboard's ··· menu, Text Extractor, `snipboard
    // --settings`). It goes back to the page that was showing, or closes the window if none was open; from the
    // floating clipboard, the clipboard comes back too (Mac: AppDelegate.openSettings(fromPanel:)).
    function openSettings(section, fromPanel) {
        const open = mainWin !== null && mainWin.visible
        getMain().showSettings(section, { page: open ? mainWin.page : null, reopenPanel: fromPanel === true })
    }
    // "Open in SnipBoard Editor" on a picture tile in the floating panel.
    function openClipImage(clipEngine, itemId) {
        const doc = clipEngine.imageDoc(itemId)
        if (doc !== "") openInEditor(doc, 0)
    }
    // Opens a picture in the main window, or in a new window when "Multiple windows" is on and the main window
    // already shows a snip (Mac: EditorWindows.open).
    function openInEditor(doc, scale) {
        if (cfg.multipleWindows && mainWin && mainWin.visible && mainWin.hasSnip) {
            const w = makeWindow()
            extraWins = extraWins.concat([w])
            w.x = mainWin.x + 24
            w.y = mainWin.y + 24
            w.placed = true
            w.showEditor(doc, scale)
            return
        }
        getMain().showEditor(doc, scale)
    }
    function windowClosed(w) {
        if (w !== mainWin) {
            extraWins = extraWins.filter(x => x !== w)
            w.destroy()
        }
    }

    Toast {
        id: toast
        ctl: ctl
        theme: ctl.theme
    }

    // ---- Pictures for comparing with the Mac (--screenshot … --state snipper | editor | capture | toast) ----
    function takeScreenshot(state) {
        if (state === "toast") {
            const doc = snipper.sampleDoc()
            toast.showSnip({ doc: doc, url: "image://snip/" + doc, w: 1200, h: 760, outcome: "saved" })
            toast.screenshotTimer.start()
            return
        }
        if (state === "capture" || state === "extractor") {
            captureShot.extractorBar = state === "extractor"
            captureShot.show()
            captureShotTimer.start()
            return
        }
        const w = getMain()
        if (state.startsWith("settings")) {
            // As the Mac's Settings pictures: 560 wide.
            w.width = 560
            w.height = 642
            w.placed = true
        } else if (state === "snipper-clipboard") {
            // As the Mac's clipboard page picture: 620 × 700 with its 32 px title bar.
            w.width = 620
            w.height = 668
            w.placed = true
            w.present()
        } else if (state.startsWith("editor")) {
            w.width = state === "editor-compact" ? 700 : 1000
            w.height = 608
            w.placed = true
            w.showEditor(snipper.sampleDoc(), 2)
            w.width = state === "editor-compact" ? 700 : 1000
            w.height = 608
        } else {
            w.present()
        }
        w.takeScreenshot(state)
    }

    // The floating toolbar on a dark desktop, as the Mac's toolbar picture shows it.
    Window {
        id: captureShot
        property bool extractorBar: false
        width: 498
        height: 239
        visible: false
        flags: Qt.Window
        Rectangle {
            id: captureShotContent
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0; color: "#323C48" }
                GradientStop { position: 1; color: "#2A313A" }
            }
            CaptureBar {
                visible: !captureShot.extractorBar
                theme: ctl.theme
                ctl: ctl
                x: Math.round(parent.width / 2 - width / 2) + 1
                y: 8
            }
            ExtractorBar {
                visible: captureShot.extractorBar
                theme: ctl.theme
                ctl: ctl
                x: Math.round(parent.width / 2 - width / 2)
                y: 8
            }
        }
        Timer {
            id: captureShotTimer
            interval: 1200
            onTriggered: captureShotContent.grabToImage(function (r) {
                r.saveToFile(ctl.engine.screenshot)
                Qt.quit()
            })
        }
    }
}
