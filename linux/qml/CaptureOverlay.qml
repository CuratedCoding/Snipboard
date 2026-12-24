// The snip overlay for one screen (Mac: SelectionOverlayWindow / SelectionOverlayView). It shows the frozen screen
// dimmed ("smoke") and lets you pick the area: drag a rectangle, click a window, take the full screen, or draw a
// freeform outline. Quick markup draws red ink first; the color picker copies a pixel's colour. Esc or a right-click
// cancels. The window manager doesn't manage it, so it covers panels and appears at once.
//
// In Text Extractor (PowerToys OverlayPage) every screen is masked at 0.4 and has the toolbar; the dragged area is
// clear with a 1 px white outline, Shift moves it, and a click reads the word under the pointer. S and T switch
// Single line and Table, 1–9 pick a language, the Menu key or Shift+F10 opens the right-click menu. A spinner shows
// while the text is read; if none is found, PowerToys' message appears under the toolbar and you can try again.
import QtQuick
import QtQuick.Shapes
import QtQuick.Window

Window {
    id: ov
    required property var scr          // {index, x, y, w, h, pw, url}
    required property var ctl          // the Snipping controller
    required property var theme
    property bool showBar: false
    property real barFade: 1           // the toolbar's way in
    property real barSlide: 0
    title: "SnipBoard Snip " + scr.index
    flags: Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.BypassWindowManagerHint
    x: scr.x
    y: scr.y
    width: scr.w
    height: scr.h
    color: "black"
    visible: false

    readonly property real pxScale: scr.w > 0 ? scr.pw / scr.w : 1
    readonly property string mode: ctl.mode
    readonly property bool extractor: ctl.extractor
    readonly property bool crosshair: extractor || ctl.colorPicker || ctl.quickMarkup || mode === "rectangle" || mode === "freeform"
    readonly property bool processingHere: ctl.processing && ctl.ocrPending !== null && ctl.ocrPending.overlay === ov

    // Selection state, in this screen's coordinates.
    property var dragStart: null
    property var sel: null             // {x, y, w, h}
    property var lasso: []             // [x, y, x, y, …]
    property var hoverWin: null        // {x, y, w, h}
    property var ink: []               // finished quick-markup strokes
    property var liveInk: null
    property point picker: Qt.point(-1, -1)
    property string pickerHex: ""
    property bool done: false
    property string errorText: ""
    property point lastPoint: Qt.point(0, 0)

    function reset() {
        dragStart = null; sel = null; lasso = []; hoverWin = null; done = false; errorText = ""
        inkCanvas.requestPaint()
    }
    function showError(t) { errorText = t }

    function present() {
        reset()
        ink = []
        show()
        raise()
        takeKeyboard()
        if (showBar) barIn.restart()
    }
    function takeKeyboard() {
        requestActivate()
        root.forceActiveFocus()
        grabTimer.tries = 0
        grabTimer.restart()
    }

    // The keyboard is taken so Esc works; while the shortcut's keys are still held this can fail, so it retries.
    Timer {
        id: grabTimer
        property int tries: 0
        interval: 40
        repeat: true
        onTriggered: {
            tries++
            if (!ov.visible || ov.ctl.grabKeyboard(ov.title) || tries > 60) stop()
        }
    }

    function rectPath(x, y, w, h) { return "M" + x + "," + y + " h" + w + " v" + h + " h" + (-w) + " Z " }
    function roundPath(x, y, w, h, r) {
        return "M" + (x + r) + "," + y + " H" + (x + w - r) + " A" + r + "," + r + " 0 0 1 " + (x + w) + "," + (y + r)
             + " V" + (y + h - r) + " A" + r + "," + r + " 0 0 1 " + (x + w - r) + "," + (y + h)
             + " H" + (x + r) + " A" + r + "," + r + " 0 0 1 " + x + "," + (y + h - r)
             + " V" + (y + r) + " A" + r + "," + r + " 0 0 1 " + (x + r) + "," + y + " Z "
    }
    function lassoPath() {
        if (lasso.length < 4) return ""
        let s = "M" + lasso[0] + "," + lasso[1]
        for (let i = 2; i + 1 < lasso.length; i += 2) s += " L" + lasso[i] + "," + lasso[i + 1]
        return s + " Z "
    }
    readonly property string holePath: extractor ? (dragStart && sel && sel.w > 0 && sel.h > 0 ? rectPath(sel.x, sel.y, sel.w, sel.h) : "")
                                     : (sel && sel.w > 0 && sel.h > 0) ? rectPath(sel.x, sel.y, sel.w, sel.h)
                                     : lasso.length >= 4 ? lassoPath()
                                     : hoverWin ? roundPath(hoverWin.x, hoverWin.y, hoverWin.w, hoverWin.h, Math.min(10, hoverWin.w / 2, hoverWin.h / 2))
                                     : ""

    function windowAt(lx, ly) {
        const gx = lx + scr.x, gy = ly + scr.y
        for (const w of ctl.windows) {
            if (gx >= w.x && gx < w.x + w.w && gy >= w.y && gy < w.y + w.h) {
                const x0 = Math.max(0, w.x - scr.x), y0 = Math.max(0, w.y - scr.y)
                const x1 = Math.min(scr.w, w.x + w.w - scr.x), y1 = Math.min(scr.h, w.y + w.h - scr.y)
                return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 }
            }
        }
        return null
    }

    // Text Extractor's languages (the toolbar list and the menu, as many as fit).
    function extractorLanguages() { return JSON.parse(ctl.snipper.ocrLanguages()).slice(0, 13) }
    function setLanguage(code) { ctl.snipper.setOption("ocrLanguage", JSON.stringify(code)) }
    function toggleSingleLine() { ctl.snipper.setOption("extractorSingleLine", JSON.stringify(!ctl.cfg.extractorSingleLine)) }
    function toggleTable() { ctl.snipper.setOption("extractorTable", JSON.stringify(!ctl.cfg.extractorTable)) }

    // Text Extractor's right-click menu (PowerToys ContextMenuFlyout): the languages, then Single line, Table,
    // Settings and Cancel.
    function extractorMenu(mx, my) {
        const c = ctl.cfg
        const langs = extractorLanguages().map(l => ({ title: l.title, selected: c.ocrLanguage === l.code, action: () => setLanguage(l.code) }))
        menu.show(langs.concat([
            { separator: true },
            { title: "Format result as a single line (S)", checked: c.extractorSingleLine, action: toggleSingleLine },
            { title: "Format result as a table (T)", checked: c.extractorTable, action: toggleTable },
            { separator: true },
            { title: "Settings", action: () => ctl.extractorSettings() },
            { separator: true },
            { title: "Cancel (Esc)", action: () => ctl.cancel() }
        ]), mx, my, true)
    }

    // SnapshotTakenAnimation: an accent fill up to 0.4 opacity and a white outline, 0.3 s, then the snip is taken.
    function flash(r, then) {
        done = true
        flashRect.x = r.x; flashRect.y = r.y; flashRect.width = r.w; flashRect.height = r.h
        flashAnim.then = then
        flashAnim.restart()
    }

    Item {
        id: root
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: { if (!menu.visible) ov.ctl.cancel() }
        Keys.onPressed: function (e) {
            // The global shortcuts can't fire while this window holds the keyboard (Mac: a shortcut during a snip
            // switches tools).
            const sc = ov.ctl.snipper.shortcutFor(e.key, e.modifiers)
            if (sc === "textExtractor") { ov.ctl.startExtractor("hotkey"); e.accepted = true; return }
            if (sc === "snip") { ov.ctl.start("hotkey", 0); e.accepted = true; return }
            if (ov.extractor) {
                // PowerToys' keys (OverlayPage HandleOverlayKey).
                if (menu.visible || (e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) return
                if (e.key === Qt.Key_Menu || (e.key === Qt.Key_F10 && (e.modifiers & Qt.ShiftModifier))) {
                    ov.extractorMenu(area.mouseX, area.mouseY); e.accepted = true
                } else if (e.key === Qt.Key_S) {
                    ov.toggleSingleLine(); e.accepted = true
                } else if (e.key === Qt.Key_T) {
                    ov.toggleTable(); e.accepted = true
                } else if (e.key >= Qt.Key_1 && e.key <= Qt.Key_9) {
                    const l = ov.extractorLanguages()[e.key - Qt.Key_1]
                    if (l) ov.setLanguage(l.code)
                    e.accepted = true
                }
                return
            }
            if (e.key === Qt.Key_E && (e.modifiers & Qt.ControlModifier)) { ov.ctl.toggleMarkup(); e.accepted = true }
        }

        Image {
            anchors.fill: parent
            source: ov.scr.url
            cache: false
            smooth: ov.pxScale !== 1
            fillMode: Image.Stretch
        }

        // Smoke everywhere except the area being picked.
        Shape {
            anchors.fill: parent
            ShapePath {
                fillRule: ShapePath.OddEvenFill
                fillColor: Qt.rgba(0, 0, 0, ov.extractor ? 0.4 : 0.3)
                strokeColor: "transparent"
                PathSvg { path: ov.rectPath(0, 0, ov.width, ov.height) + (ov.ctl.colorPicker ? "" : ov.holePath) }
            }
        }

        // Quick-markup ink and the freeform outline.
        Canvas {
            id: inkCanvas
            anchors.fill: parent
            onPaint: {
                const c = getContext("2d")
                c.clearRect(0, 0, width, height)
                c.lineCap = "round"
                c.lineJoin = "round"
                c.strokeStyle = "#E81123"
                c.lineWidth = 4
                const strokes = ov.liveInk ? ov.ink.concat([ov.liveInk]) : ov.ink
                for (const s of strokes) {
                    if (s.length < 2) continue
                    c.beginPath()
                    c.moveTo(s[0], s[1])
                    if (s.length === 2) c.lineTo(s[0] + 0.01, s[1])
                    for (let i = 2; i + 1 < s.length; i += 2) {
                        const mx = (s[i - 2] + s[i]) / 2, my = (s[i - 1] + s[i + 1]) / 2
                        c.quadraticCurveTo(s[i - 2], s[i - 1], mx, my)
                    }
                    if (s.length > 2) c.lineTo(s[s.length - 2], s[s.length - 1])
                    c.stroke()
                }
                if (ov.lasso.length >= 4) {
                    c.strokeStyle = "white"
                    c.lineWidth = 2
                    c.beginPath()
                    c.moveTo(ov.lasso[0], ov.lasso[1])
                    for (let i = 2; i + 1 < ov.lasso.length; i += 2) c.lineTo(ov.lasso[i], ov.lasso[i + 1])
                    c.stroke()
                }
            }
        }

        // Selected rectangle: a thin white edge and its size in pixels.
        Rectangle {
            visible: !ov.extractor && ov.sel !== null && ov.sel.w > 0 && ov.sel.h > 0
            x: ov.sel ? ov.sel.x - 1 : 0
            y: ov.sel ? ov.sel.y - 1 : 0
            width: ov.sel ? ov.sel.w + 2 : 0
            height: ov.sel ? ov.sel.h + 2 : 0
            color: "transparent"
            border.color: Qt.rgba(1, 1, 1, 0.9)
            border.width: 1
        }
        Rectangle {
            id: sizeLabel
            visible: !ov.extractor && ov.sel !== null && ov.sel.w > 0 && ov.sel.h > 0 && !ov.done
            readonly property string label: ov.sel ? Math.round(ov.sel.w * ov.pxScale) + " x " + Math.round(ov.sel.h * ov.pxScale) : ""
            width: sizeText.implicitWidth + 16
            height: 24
            radius: 4
            x: ov.sel ? Math.max(4, ov.sel.x + ov.sel.w - width) : 0
            y: ov.sel ? (ov.sel.y + ov.sel.h + 6 + 24 > ov.height - 4 ? ov.sel.y + ov.sel.h - 30 : ov.sel.y + ov.sel.h + 6) : 0
            color: "#F9F9F9"
            border.color: Qt.rgba(0, 0, 0, 0.1)
            Text {
                id: sizeText
                anchors.centerIn: parent
                text: sizeLabel.label
                color: ov.theme.text
                font.family: ov.theme.fontFamily
                font.pointSize: ov.theme.pt(12)
            }
        }

        // Text Extractor's selection: a white outline 1 px wide, just outside the area (PowerToys
        // NativeSelectionWindow).
        Rectangle {
            objectName: "extractorSelection"
            visible: ov.extractor && ov.dragStart !== null && ov.sel !== null && (ov.sel.w > 0 || ov.sel.h > 0)
            x: ov.sel ? ov.sel.x - 1 : 0
            y: ov.sel ? ov.sel.y - 1 : 0
            width: ov.sel ? ov.sel.w + 2 : 0
            height: ov.sel ? ov.sel.h + 2 : 0
            color: "transparent"
            border.color: "white"
            border.width: 1
        }

        // Window mode: the window under the pointer, outlined in the accent colour.
        Rectangle {
            visible: !ov.extractor && ov.hoverWin !== null && !ov.ctl.colorPicker
            x: ov.hoverWin ? ov.hoverWin.x + 1 : 0
            y: ov.hoverWin ? ov.hoverWin.y + 1 : 0
            width: ov.hoverWin ? ov.hoverWin.w - 2 : 0
            height: ov.hoverWin ? ov.hoverWin.h - 2 : 0
            radius: 10
            color: "transparent"
            border.color: ov.theme.accent
            border.width: 2
        }

        // Color picker: a magnifier with the colour's hex value.
        Rectangle {
            id: lens
            visible: ov.ctl.colorPicker && ov.picker.x >= 0
            width: 120
            height: 148
            radius: 8
            clip: true
            color: "#F9F9F9"
            x: ov.picker.x + 20 + width > ov.width ? ov.picker.x - 20 - width : ov.picker.x + 20
            y: ov.picker.y + 20 + height > ov.height ? ov.picker.y - 20 - height : ov.picker.y + 20
            Item {
                width: 120
                height: 120
                clip: true
                Image {
                    source: ov.scr.url
                    cache: false
                    smooth: false
                    width: ov.width * 8
                    height: ov.height * 8
                    x: 60 - ov.picker.x * 8
                    y: 60 - ov.picker.y * 8
                }
                Rectangle { x: 56; y: 56; width: 8; height: 8; color: "transparent"; border.color: "white" }
            }
            Text {
                y: 120
                width: 120
                height: 28
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: ov.pickerHex
                color: ov.theme.text
                font.family: ov.theme.fontFamily
                font.pointSize: ov.theme.pt(12)
            }
        }

        Rectangle {
            id: flashRect
            property real k: 0
            color: Qt.rgba(0, 0x67 / 255, 0xBF / 255, 0.4 * k)
            border.color: Qt.rgba(1, 1, 1, k)
            border.width: 4
            visible: k > 0
        }
        SequentialAnimation {
            id: flashAnim
            property var then: null
            NumberAnimation { target: flashRect; property: "k"; from: 0; to: 1; duration: 167 }
            NumberAnimation { target: flashRect; property: "k"; from: 1; to: 0; duration: 133 }
            ScriptAction { script: { if (flashAnim.then) flashAnim.then() } }
        }

        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: ov.crosshair ? Qt.CrossCursor : Qt.ArrowCursor

            function clamp(p) { return Qt.point(Math.min(Math.max(0, p.x), ov.width), Math.min(Math.max(0, p.y), ov.height)) }

            onPositionChanged: function (m) {
                if (ov.done) return
                if (ov.extractor) {
                    if (!ov.dragStart || !ov.sel) return
                    const s = ov.sel
                    if (m.modifiers & Qt.ShiftModifier) {
                        // Shift moves the whole area (PowerToys ApplyPointerPosition).
                        const nx = Math.min(Math.max(0, s.x + m.x - ov.lastPoint.x), ov.width - s.w)
                        const ny = Math.min(Math.max(0, s.y + m.y - ov.lastPoint.y), ov.height - s.h)
                        ov.dragStart = Qt.point(ov.dragStart.x + nx - s.x, ov.dragStart.y + ny - s.y)
                        ov.sel = { x: nx, y: ny, w: s.w, h: s.h }
                    } else {
                        const c = clamp(Qt.point(m.x, m.y)), a = ov.dragStart
                        ov.sel = { x: Math.min(a.x, c.x), y: Math.min(a.y, c.y), w: Math.abs(c.x - a.x), h: Math.abs(c.y - a.y) }
                    }
                    ov.lastPoint = Qt.point(m.x, m.y)
                    return
                }
                if (ov.ctl.colorPicker) {
                    ov.picker = Qt.point(m.x, m.y)
                    ov.pickerHex = ov.ctl.pixelColor(ov.scr.index, m.x, m.y)
                    return
                }
                const c = clamp(Qt.point(m.x, m.y))
                if (ov.liveInk) {
                    ov.liveInk = ov.liveInk.concat([c.x, c.y])
                    inkCanvas.requestPaint()
                    return
                }
                if (ov.dragStart && ov.mode === "rectangle") {
                    const s = ov.dragStart
                    ov.sel = { x: Math.min(s.x, c.x), y: Math.min(s.y, c.y), w: Math.abs(c.x - s.x), h: Math.abs(c.y - s.y) }
                } else if (ov.dragStart && ov.mode === "freeform") {
                    ov.lasso = ov.lasso.concat([c.x, c.y])
                    inkCanvas.requestPaint()
                } else if (ov.mode === "window" && !ov.ctl.quickMarkup && !pressed) {
                    const w = ov.windowAt(m.x, m.y)
                    if (JSON.stringify(w) !== JSON.stringify(ov.hoverWin)) ov.hoverWin = w
                }
            }
            onPressed: function (m) {
                root.forceActiveFocus()
                if (ov.done) return
                if (ov.extractor) {
                    if (ov.ctl.processing) return
                    if (m.button === Qt.RightButton) { ov.extractorMenu(m.x, m.y); return }
                    ov.errorText = ""
                    ov.dragStart = Qt.point(m.x, m.y)
                    ov.lastPoint = Qt.point(m.x, m.y)
                    ov.sel = { x: m.x, y: m.y, w: 0, h: 0 }
                    return
                }
                if (m.button === Qt.RightButton) { ov.ctl.cancel(); return }
                if (ov.ctl.colorPicker) {
                    const hex = ov.ctl.pixelColor(ov.scr.index, m.x, m.y)
                    ov.ctl.pickedColor(hex)
                    return
                }
                if (ov.ctl.quickMarkup) { ov.liveInk = [m.x, m.y]; inkCanvas.requestPaint(); return }
                if (ov.mode === "rectangle") {
                    ov.dragStart = Qt.point(m.x, m.y)
                    ov.sel = { x: m.x, y: m.y, w: 0, h: 0 }
                } else if (ov.mode === "freeform") {
                    ov.dragStart = Qt.point(m.x, m.y)
                    ov.lasso = [m.x, m.y]
                }
            }
            onReleased: function (m) {
                if (ov.done || m.button !== Qt.LeftButton) return
                if (ov.extractor) {
                    if (!ov.dragStart || !ov.sel) return
                    const s = ov.sel, a = ov.dragStart
                    ov.dragStart = null
                    ov.sel = null
                    // Under 3 pixels either way is a click: read the word under the pointer.
                    const click = s.w * ov.pxScale < 3 || s.h * ov.pxScale < 3
                    if (click) ov.ctl.extract(ov, null, Qt.point(a.x, a.y))
                    else ov.ctl.extract(ov, { x: Math.round(s.x), y: Math.round(s.y), w: Math.round(s.w), h: Math.round(s.h) }, null)
                    return
                }
                if (ov.liveInk) {
                    ov.ink = ov.ink.concat([ov.liveInk])
                    ov.liveInk = null
                    inkCanvas.requestPaint()
                    return
                }
                if (ov.ctl.colorPicker) return
                if (ov.mode === "rectangle") {
                    ov.dragStart = null
                    const s = ov.sel
                    if (!s || s.w < 2 || s.h < 2) { ov.sel = null; return }
                    const r = { x: Math.round(s.x), y: Math.round(s.y), w: Math.round(s.w), h: Math.round(s.h) }
                    ov.sel = r
                    ov.ctl.finishRegion(ov, r, [])
                } else if (ov.mode === "freeform") {
                    ov.dragStart = null
                    let x0 = ov.width, y0 = ov.height, x1 = 0, y1 = 0
                    for (let i = 0; i + 1 < ov.lasso.length; i += 2) {
                        x0 = Math.min(x0, ov.lasso[i]); x1 = Math.max(x1, ov.lasso[i])
                        y0 = Math.min(y0, ov.lasso[i + 1]); y1 = Math.max(y1, ov.lasso[i + 1])
                    }
                    if (x1 - x0 < 2 || y1 - y0 < 2) { ov.lasso = []; inkCanvas.requestPaint(); return }
                    const r = { x: Math.floor(x0), y: Math.floor(y0), w: Math.ceil(x1 - Math.floor(x0)), h: Math.ceil(y1 - Math.floor(y0)) }
                    ov.ctl.finishRegion(ov, r, ov.lasso)
                } else if (ov.mode === "window") {
                    const w = ov.windowAt(m.x, m.y)
                    if (w && w.w >= 2 && w.h >= 2) ov.ctl.finishRegion(ov, w, [])
                } else if (ov.mode === "fullscreen") {
                    ov.ctl.finishFull()
                }
            }
        }

        // Reading the text: a spinning accent arc in the middle of the screen.
        Item {
            id: spinner
            objectName: "extractorSpinner"
            visible: ov.processingHere
            width: 40
            height: 40
            anchors.centerIn: parent
            Shape {
                anchors.fill: parent
                ShapePath {
                    strokeColor: ov.theme.accent
                    strokeWidth: 4
                    capStyle: ShapePath.RoundCap
                    fillColor: "transparent"
                    PathAngleArc { centerX: 20; centerY: 20; radiusX: 16; radiusY: 16; startAngle: 0; sweepAngle: 270 }
                }
            }
            RotationAnimation on rotation { running: spinner.visible; from: 0; to: 360; duration: 1000; loops: Animation.Infinite }
        }

        // PowerToys' error bar under the toolbar ("No text was found in this selection."), with a close button. It
        // follows a moved toolbar, and goes above one at the bottom.
        Rectangle {
            id: errorBanner
            objectName: "extractorError"
            visible: ov.extractor && ov.errorText !== ""
            width: errorLabel.implicitWidth + 96
            height: 48
            radius: 8
            readonly property var moved: {
                const m = ov.ctl.barMoves[ov.scr.index]
                return m && m.screen === ov.scr.index ? m : null
            }
            x: Math.round(moved ? Math.max(0, Math.min(moved.x + 170 - width / 2, ov.width - width)) : ov.width / 2 - width / 2)
            y: !moved ? 8 + 48 + 8 : moved.y + 56 + height <= ov.height ? moved.y + 56 : moved.y - 56
            color: "#FDE7E9"
            border.color: Qt.rgba(0, 0, 0, 0.08)
            border.width: 1
            Rectangle {
                x: 16
                anchors.verticalCenter: parent.verticalCenter
                width: 16
                height: 16
                radius: 8
                color: "#C42B1C"
                Text {
                    anchors.centerIn: parent
                    text: "!"
                    color: "white"
                    font.family: ov.theme.fontFamily
                    font.pointSize: ov.theme.pt(11)
                    font.bold: true
                }
            }
            Text {
                id: errorLabel
                x: 44
                anchors.verticalCenter: parent.verticalCenter
                text: ov.errorText
                color: ov.theme.text
                font.family: ov.theme.fontFamily
                font.pointSize: ov.theme.pt(14)
            }
            FluentButton {
                theme: ov.theme
                width: 32
                height: 32
                x: parent.width - width - 8
                anchors.verticalCenter: parent.verticalCenter
                glyph: "cancel"
                tip: "Close"
                onClicked: ov.errorText = ""
            }
        }

        // The toolbars. Each belongs to a screen (Text Extractor has one on every screen, as PowerToys; a snip has one)
        // and can be moved to another, so every overlay can draw every screen's toolbar and shows those that are here.
        Repeater {
            model: ov.ctl.screens
            delegate: Item {
                id: slot
                required property var modelData
                readonly property int home: modelData.index
                readonly property var moved: ov.ctl.barMoves[home] || null
                readonly property bool here: (moved ? moved.screen : home) === ov.scr.index
                readonly property Item current: ov.extractor ? extractorBar : bar
                // Out of the way while an area is dragged in Text Extractor.
                readonly property bool wanted: ov.extractor ? ov.dragStart === null : home === ov.ctl.barScreen && !ov.done
                // Moved to another screen, it's only let go of (and hidden) here once the mouse button is up.
                visible: wanted && (here || current.gripping)
                opacity: !here ? 0 : ov.extractor ? 1 : ov.barFade
                width: current.width
                height: current.height
                x: moved && here ? Math.max(0, Math.min(moved.x, ov.width - width)) : Math.round(ov.width / 2 - width / 2)
                y: (moved && here ? moved.y : 8) + (ov.extractor ? 0 : ov.barSlide)

                function moveTo(from, at, grab) {
                    const p = from.mapToItem(root, at.x, at.y)
                    ov.ctl.moveBar(home, ov, p.x, p.y, grab, from.width, from.height)
                }

                ExtractorBar {
                    id: extractorBar
                    objectName: "extractorBar"
                    theme: ov.theme
                    ctl: ov.ctl
                    visible: ov.extractor
                    onGripMoved: function (at, grab) { slot.moveTo(extractorBar, at, grab) }
                    onGripDropped: ov.ctl.barDropped(slot.home)
                    onLanguageMenu: function (anchor) {
                        const p = anchor.mapToItem(root, 0, anchor.height)
                        const cur = ov.ctl.cfg.ocrLanguage
                        menu.show(ov.extractorLanguages().map(l => ({ title: l.title, selected: cur === l.code, action: () => ov.setLanguage(l.code) })), p.x, p.y, true)
                    }
                }
                CaptureBar {
                    id: bar
                    theme: ov.theme
                    ctl: ov.ctl
                    visible: !ov.extractor
                    onGripMoved: function (at, grab) { slot.moveTo(bar, at, grab) }
                    onGripDropped: ov.ctl.barDropped(slot.home)
                    onAreaMenu: function (anchor) {
                        const p = anchor.mapToItem(root, 0, anchor.height)
                        menu.show(["rectangle", "window", "fullscreen", "freeform"].map(m => ({
                            glyph: ov.ctl.modeGlyph(m), title: ov.ctl.modeTitle(m), selected: ov.ctl.mode === m,
                            action: () => ov.ctl.setMode(m)
                        })), p.x - 4, p.y, true)
                    }
                }
            }
        }
        ParallelAnimation {
            id: barIn
            NumberAnimation { target: ov; property: "barFade"; from: 0; to: 1; duration: 250; easing.type: Easing.OutExpo }
            NumberAnimation { target: ov; property: "barSlide"; from: -24; to: 0; duration: 250; easing.type: Easing.OutExpo }
        }

        FluentMenu {
            id: menu
            theme: ov.theme
            parent: root
        }
    }
}
