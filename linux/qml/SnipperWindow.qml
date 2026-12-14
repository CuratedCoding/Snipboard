// The Snipper Interface (Mac: MainWindowController + MainToolbar + LandingView): a light window with KDE's own title
// bar, the tool row (New, Snip | Record, Snipping area, Delay, Text extractor, Clipboard history … See more), and
// below it either the start tip ("Press Meta + Shift + S to start a snip") or the editor. Narrow editor windows
// move the editing tools to a row at the bottom.
import QtQuick
import QtQuick.Controls
import QtQuick.Window

Window {
    id: win
    property var snipper
    property var engine
    property var ctl
    property string fontFamily: Application.font.family
    property string page: "landing"      // landing | editor
    property bool placed: false
    readonly property bool shot: engine ? engine.screenshot !== "" : false
    readonly property var cfg: ctl ? ctl.cfg : ({})
    title: "SnipBoard"
    flags: Qt.Window
    color: ft.windowBg
    visible: false
    width: 518
    height: 197
    minimumWidth: 400
    minimumHeight: 168

    FluentTheme { id: ft; fontFamily: win.fontFamily }

    readonly property bool editorMode: page === "editor"
    readonly property bool compact: width < 896
    readonly property bool useBottom: compact && editorMode
    readonly property bool cropVisible: editorMode && editor.cropping
    readonly property real rowH: 46

    // ---- Showing ----

    function screenArea() {
        const s = JSON.parse(snipper.screenAt())
        return { x: s.ax !== undefined ? s.ax : 0, y: s.ay !== undefined ? s.ay : 0, w: s.aw || 1280, h: s.ah || 800 }
    }

    // Set when the window closes: it opens at its start size next time (a resize while closing doesn't stick).
    property bool resetSize: false

    function present() {
        if (!visible && resetSize && page === "landing") {
            width = 518
            height = 197
        }
        resetSize = false
        if (!visible && !placed) {
            const a = screenArea()
            x = Math.round(a.x + (a.w - width) / 2)
            y = Math.round(a.y + (a.h - height) / 2)
            placed = true
        }
        show()
        raise()
        requestActivate()
    }

    // A snip or a picture from disk in the editor; the window grows to fit it (Mac: fitWindow).
    function showEditor(doc, scale) {
        const s = scale > 0 ? scale : (win.screen ? win.screen.devicePixelRatio : 1)
        if (!editor.load(doc, s)) return false
        resetSize = false
        page = "editor"
        fitWindow(editor.imgW / s, editor.imgH / s)
        show()
        raise()
        requestActivate()
        return true
    }

    function fitWindow(cw, ch) {
        const a = screenArea()
        const w = Math.round(Math.max(660, Math.min(cw + 48, a.w * 0.85)))
        const h = Math.round(Math.max(388, Math.min(ch + rowH + 48 + (cw + 48 < 896 ? 48 : 0), a.h * 0.85 - 32)))
        let nx = x, ny = y
        if (!placed || nx < a.x || ny < a.y || nx + w > a.x + a.w || ny + h > a.y + a.h) {
            nx = Math.round(a.x + (a.w - w) / 2)
            ny = Math.round(a.y + (a.h - h) / 2)
        }
        width = w
        height = h
        x = nx
        y = ny
        placed = true
    }

    // ---- Closing (Mac: windowShouldClose / windowWillClose) ----

    onVisibilityChanged: if (win.visibility === Window.Minimized && ctl) ctl.panelWindow.windowMinimized()
    onClosing: function (close) {
        if (shot) return
        if (editorMode && editor.unsaved && cfg.askToSave) {
            close.accepted = false
            askSave.open()
            return
        }
        finishClose()
    }

    function finishClose() {
        menu.close()
        askSave.close()
        editor.clear()
        page = "landing"
        // Closing resets the window to its start page and size.
        if (ctl.mainWin === win) resetSize = true
        ctl.windowClosed(win)
    }

    // ---- Menus (Mac pictures 4, 5, 7) ----

    function showModeMenu() {
        const items = ["rectangle", "window", "fullscreen", "freeform"].map(m => ({
            glyph: ctl.modeGlyph(m), title: ctl.modeTitle(m), selected: m === cfg.mode,
            action: () => snipper.setOption("mode", JSON.stringify(m))
        }))
        const p = snipModeButton.mapToItem(root, -2, snipModeButton.height)
        menu.show(items, p.x, p.y, true)
    }

    function showDelayMenu() {
        const items = [0, 3, 5, 10].map(d => ({
            glyph: ctl.delayGlyph(d), title: ctl.delayTitle(d), selected: d === cfg.delay,
            action: () => snipper.setOption("delay", JSON.stringify(d))
        }))
        const p = delayButton.mapToItem(root, -2, delayButton.height)
        menu.show(items, p.x, p.y, true)
    }

    function showMoreMenu() {
        const items = []
        if (editorMode) {
            items.push({ glyph: "zoom", title: "Zoom in", shortcut: "Ctrl + Plus", action: () => editor.zoomBy(1.25) })
            items.push({ glyph: "zoom", title: "Zoom out", shortcut: "Ctrl + Minus", action: () => editor.zoomBy(0.8) })
            items.push({ title: "100%", shortcut: "Ctrl + 0", action: () => editor.zoomActual() })
            items.push({ title: "Fit to window", shortcut: "Ctrl + 1", action: () => editor.zoomFit() })
            items.push({ separator: true })
        }
        items.push({ glyph: "folderOpen", title: "Open file", shortcut: "Ctrl+O", action: () => editor.openFile() })
        if (editorMode) items.push({ glyph: "pictures", title: "Open screenshots folder", action: () => snipper.openFolder() })
        items.push({ glyph: "settings", title: "Settings", action: () => ctl.panelWindow.openSettings("snipping") })
        const p = moreButton.mapToItem(root, moreButton.width + 6, moreButton.height)
        menu.show(items, p.x, p.y, false)
    }

    function newSnip() {
        if (cropVisible) return
        ctl.start("main", cfg.delay || 0)
    }

    // ---- Keyboard (Ctrl, as on Windows) ----

    readonly property bool editKeys: editorMode && !editor.editingText && !editor.cropping && !askSave.visible
    Shortcut { sequence: "Ctrl+N"; enabled: !win.cropVisible; onActivated: win.newSnip() }
    Shortcut { sequence: "Ctrl+O"; enabled: !win.cropVisible; onActivated: editor.openFile() }
    Shortcut { sequence: "Ctrl+Z"; enabled: win.editKeys; onActivated: editor.undo() }
    Shortcut { sequences: ["Ctrl+Y", "Ctrl+Shift+Z"]; enabled: win.editKeys; onActivated: editor.redo() }
    Shortcut { sequence: "Ctrl+C"; enabled: win.editKeys; onActivated: editor.copyToClipboard("", true) }
    Shortcut { sequence: "Ctrl+S"; enabled: win.editKeys; onActivated: editor.saveAs() }
    Shortcut { sequence: "Ctrl+B"; enabled: win.editKeys; onActivated: editor.selectTool("pen", penButton) }
    Shortcut { sequence: "Ctrl+H"; enabled: win.editKeys; onActivated: editor.selectTool("highlighter", highlighterButton) }
    Shortcut { sequence: "Ctrl+E"; enabled: win.editKeys; onActivated: editor.selectTool("eraser", eraserButton) }
    Shortcut { sequences: ["Ctrl+=", "Ctrl++", StandardKey.ZoomIn]; enabled: win.editKeys; onActivated: editor.zoomBy(1.25) }
    Shortcut { sequences: ["Ctrl+-", StandardKey.ZoomOut]; enabled: win.editKeys; onActivated: editor.zoomBy(0.8) }
    Shortcut { sequence: "Ctrl+0"; enabled: win.editKeys; onActivated: editor.zoomActual() }
    Shortcut { sequence: "Ctrl+1"; enabled: win.editKeys; onActivated: editor.zoomFit() }

    Item {
        id: root
        anchors.fill: parent

        // ---- Content: the start tip or the editor ----

        Rectangle {
            id: landing
            visible: !win.editorMode
            x: 0
            y: win.rowH
            width: parent.width
            height: parent.height - win.rowH
            color: ft.canvasBg
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                y: Math.round(parent.height / 2 - height / 2 - 15)
                Text {
                    text: "Press "
                    color: ft.text
                    font.family: ft.fontFamily
                    font.pointSize: ft.pt(14)
                }
                Text {
                    text: win.cfg.snipShortcut || "Meta + Shift + S"
                    color: ft.text
                    font.family: ft.fontFamily
                    font.pointSize: ft.pt(14)
                    font.weight: Font.DemiBold
                }
                Text {
                    text: " to start a snip"
                    color: ft.text
                    font.family: ft.fontFamily
                    font.pointSize: ft.pt(14)
                }
            }
        }

        Editor {
            id: editor
            visible: win.editorMode
            theme: ft
            snipper: win.snipper
            ctl: win.ctl
            host: win
            x: 0
            y: win.rowH
            width: parent.width
            height: parent.height - win.rowH - (win.useBottom ? 48 : 0)
        }

        // Canvas top border.
        Rectangle { x: 0; y: win.rowH - 1; width: parent.width; height: 1; color: ft.divider; z: 2 }

        // ---- Bottom row (compact editor) ----

        Rectangle {
            id: bottomBar
            visible: win.useBottom
            x: 0
            y: parent.height - 48
            width: parent.width
            height: 48
            color: ft.windowBg
            z: 2
            Rectangle { width: parent.width; height: 1; color: ft.divider }
        }

        // ---- Tool row ----

        Item {
            id: bar
            width: parent.width
            height: win.rowH - 1
            z: 3
            readonly property real by: Math.round((height + 1 - 32) / 2)

            // Left tools.
            FluentButton {
                id: newButton
                theme: ft
                style: "standard"
                glyph: "add"
                readonly property bool showText: !(win.editorMode && win.width < 986)
                title: showText ? "New" : ""
                tip: "New screenshot (Ctrl + N)"
                x: 16
                y: bar.by
                width: showText ? Math.min(104, implicitWidth + 2) : 40
                visible: !win.cropVisible
                onClicked: win.newSnip()
            }
            ModeToggle {
                id: modeToggle
                theme: ft
                kind: "snip"
                x: newButton.x + newButton.width + 16
                y: bar.by
                visible: !win.cropVisible
            }
            FluentButton {
                id: snipModeButton
                theme: ft
                glyph: win.ctl ? win.ctl.modeGlyph(win.cfg.mode) : "rectSnip"
                chevron: true
                tip: "Snipping area"
                x: modeToggle.x + modeToggle.width + 12
                y: bar.by
                width: 52
                visible: !win.cropVisible
                onClicked: win.showModeMenu()
            }
            FluentButton {
                id: delayButton
                theme: ft
                glyph: win.ctl ? win.ctl.delayGlyph(win.cfg.delay) : "timerOff"
                chevron: true
                tip: "Delay snip"
                x: snipModeButton.x + 56
                y: bar.by
                width: 52
                visible: !win.cropVisible
                onClicked: win.showDelayMenu()
            }
            Rectangle {
                id: leftSep
                x: delayButton.x + 52 + 4
                y: bar.by + 4
                width: 1
                height: 24
                color: ft.separator
                visible: !win.cropVisible
            }
            FluentButton {
                id: textExtractorButton
                theme: ft
                glyph: "ocr"
                tip: "Text extractor (" + (win.cfg.textExtractorShortcut || "Meta + Shift + T") + ")"
                onClicked: win.ctl.startExtractor("main")
                x: leftSep.x + 1 + 4 + 4
                y: bar.by
                width: 36
                visible: !win.cropVisible
            }
            FluentButton {
                id: clipboardButton
                theme: ft
                glyph: "clipboard"
                tip: "Clipboard history (" + (win.cfg.clipboardShortcut || "Meta + Shift + V") + ")"
                toggled: win.ctl ? win.ctl.panelWindow.visible : false
                x: textExtractorButton.x + 40
                y: bar.by
                width: 36
                visible: !win.cropVisible && win.cfg.clipboardEnabled === true
                onClicked: {
                    if (win.ctl.panelWindow.visible) win.ctl.panelWindow.hidePanel()
                    else win.ctl.panelWindow.openPanel()
                }
            }
            readonly property real leftEnd: clipboardButton.visible ? clipboardButton.x + 40 : textExtractorButton.x + 40

            // Right tools.
            FluentButton {
                id: moreButton
                theme: ft
                glyph: "more"
                tip: "See more"
                x: bar.width - 24 - 40
                y: bar.by
                width: 40
                visible: !win.cropVisible
                onClicked: win.showMoreMenu()
            }
            readonly property bool rightTools: win.editorMode && !win.cropVisible
            Rectangle { x: moreButton.x - 9; y: bar.by + 4; width: 1; height: 24; color: ft.separator; visible: bar.rightTools }
            FluentButton {
                id: copyButton
                theme: ft
                glyph: "copy"
                tip: "Copy (Ctrl + C)"
                x: moreButton.x - 9 - 40
                y: bar.by
                width: 40
                visible: bar.rightTools
                onClicked: editor.copyToClipboard("", true)
            }
            FluentButton {
                id: saveButton
                theme: ft
                glyph: "save"
                tip: "Save as (Ctrl + S)"
                x: copyButton.x - 40
                y: bar.by
                width: 40
                visible: bar.rightTools
                onClicked: editor.saveAs()
            }
            readonly property real rightStart: win.editorMode ? saveButton.x : moreButton.x

            // Crop: Apply / Cancel in the centre.
            FluentButton {
                theme: ft
                style: "accent"
                glyph: "check"
                title: "Apply"
                tip: "Apply (Enter)"
                x: Math.round(bar.width / 2 - 92)
                y: bar.by
                width: 88
                visible: win.cropVisible
                onClicked: editor.applyCrop()
            }
            FluentButton {
                theme: ft
                style: "standard"
                glyph: "cancel"
                title: "Cancel"
                tip: "Cancel (Esc)"
                x: Math.round(bar.width / 2 + 4)
                y: bar.by
                width: 88
                visible: win.cropVisible
                onClicked: editor.cancelCrop()
            }
        }

        // Editing tools: centred in the tool row, or in the bottom row when the window is narrow.
        Item {
            id: mid
            parent: win.useBottom ? bottomBar : bar
            visible: win.editorMode && !win.cropVisible
            width: 40 * 9 + 9 * 2
            height: 32
            x: win.useBottom ? Math.round(bottomBar.width / 2 - width / 2)
                             : Math.max(Math.round((bar.leftEnd + bar.rightStart) / 2 - width / 2), bar.leftEnd + 8)
            y: win.useBottom ? 8 : bar.by
            FluentButton {
                id: penButton
                theme: ft; glyph: "pen"; tip: "Ballpoint pen (Ctrl + B)"; x: 0; width: 40
                toggled: editor.tool === "pen"
                onClicked: editor.selectTool("pen", penButton)
            }
            FluentButton {
                id: highlighterButton
                theme: ft; glyph: "highlighter"; tip: "Highlighter (Ctrl + H)"; x: 40; width: 40
                toggled: editor.tool === "highlighter"
                onClicked: editor.selectTool("highlighter", highlighterButton)
            }
            FluentButton {
                id: eraserButton
                theme: ft; glyph: "eraser"; tip: "Eraser (Ctrl + E)"; x: 80; width: 40
                toggled: editor.tool === "eraser"
                onClicked: editor.selectTool("eraser", eraserButton)
            }
            FluentButton {
                id: shapesButton
                theme: ft; glyph: "shapes"; tip: "Shapes"; x: 120; width: 40
                toggled: editor.tool === "shape"
                onClicked: editor.selectTool("shape", shapesButton)
            }
            FluentButton {
                id: textButton
                theme: ft; glyph: "text"; tip: "Add text"; x: 160; width: 40
                toggled: editor.tool === "text"
                onClicked: editor.selectTool("text", textButton)
            }
            Rectangle { x: 204; y: 4; width: 1; height: 24; color: ft.separator }
            FluentButton {
                theme: ft; glyph: "crop"; tip: "Image crop"; x: 209; width: 40
                onClicked: editor.beginCrop()
            }
            FluentButton {
                theme: ft; glyph: "textActions"; tip: "Scan text"; x: 249; width: 40
                objectName: "scanTextButton"
                enabled: editor.loaded
                toggled: editor.textActionsVisible
                onClicked: editor.toggleTextActions()
            }
            Rectangle { x: 293; y: 4; width: 1; height: 24; color: ft.separator }
            FluentButton {
                theme: ft; glyph: "undo"; tip: "Undo (Ctrl + Z)"; x: 298; width: 40
                enabled: editor.canUndo
                onClicked: editor.undo()
            }
            FluentButton {
                theme: ft; glyph: "redo"; tip: "Redo (Ctrl + Y)"; x: 338; width: 40
                enabled: editor.canRedo
                onClicked: editor.redo()
            }
        }

        FluentMenu { id: menu; theme: ft }

        // "Do you want to save your work?" (only with "Ask to save edited screenshots" on).
        Popup {
            id: askSave
            modal: true
            focus: true
            padding: 20
            width: Math.min(380, root.width - 24)
            x: Math.round((root.width - width) / 2)
            y: Math.round((root.height - height) / 2)
            closePolicy: Popup.CloseOnEscape
            background: Rectangle {
                radius: 8
                color: "#FBFBFB"
                border.color: Qt.rgba(0, 0, 0, 0.1)
                border.width: 1
            }
            Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.15) }
            contentItem: Column {
                spacing: 8
                Text {
                    text: "Do you want to save your work?"
                    color: ft.text
                    font.family: ft.fontFamily
                    font.pointSize: ft.pt(20)
                    font.weight: Font.DemiBold
                }
                Text {
                    text: "There are unsaved changes."
                    color: ft.text
                    font.family: ft.fontFamily
                    font.pointSize: ft.pt(14)
                }
                Item { width: 1; height: 12 }
                Row {
                    spacing: 8
                    layoutDirection: Qt.RightToLeft
                    width: askSave.availableWidth
                    readonly property real bw: (askSave.availableWidth - 16) / 3
                    FluentButton {
                        theme: ft; style: "standard"; title: "Cancel"; width: parent.bw
                        onClicked: askSave.close()
                    }
                    FluentButton {
                        theme: ft; style: "standard"; title: "Don't save"; width: parent.bw
                        onClicked: {
                            askSave.close()
                            editor.unsaved = false
                            win.close()
                        }
                    }
                    FluentButton {
                        theme: ft; style: "accent"; title: "Save"; width: parent.bw
                        onClicked: {
                            askSave.close()
                            editor.saveAs(() => win.close())
                        }
                    }
                }
            }
        }
    }

    // ---- Pictures (--screenshot … --state snipper | snipper-modemenu | snipper-delaymenu | snipper-moremenu |
    //      editor | editor-compact) ----

    property string shotState: ""
    function takeScreenshot(state) {
        shotState = state
        shotMenuTimer.start()
        shotTimer.start()
    }
    Timer {
        id: shotMenuTimer
        interval: 500
        onTriggered: {
            if (win.shotState === "snipper-modemenu") win.showModeMenu()
            else if (win.shotState === "snipper-delaymenu") win.showDelayMenu()
            else if (win.shotState === "snipper-moremenu") win.showMoreMenu()
            else if (win.shotState === "editor-text") editor.toggleTextActions()
        }
    }
    Timer {
        id: shotTimer
        interval: win.shotState === "editor-text" ? 2400 : 1400
        onTriggered: win.contentItem.grabToImage(function (r) {
            r.saveToFile(win.engine.screenshot)
            Qt.quit()
        })
    }
}
