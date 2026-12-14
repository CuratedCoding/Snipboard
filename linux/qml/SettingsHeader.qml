// A section title in Settings (Mac: SectionHeader): 14 px semibold, 22 px above (none for the first), 30 high.
import QtQuick

Item {
    id: h
    required property var theme
    property alias text: label.text
    property bool first: false
    readonly property real gap: first ? 0 : 22
    height: gap + 30
    Text {
        id: label
        x: 2
        y: h.gap + 2
        color: h.theme.text
        font.family: h.theme.fontFamily
        font.pointSize: h.theme.pt(14)
        font.weight: Font.DemiBold
    }
}
