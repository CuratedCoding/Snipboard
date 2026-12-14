// Small icon button with hover, press, toggle and keyboard-focus states (Mac: ClipIconButton, Fluent subtle style).
import QtQuick

Item {
    id: b
    required property var theme
    property string glyph
    property string title: ""
    property string tip: ""
    property bool toggled: false
    property bool focused: false
    signal clicked()
    implicitWidth: title !== "" ? 16 + 8 + Math.ceil(label.implicitWidth) + 20 : 36
    implicitHeight: 34
    width: implicitWidth
    height: implicitHeight
    Accessible.role: Accessible.Button
    Accessible.name: tip || title

    Rectangle {
        anchors.fill: parent
        anchors.margins: 1
        radius: 5
        color: ma.pressed && b.enabled ? theme.pressed : b.toggled ? theme.toggled
             : (ma.containsMouse && b.enabled) ? theme.hover : "transparent"
    }
    Glyph {
        id: icon
        name: b.glyph
        size: 16
        color: b.enabled ? theme.text : theme.disabled
        x: b.title !== "" ? Math.max(10, Math.round(b.width / 2 - (16 + 8 + label.implicitWidth) / 2)) : Math.round(b.width / 2 - 8)
        y: Math.round(b.height / 2 - 8)
    }
    Text {
        id: label
        visible: b.title !== ""
        text: b.title
        x: icon.x + 24
        width: Math.min(implicitWidth, b.width - x - 10)
        elide: Text.ElideRight
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: -0.5
        color: b.enabled ? theme.text : theme.disabled
        font.family: theme.fontFamily
        font.pointSize: theme.pt(13)
    }
    Rectangle {
        anchors.fill: parent
        anchors.margins: 1
        radius: 5
        color: "transparent"
        border.color: theme.focus
        border.width: 2
        visible: b.focused
    }
    MouseArea {
        id: ma
        anchors.fill: parent
        hoverEnabled: true
        onClicked: if (b.enabled) b.clicked()
    }
    Tip {
        theme: b.theme
        text: b.tip
        want: ma.containsMouse && !ma.pressed
    }
}
