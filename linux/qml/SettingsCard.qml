// One Settings card (Mac: SettingsCard): rounded box, title and grey description on the left, a control on the
// right. At least 64 high; 4 px gap below. Controls go inside and place themselves against the right edge (48 px in
// for switches, 16 px for buttons) and the card's middle. "link" adds a small underlined action under the text.
// "expandable" adds the Mac's arrow at the right edge, which shows or hides the options under the card.
import QtQuick

Item {
    id: card
    required property var theme
    property string title
    property string detail: ""
    property color detailColor: theme.secondary
    property real trailingWidth: 128
    property bool hasToggle: false
    property real textLeft: 16
    // A small underlined action under the text ("Add another"), if set.
    property string link: ""
    signal linkClicked()
    property bool expandable: false
    property bool expanded: false
    signal expandClicked()
    readonly property real textW: Math.max(80, width - textLeft - trailingWidth - 48)
    readonly property real boxH: Math.max(64, Math.ceil(textCol.height) + 26)
    default property alias content: slot.data
    height: boxH + 4

    Rectangle {
        width: card.width
        height: card.boxH
        radius: 4
        color: theme.card
        border.color: theme.cardStroke
        border.width: 1
    }
    Column {
        id: textCol
        x: card.textLeft
        y: Math.round(card.boxH / 2 - height / 2)
        width: card.textW
        spacing: 2
        Text {
            width: parent.width
            text: card.title
            wrapMode: Text.Wrap
            lineHeightMode: Text.FixedHeight
            lineHeight: 20
            color: theme.text
            font.family: theme.fontFamily
            font.pointSize: theme.pt(14)
        }
        Text {
            visible: card.detail !== ""
            width: parent.width
            text: card.detail
            wrapMode: Text.Wrap
            lineHeightMode: Text.FixedHeight
            lineHeight: 16
            color: card.detailColor
            font.family: theme.fontFamily
            font.pointSize: theme.pt(12)
        }
        Text {
            visible: card.link !== ""
            text: card.link
            lineHeightMode: Text.FixedHeight
            lineHeight: 16
            color: theme.hyperlink
            font.family: theme.fontFamily
            font.pointSize: theme.pt(12)
            font.underline: true
            activeFocusOnTab: visible
            Accessible.role: Accessible.Button
            Accessible.name: card.link + ": " + card.title
            Keys.onSpacePressed: card.linkClicked()
            Keys.onReturnPressed: card.linkClicked()
            Rectangle {
                visible: parent.activeFocus
                anchors.fill: parent
                anchors.margins: -2
                radius: 3
                color: "transparent"
                border.color: theme.text
                border.width: 1
            }
            MouseArea {
                anchors.fill: parent
                anchors.margins: -3
                cursorShape: Qt.PointingHandCursor
                onClicked: card.linkClicked()
            }
        }
    }
    Item {
        id: slot
        width: card.width
        height: card.boxH
    }
    FluentButton {
        visible: card.expandable
        theme: card.theme
        glyph: card.expanded ? "chevronUp" : "chevronDown"
        glyphSize: 12
        tip: card.expanded ? "Hide options" : "Show options"
        x: card.width - 44
        y: Math.round(card.boxH / 2 - 16)
        width: 32
        height: 32
        onClicked: card.expandClicked()
    }
}
