// Saves a picture of some text (for the X11 test's "copied images are searchable by their words" check), then quits.
// Usage: qml tools/text-picture.qml -- <out.png>
import QtQuick
import QtQuick.Window

Window {
    width: 420
    height: 90
    visible: true
    color: "white"
    Rectangle {
        id: card
        anchors.fill: parent
        color: "white"
        Text { x: 16; y: 28; text: "Quarterly budget meeting notes"; color: "#1A1A1A"; font.family: "Noto Sans"; font.pixelSize: 22 }
    }
    Timer {
        interval: 600
        running: true
        onTriggered: card.grabToImage(function (r) {
            const a = Qt.application.arguments
            r.saveToFile(a[a.length - 1])
            Qt.quit()
        })
    }
}
