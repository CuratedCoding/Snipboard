// Menu in the Mac app's style (Windows 11 MenuFlyout): rounded panel, 36 px rows, glyph, title, optional shortcut.
// open(items, x, y, alignLeft): items are {glyph, title, shortcut, action} or {separator: true}; (x, y) is the
// anchor's bottom-right corner (bottom-left with alignLeft) in the parent's coordinates.
import QtQuick
import QtQuick.Controls

Popup {
    id: m
    required property var theme
    property var items: []
    property int hoverIndex: -1
    padding: 4
    modal: false
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    // The chosen item in a list of choices (`selected: true`) gets the Mac's mark: a short accent bar at its left and
    // a light background while nothing else is hovered. Items with `checked` show a check instead.
    readonly property bool hasChecks: items.some(it => it.checked !== undefined)
    function glyphOf(it) { return it.glyph || "" }

    function itemWidth(it) {
        if (it.separator) return 0
        metrics.font.pointSize = theme.pt(14)
        metrics.text = it.title
        let w = 12 + (hasChecks ? 28 : 0) + (it.glyph ? 28 : 0) + metrics.advanceWidth + 12
        if (it.shortcut) {
            metrics.font.pointSize = theme.pt(12)
            metrics.text = it.shortcut
            w += 30 + metrics.advanceWidth
        }
        return w
    }

    function show(list, ax, ay, alignLeft) {
        items = list
        let w = 0, h = 0
        for (const it of list) { w = Math.max(w, itemWidth(it)); h += it.separator ? 9 : 36 }
        width = Math.max(120, Math.ceil(w) + 8 + 8)
        height = h + 8
        const pw = parent ? parent.width : width, ph = parent ? parent.height : height
        let nx = alignLeft ? ax : ax - width
        nx = Math.min(Math.max(nx, 4), pw - width - 4)
        let ny = ay + 4
        if (ny + height > ph - 4) ny = Math.max(4, ph - height - 4)
        x = nx
        y = ny
        hoverIndex = -1
        open()
    }

    function step(d) {
        if (!items.length) return
        let i = hoverIndex
        for (let n = 0; n < items.length; n++) {
            i = (i + d + items.length) % items.length
            if (!items[i].separator) { hoverIndex = i; return }
        }
    }

    function choose(i) {
        const it = items[i]
        if (!it || it.separator || it.disabled) return
        close()
        Qt.callLater(it.action)
    }

    TextMetrics { id: metrics; font.family: theme.fontFamily }

    background: Rectangle {
        radius: 8
        color: theme.dark ? "#2C2C2C" : "#F9F9F9"
        border.color: theme.dark ? Qt.rgba(1, 1, 1, 0.1) : Qt.rgba(0, 0, 0, 0.1)
        border.width: 1
    }

    contentItem: Item {
        focus: true
        Keys.onPressed: function (e) {
            if (e.key === Qt.Key_Down || e.key === Qt.Key_Tab) { m.step(1); e.accepted = true }
            else if (e.key === Qt.Key_Up || e.key === Qt.Key_Backtab) { m.step(-1); e.accepted = true }
            else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Space) {
                if (m.hoverIndex >= 0) m.choose(m.hoverIndex)
                e.accepted = true
            }
        }
        Column {
            width: parent.width
            Repeater {
                model: m.items
                Item {
                    id: row
                    required property var modelData
                    required property int index
                    width: parent.width
                    height: modelData.separator ? 9 : 36
                    Rectangle {
                        visible: row.modelData.separator === true
                        x: -4
                        width: m.width
                        y: 4
                        height: 1
                        color: theme.dark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(0, 0, 0, 0.08)
                    }
                    Rectangle {
                        visible: !row.modelData.separator && !row.modelData.disabled
                                 && (m.hoverIndex === row.index || (row.modelData.selected === true && m.hoverIndex < 0))
                        anchors.fill: parent
                        anchors.topMargin: 2
                        anchors.bottomMargin: 2
                        radius: 4
                        color: rma.pressed ? theme.pressed : theme.hover
                    }
                    Rectangle {
                        visible: row.modelData.selected === true
                        width: 3
                        height: 16
                        radius: 1.5
                        y: Math.round(row.height / 2 - 8)
                        color: theme.accent || "#0067BF"
                    }
                    Glyph {
                        visible: !row.modelData.separator && row.modelData.checked === true
                        name: "check"
                        size: 14
                        color: row.modelData.disabled ? theme.disabled : theme.text
                        x: 12
                        y: Math.round(row.height / 2 - 7)
                    }
                    Glyph {
                        visible: !row.modelData.separator && m.glyphOf(row.modelData) !== ""
                        name: m.glyphOf(row.modelData)
                        size: 16
                        color: row.modelData.disabled ? theme.disabled : theme.text
                        x: m.hasChecks ? 40 : 12
                        y: Math.round(row.height / 2 - 8)
                    }
                    Text {
                        visible: !row.modelData.separator
                        x: 12 + (m.hasChecks ? 28 : 0) + (row.modelData.glyph ? 28 : 0)
                        height: row.height - 1
                        verticalAlignment: Text.AlignVCenter
                        text: row.modelData.title || ""
                        color: row.modelData.disabled ? theme.disabled : theme.text
                        font.family: theme.fontFamily
                        font.pointSize: theme.pt(14)
                    }
                    Text {
                        visible: !row.modelData.separator && !!row.modelData.shortcut
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        height: row.height - 1
                        verticalAlignment: Text.AlignVCenter
                        text: row.modelData.shortcut || ""
                        color: theme.secondary
                        font.family: theme.fontFamily
                        font.pointSize: theme.pt(12)
                    }
                    MouseArea {
                        id: rma
                        anchors.fill: parent
                        enabled: !row.modelData.separator
                        hoverEnabled: true
                        onContainsMouseChanged: if (containsMouse) m.hoverIndex = row.index
                        onClicked: m.choose(row.index)
                    }
                }
            }
        }
    }

    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 100 } }
}
