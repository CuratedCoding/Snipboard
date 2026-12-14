// Tooltip in the Mac app's style: 30 px tall, rounded 4, shown above its button (below when there's no room).
import QtQuick
import QtQuick.Controls

ToolTip {
    id: tip
    required property var theme
    property bool want: false
    visible: want && text !== ""
    delay: 700
    timeout: 6000
    padding: 0
    height: 30
    width: label.implicitWidth + 18
    x: Math.round((parent ? parent.width : 0) / 2 - width / 2)
    y: parent && parent.mapToItem(null, 0, 0).y > 44 ? -height - 8 : (parent ? parent.height + 8 : 0)
    margins: 4
    contentItem: Text {
        id: label
        text: tip.text
        color: theme.text
        font.family: theme.fontFamily
        font.pointSize: theme.pt(12)
        verticalAlignment: Text.AlignVCenter
        horizontalAlignment: Text.AlignHCenter
    }
    background: Rectangle {
        radius: 4
        color: theme.dark ? "#2C2C2C" : "#F9F9F9"
        border.color: theme.dark ? Qt.rgba(1, 1, 1, 0.1) : Qt.rgba(0, 0, 0, 0.1)
        border.width: 1
    }
    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 90 } }
    exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 90 } }
}
