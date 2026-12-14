// On/Off switch (Mac: FluentToggle, the Windows 11 ToggleSwitch): 40 × 20 track, knob that grows on hover,
// "On"/"Off" beside it. 92 × 32 in all.
import QtQuick

Item {
    id: t
    required property var theme
    property bool checked: false
    signal toggled(bool on)
    width: 92
    height: 32
    Accessible.role: Accessible.CheckBox
    Accessible.checkable: true
    Accessible.checked: checked
    activeFocusOnTab: true
    Keys.onSpacePressed: flip()

    function flip() { checked = !checked; toggled(checked) }

    readonly property real knob: ma.containsMouse ? 14 : 12

    Rectangle {
        id: track
        x: 0.5
        y: Math.round(t.height / 2 - 10) + 0.5
        width: 39
        height: 19
        radius: 9.5
        color: t.checked ? (ma.containsMouse ? theme.accentHover : theme.accent)
                         : (theme.dark ? Qt.rgba(1, 1, 1, ma.containsMouse ? 0.08 : 0.03) : Qt.rgba(0, 0, 0, ma.containsMouse ? 0.06 : 0.02))
        border.color: t.checked ? "transparent" : theme.toggleOffStroke
        border.width: t.checked ? 0 : 1
    }
    Rectangle {
        width: t.knob
        height: t.knob
        radius: t.knob / 2
        y: track.y + track.height / 2 - t.knob / 2
        x: t.checked ? track.x + track.width - 5 - t.knob + (12 - t.knob) / 2 + 1 : track.x + 4 - (t.knob - 12) / 2
        color: t.checked ? theme.toggleOnKnob : theme.toggleOffKnob
        Behavior on x { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
    }
    Text {
        x: 52
        height: t.height
        verticalAlignment: Text.AlignVCenter
        text: t.checked ? "On" : "Off"
        color: theme.text
        font.family: theme.fontFamily
        font.pointSize: theme.pt(14)
    }
    Rectangle {
        visible: t.activeFocus
        x: track.x - 3
        y: track.y - 3
        width: track.width + 6
        height: track.height + 6
        radius: height / 2
        color: "transparent"
        border.color: theme.text
        border.width: 2
    }
    MouseArea {
        id: ma
        anchors.fill: parent
        hoverEnabled: true
        onClicked: t.flip()
    }
}
