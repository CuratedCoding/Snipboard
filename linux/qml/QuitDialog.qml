// "Quit SnipBoard?", asked only by the tray menu's Quit (Mac: the menu bar icon's and the Dock's Quit). `snipboard
// --quit` and the end of the session never ask. Everything is centred, with only "Shortcuts" and "history" in bold; the
// buttons are side by side below, Cancel left and Quit (the default) right (Mac: QuitQuestion.swift).
import QtQuick
import QtQuick.Window

Window {
    id: q
    required property var snipper
    property string fontFamily: Application.font.family
    signal confirmed()

    FluentTheme { id: ft; fontFamily: q.fontFamily }

    title: "SnipBoard"      // the question itself is the heading inside
    flags: Qt.Dialog | Qt.WindowStaysOnTopHint
    color: ft.windowBg
    visible: false
    readonly property int fitWidth: Math.max(300, Math.ceil(message.implicitWidth) + 56)
    readonly property int fitHeight: Math.ceil(column.implicitHeight) + 20 + 20
    width: fitWidth
    height: fitHeight
    minimumWidth: fitWidth
    maximumWidth: fitWidth
    minimumHeight: fitHeight
    maximumHeight: fitHeight

    function ask() {
        if (!visible) {
            const s = JSON.parse(snipper.screenAt())
            x = Math.round((s.ax || 0) + ((s.aw || 1280) - width) / 2)
            y = Math.round((s.ay || 0) + ((s.ah || 800) - height) / 2)
        }
        show()
        raise()
        requestActivate()
        quitButton.forceActiveFocus()
    }
    function accept() {
        close()
        confirmed()
    }

    FocusScope {
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: q.close()

        Column {
            id: column
            x: 20
            y: 20
            width: parent.width - 40
            Image {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 64
                height: 64
                source: "image://snip/appicon64"
                cache: false
            }
            Item { width: 1; height: 14 }
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: "Quit SnipBoard?"
                color: ft.text
                font.family: ft.fontFamily
                font.pointSize: ft.pt(17)
                font.weight: Font.DemiBold
            }
            Item { width: 1; height: 10 }
            Text {
                id: message
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                textFormat: Text.StyledText
                text: "While closed no<br><b>Shortcuts</b> will be available<br>and no clipboard <b>history</b> will be stored"
                color: ft.text
                font.family: ft.fontFamily
                font.pointSize: ft.pt(14)
                lineHeight: 1.15
            }
            Item { width: 1; height: 20 }
            Row {
                id: buttons
                spacing: 10
                readonly property int each: Math.floor((column.width - spacing) / 2)
                StdButton {
                    id: cancelButton
                    theme: ft
                    text: "Cancel"
                    width: buttons.each
                    Keys.onEnterPressed: clicked()
                    onClicked: q.close()
                }
                FluentButton {
                    id: quitButton
                    theme: ft
                    style: "accent"
                    title: "Quit"
                    width: buttons.each
                    activeFocusOnTab: true
                    focus: true
                    Keys.onReturnPressed: q.accept()
                    Keys.onEnterPressed: q.accept()
                    Keys.onSpacePressed: q.accept()
                    onClicked: q.accept()
                    Rectangle {
                        visible: quitButton.activeFocus
                        anchors.fill: parent
                        anchors.margins: -3
                        radius: 6
                        color: "transparent"
                        border.color: ft.text
                        border.width: 2
                    }
                }
            }
        }
    }

    // For comparing with the Mac (--screenshot … --state quit).
    function takeScreenshot(path) {
        ask()
        shotTimer.path = path
        shotTimer.start()
    }
    Timer {
        id: shotTimer
        property string path
        interval: 1000
        onTriggered: q.contentItem.grabToImage(function (r) {
            r.saveToFile(shotTimer.path)
            Qt.quit()
        })
    }
}
