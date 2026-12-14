// The Snip | Record segmented switch (Mac: CaptureModeToggle): a grey track,
// the chosen half as a white pill with a short accent bar under its icon. Screen recording isn't in this version
// yet, so the Record half is greyed out.
import QtQuick

Item {
    id: t
    required property var theme
    property string kind: "snip"
    property real segmentWidth: 38
    property bool overlayStyle: false
    property bool noSelection: false
    property bool recordAvailable: false
    signal changed(string kind)
    width: segmentWidth * 2
    height: 32

    Rectangle {
        anchors.fill: parent
        anchors.margins: 0.5
        radius: 4
        color: t.overlayStyle ? Qt.rgba(0, 0, 0, 0.035) : theme.segmentTrack
    }
    Repeater {
        model: 2
        Item {
            id: seg
            required property int index
            readonly property bool selected: !t.noSelection && (index === 0) === (t.kind === "snip")
            readonly property bool usable: index === 0 || t.recordAvailable
            x: index * t.segmentWidth
            width: t.segmentWidth
            height: t.height
            Rectangle {
                visible: sma.containsMouse && !seg.selected && seg.usable
                anchors.fill: parent
                anchors.margins: 1
                radius: 4
                color: Qt.rgba(0, 0, 0, 0.03)
            }
            Rectangle {
                visible: seg.selected
                anchors.fill: parent
                anchors.margins: 0.5
                radius: 4
                color: Qt.rgba(1, 1, 1, 0.92)
                border.color: Qt.rgba(0, 0, 0, 0.09)
                border.width: 1
            }
            Rectangle {
                visible: seg.selected
                width: 16
                height: 3
                radius: 1.5
                x: Math.round(seg.width / 2 - 8)
                y: seg.height - 6
                color: theme.accent
            }
            Glyph {
                name: seg.index === 0 ? "camera" : "video"
                color: seg.usable ? theme.text : theme.disabled
                x: Math.round(seg.width / 2 - 8)
                y: Math.round(seg.height / 2 - 8) - 1
            }
            MouseArea {
                id: sma
                anchors.fill: parent
                hoverEnabled: true
                onClicked: {
                    if (!seg.usable) return
                    const k = seg.index === 0 ? "snip" : "record"
                    if (t.noSelection || k !== t.kind) t.changed(k)
                }
            }
            Tip {
                theme: t.theme
                text: seg.index === 0 ? "Snip" : (t.recordAvailable ? "Record" : "Screen recording isn't in this version yet")
                want: sma.containsMouse && !sma.pressed
            }
        }
    }
}
