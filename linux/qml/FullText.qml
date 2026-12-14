// The whole text of a tile that only shows the start of it, beside the clipboard panel while the mouse rests on the
// tile (Linux only). It never takes the keyboard or a click, and it's off to the side so it covers no tile.
import QtQuick
import QtQuick.Window

Window {
    id: w
    required property var backend
    required property var snipper
    required property var theme
    required property var panelWindow
    title: "SnipBoard Full Text"
    flags: Qt.ToolTip | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
           | Qt.WindowTransparentForInput | Qt.BypassWindowManagerHint
    color: "transparent"
    visible: false

    property var tile: null
    property int characters: 0
    property bool cut: false             // the backend left some out
    property real maxW: 420
    property real maxH: 600
    readonly property int pad: 12
    readonly property bool partial: cut || body.truncated

    width: Math.ceil(Math.max(120, body.width, note.visible ? Math.min(note.implicitWidth, maxW - 2 * pad) : 0)) + 2 * pad
    height: Math.ceil(body.height) + 2 * pad + (note.visible ? 24 : 0)

    // Asked for by a tile when the mouse comes to rest on it; `want` false when it leaves.
    function hover(t, want) {
        if (want) {
            if (tile === t) return
            visible = false
            tile = t
            rest.restart()
        } else if (tile === t) close()
    }
    function close() {
        rest.stop()
        tile = null
        visible = false
    }

    // The list is scrolling: wait until it's still again.
    function later() {
        visible = false
        if (tile) rest.restart()
    }

    Timer {
        id: rest
        interval: 500
        onTriggered: w.present()
    }

    function present() {
        if (!tile || !panelWindow.visible) return
        const r = JSON.parse(backend.fullText(tile.itemId, 6000))
        if (!r.text) return
        const s = JSON.parse(snipper.screenAt())
        const a = { x: s.ax !== undefined ? s.ax : 0, y: s.ay !== undefined ? s.ay : 0, w: s.aw || 1280, h: s.ah || 800 }
        // Right of the panel if there's room, else on the side with more of it.
        const gap = 6
        const right = a.x + a.w - (panelWindow.x + panelWindow.width) - gap - 8
        const left = panelWindow.x - a.x - gap - 8
        maxW = Math.max(160, Math.min(420, right >= 420 || right >= left ? right : left))
        maxH = Math.max(120, a.h * 0.7)
        characters = r.characters
        cut = r.cut
        body.text = r.text
        x = Math.round(right >= 420 || right >= left ? panelWindow.x + panelWindow.width + gap : panelWindow.x - gap - width)
        const top = panelWindow.y + tile.mapToItem(null, 0, 0).y
        y = Math.round(Math.max(a.y + 8, Math.min(top, a.y + a.h - 8 - height)))
        visible = true
    }

    Rectangle {
        anchors.fill: parent
        radius: 8
        color: w.theme.dark ? "#2C2C2C" : "#F9F9F9"
        border.color: w.theme.dark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(0, 0, 0, 0.16)
        border.width: 1
    }
    Text {
        id: body
        x: w.pad
        y: w.pad
        width: Math.min(w.maxW - 2 * w.pad, Math.ceil(implicitWidth))
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        lineHeight: 18
        lineHeightMode: Text.FixedHeight
        maximumLineCount: Math.max(4, Math.floor((w.maxH - 2 * w.pad - 24) / 18))
        elide: Text.ElideRight
        color: w.theme.text
        font.family: w.theme.fontFamily
        font.pointSize: w.theme.pt(13.5)
    }
    Text {
        id: note
        visible: w.partial
        x: w.pad
        y: w.height - w.pad - 14
        width: w.width - 2 * w.pad
        elide: Text.ElideRight
        text: "This is the start of " + w.characters.toLocaleString(Qt.locale(), "f", 0) + " characters. Pasting gives all of it."
        color: w.theme.secondary
        font.family: w.theme.fontFamily
        font.pointSize: w.theme.pt(12)
    }
}
