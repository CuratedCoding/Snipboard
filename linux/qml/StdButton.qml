// Windows 11 button as the Mac app draws it (drawStandardButton / FluentButton): standard (light fill, 1 px
// stroke, darker bottom edge), or subtle with a chevron for drop-downs ("dropdown: true").
import QtQuick

Item {
    id: b
    required property var theme
    property string text
    property bool dropdown: false
    signal clicked()
    implicitWidth: dropdown ? Math.max(Math.ceil(label.implicitWidth) + 6 + 12 + 22, 36) : Math.max(Math.ceil(label.implicitWidth) + 24, 32)
    width: implicitWidth
    height: 32
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: text
    Keys.onSpacePressed: clicked()
    Keys.onReturnPressed: clicked()

    Rectangle {
        anchors.fill: parent
        radius: 4
        visible: !b.dropdown
        color: ma.pressed ? theme.controlFillPressed : ma.containsMouse ? theme.controlFillHover : theme.controlFill
        border.color: theme.controlStroke
        border.width: 1
        // Darker bottom edge (ControlStrokeColorSecondary), hidden while pressed.
        Rectangle {
            visible: !ma.pressed
            x: 1
            width: parent.width - 2
            y: parent.height - 1
            height: 1
            color: theme.controlStrokeBottom
        }
    }
    Rectangle {
        anchors.fill: parent
        radius: 4
        visible: b.dropdown
        color: ma.pressed ? theme.subtlePressed : ma.containsMouse ? theme.subtleHover : "transparent"
    }
    Text {
        id: label
        x: b.dropdown ? Math.round(b.width / 2 - (implicitWidth + 18) / 2) : Math.round(b.width / 2 - implicitWidth / 2)
        height: b.height - 1
        verticalAlignment: Text.AlignVCenter
        text: b.text
        color: theme.text
        font.family: theme.fontFamily
        font.pointSize: theme.pt(14)
    }
    Glyph {
        visible: b.dropdown
        name: "chevronDown"
        size: 12
        color: Qt.rgba(theme.text.r, theme.text.g, theme.text.b, 0.75)
        x: label.x + label.implicitWidth + 6
        y: Math.round(b.height / 2 - 6)
    }
    Rectangle {
        visible: b.activeFocus
        anchors.fill: parent
        anchors.margins: -2
        radius: 6
        color: "transparent"
        border.color: theme.text
        border.width: 2
    }
    MouseArea {
        id: ma
        anchors.fill: parent
        hoverEnabled: true
        onClicked: { b.forceActiveFocus(); b.clicked() }
    }
}
