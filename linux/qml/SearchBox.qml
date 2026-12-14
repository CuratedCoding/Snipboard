// Rounded search field with a magnifier and a clear button (Mac: ClipSearchBox, Fluent text box).
import QtQuick

Rectangle {
    id: box
    required property var theme
    property alias text: input.text
    property alias input: input
    signal edited(string text)
    signal cleared()
    signal keyPressed(var event)
    height: 32
    radius: 5
    color: theme.fieldFill
    border.color: theme.tileStroke
    border.width: 1

    Glyph {
        name: "search"
        size: 15
        color: theme.secondary
        x: 11
        y: Math.round(box.height / 2 - 7.5)
    }
    TextInput {
        id: input
        x: 34
        width: box.width - 34 - 34
        anchors.verticalCenter: parent.verticalCenter
        clip: true
        color: theme.text
        selectionColor: theme.dark ? Qt.rgba(1, 1, 1, 0.25) : Qt.rgba(0, 0, 0, 0.15)
        selectedTextColor: theme.text
        font.family: theme.fontFamily
        font.pointSize: theme.pt(13.5)
        Accessible.name: "Search clipboard history"
        onTextEdited: box.edited(text)
        Keys.onPressed: function (e) { box.keyPressed(e) }
        Text {
            visible: input.text === ""
            text: "Search"
            color: theme.secondary
            font: input.font
        }
    }
    IconButton {
        theme: box.theme
        glyph: "close"
        tip: "Clear search"
        x: box.width - 32
        y: Math.round(box.height / 2 - 13)
        width: 28
        height: 26
        onClicked: box.cleared()
    }
    // Accent underline while typing.
    Rectangle {
        visible: input.activeFocus
        x: 1
        width: box.width - 2
        y: box.height - 2
        height: 2
        color: theme.accent
    }
}
