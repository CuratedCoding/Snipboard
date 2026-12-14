// A toolbar button as the Mac app draws it (FluentButton): "subtle" (no fill until hovered, a grey fill while
// toggled on), "standard" (light fill, 1 px stroke, darker bottom edge) or "accent" (blue). Icon, optional title,
// optional drop-down chevron, tooltip.
import QtQuick

Item {
    id: b
    required property var theme
    property string style: "subtle"
    property string glyph: ""
    property string title: ""
    property string tip: ""
    property bool chevron: false
    property bool toggled: false
    property real glyphSize: 16
    signal clicked()
    readonly property real contentW: (glyph !== "" ? glyphSize : 0) + (title !== "" ? (glyph !== "" ? 8 : 0) + label.implicitWidth : 0)
                                     + (chevron ? 18 : 0)
    implicitWidth: style === "subtle" ? Math.max(contentW + (title === "" ? 20 : 22), 36) : Math.max(contentW + 24, 32)
    implicitHeight: 32
    width: implicitWidth
    height: implicitHeight
    Accessible.role: Accessible.Button
    Accessible.name: tip || title

    readonly property color fg: !enabled ? theme.disabled : style === "accent" ? "white" : theme.text

    // Subtle.
    Rectangle {
        visible: b.style === "subtle" && (b.toggled || ma.containsMouse || ma.pressed) && b.enabled
        anchors.fill: parent
        anchors.margins: b.toggled ? 0.5 : 0
        radius: 4
        color: b.toggled ? Qt.rgba(0, 0, 0, ma.containsMouse ? 0.07 : 0.055) : ma.pressed ? theme.subtlePressed : theme.subtleHover
    }
    // Subtle and toggled but disabled keeps its grey.
    Rectangle {
        visible: b.style === "subtle" && b.toggled && !b.enabled
        anchors.fill: parent
        anchors.margins: 0.5
        radius: 4
        color: Qt.rgba(0, 0, 0, 0.055)
    }
    // Standard.
    Rectangle {
        visible: b.style === "standard"
        anchors.fill: parent
        radius: 4
        color: ma.pressed ? theme.controlFillPressed : ma.containsMouse ? theme.controlFillHover : theme.controlFill
        border.color: theme.controlStroke
        border.width: 1
        Rectangle {
            visible: !ma.pressed
            x: 1
            width: parent.width - 2
            y: parent.height - 1
            height: 1
            color: theme.controlStrokeBottom
        }
    }
    // Accent.
    Rectangle {
        visible: b.style === "accent"
        anchors.fill: parent
        radius: 4
        color: ma.containsMouse ? theme.accentHover : theme.accent
    }

    Glyph {
        id: icon
        visible: b.glyph !== ""
        name: b.glyph
        size: b.glyphSize
        // The Mac tints New's plus sign blue (the accent with 15 % black).
        color: b.glyph === "add" && b.style === "standard" && b.enabled ? "#0058A2" : b.fg
        x: Math.round(b.width / 2 - b.contentW / 2)
        y: Math.round(b.height / 2 - b.glyphSize / 2)
    }
    Text {
        id: label
        visible: b.title !== ""
        text: b.title
        x: Math.round(b.width / 2 - b.contentW / 2) + (b.glyph !== "" ? b.glyphSize + 8 : 0)
        height: b.height - 1
        verticalAlignment: Text.AlignVCenter
        color: b.fg
        font.family: theme.fontFamily
        font.pointSize: theme.pt(14)
    }
    Glyph {
        visible: b.chevron
        name: "chevronDown"
        size: 12
        color: Qt.rgba(b.fg.r, b.fg.g, b.fg.b, 0.75)
        x: Math.round(b.width / 2 - b.contentW / 2) + b.contentW - 12
        y: Math.round(b.height / 2 - 6)
    }
    MouseArea {
        id: ma
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        onClicked: if (b.enabled) b.clicked()
    }
    Tip {
        theme: b.theme
        text: b.tip
        want: ma.containsMouse && !ma.pressed
    }
}
