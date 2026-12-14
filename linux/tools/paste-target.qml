// A plain text box for the X11 test: SnipBoard pastes into it, and it prints what it holds.
import QtQuick
import QtQuick.Window

Window {
    title: "Paste target"
    x: 40
    y: 60
    width: 420
    height: 300
    visible: true
    color: "white"
    TextEdit {
        anchors.fill: parent
        anchors.margins: 8
        focus: true
        textFormat: TextEdit.PlainText
        onTextChanged: console.log("TEXT[" + text.replace(/\n/g, "\\n") + "]")
    }
}
