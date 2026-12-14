// Windows 11 TextBox as the Mac app draws it (Fluent text field): light fill, 1 px stroke, darker bottom edge that
// turns into a 2 px accent line while typing. Single line, or several lines with `lines` > 1. `secret` hides what's
// typed (API keys).
import QtQuick

Rectangle {
    id: box
    required property var theme
    property alias text: input.text
    property string placeholder: ""
    property bool secret: false
    property bool monospace: false
    property int lines: 1
    property alias input: input
    property string accessibleName: placeholder
    signal edited()
    signal accepted()
    readonly property bool multi: lines > 1
    width: 240
    height: multi ? lines * 18 + 14 : 32
    radius: 4
    color: input.activeFocus ? (theme.dark ? "#1F1F1F" : "#FFFFFF") : (hover.hovered ? theme.controlFillHover : theme.controlFill)
    border.color: theme.controlStroke
    border.width: 1
    clip: true

    HoverHandler { id: hover; cursorShape: Qt.IBeamCursor }

    Flickable {
        id: flick
        x: 10
        y: box.multi ? 7 : 0
        width: box.width - 20
        height: box.multi ? box.height - 14 : box.height
        contentWidth: box.multi ? width : input.contentWidth
        contentHeight: box.multi ? input.contentHeight : height
        interactive: box.multi
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        function ensureVisible(r) {
            if (box.multi) {
                if (contentY >= r.y) contentY = r.y
                else if (contentY + height <= r.y + r.height) contentY = r.y + r.height - height
            } else {
                if (contentX >= r.x) contentX = r.x
                else if (contentX + width <= r.x + r.width) contentX = r.x + r.width - width + 1
            }
        }
        TextEdit {
            id: input
            width: box.multi ? flick.width : Math.max(flick.width, contentWidth + 2)
            height: box.multi ? Math.max(flick.height, contentHeight) : flick.height
            verticalAlignment: box.multi ? TextEdit.AlignTop : TextEdit.AlignVCenter
            wrapMode: box.multi ? TextEdit.Wrap : TextEdit.NoWrap
            color: theme.text
            selectByMouse: true
            selectionColor: theme.dark ? Qt.rgba(0x60 / 255, 0xCD / 255, 1, 0.45) : Qt.rgba(0, 0x67 / 255, 0xBF / 255, 0.3)
            selectedTextColor: theme.text
            font.family: box.monospace ? "monospace" : theme.fontFamily
            font.pointSize: theme.pt(box.monospace ? 12.5 : 14)
            textFormat: TextEdit.PlainText
            activeFocusOnTab: true
            persistentSelection: false
            Accessible.name: box.accessibleName
            Accessible.passwordEdit: box.secret
            onCursorRectangleChanged: flick.ensureVisible(cursorRectangle)
            onTextChanged: if (activeFocus) box.edited()
            // Hidden text: draw dots instead (the real text stays in `text`).
            opacity: box.secret ? 0 : 1
            Keys.onPressed: function (e) {
                if (!box.multi && (e.key === Qt.Key_Return || e.key === Qt.Key_Enter)) { e.accepted = true; box.accepted(); return }
                if (!box.multi && e.key === Qt.Key_Tab) { e.accepted = true; input.nextItemInFocusChain(true).forceActiveFocus(); return }
                if (!box.multi && e.key === Qt.Key_Backtab) { e.accepted = true; input.nextItemInFocusChain(false).forceActiveFocus(); return }
                if (box.multi && e.key === Qt.Key_Tab) { e.accepted = true; input.nextItemInFocusChain(true).forceActiveFocus(); return }
            }
        }
        Text {
            visible: box.secret
            height: flick.height
            verticalAlignment: Text.AlignVCenter
            text: "•".repeat(input.text.length)
            color: theme.text
            font.pointSize: theme.pt(14)
        }
    }
    Text {
        visible: input.text === "" && box.placeholder !== ""
        x: 10
        y: box.multi ? 7 : 0
        width: box.width - 20
        height: box.multi ? implicitHeight : box.height
        verticalAlignment: box.multi ? Text.AlignTop : Text.AlignVCenter
        elide: Text.ElideRight
        text: box.placeholder
        color: theme.secondary
        font.family: theme.fontFamily
        font.pointSize: theme.pt(14)
    }
    // Bottom edge: darker line, or the accent while typing.
    Rectangle {
        x: 1
        width: box.width - 2
        y: box.height - (input.activeFocus ? 2 : 1)
        height: input.activeFocus ? 2 : 1
        color: input.activeFocus ? theme.accent : theme.controlStrokeBottom
    }
}
