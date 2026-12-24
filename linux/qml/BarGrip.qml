// The dotted grip at the left end of the floating capture toolbar (CaptureBar and ExtractorBar): dragging it moves the
// toolbar, also onto another screen. Always visible. It only reports the drag; CaptureOverlay and Snipping place the
// toolbar.
import QtQuick

Item {
    id: g
    required property var theme
    required property Item bar
    readonly property bool dragging: area.pressed
    width: 24
    height: 48
    Accessible.role: Accessible.Grip
    Accessible.name: "Move the toolbar"

    Grid {
        x: 8
        anchors.verticalCenter: parent.verticalCenter
        columns: 2
        spacing: 3
        Repeater {
            model: 10
            Rectangle {
                width: 3
                height: 3
                radius: 1.5
                color: area.containsMouse || area.pressed ? g.theme.text : g.theme.secondary
                opacity: 0.8
            }
        }
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.SizeAllCursor
        property point grab: Qt.point(0, 0)      // where in the toolbar it was taken hold of
        onPressed: function (m) { grab = mapToItem(g.bar, m.x, m.y) }
        onPositionChanged: function (m) { if (pressed) g.bar.gripMoved(mapToItem(g.bar, m.x, m.y), grab) }
        onReleased: g.bar.gripDropped()
        onCanceled: g.bar.gripDropped()
    }
    Tip { theme: g.theme; text: "Drag to move"; want: area.containsMouse && !area.pressed }
}
