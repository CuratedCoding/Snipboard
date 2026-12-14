// The notification after a snip taken with the shortcut (Mac: ToastWindow): the
// snip across the top, two lines saying what happened, and "Markup and share", which opens the editor. Clicking
// anywhere on it does the same. It sits at the bottom right of the main screen and fades after 6 seconds.
import QtQuick
import QtQuick.Window

Window {
    id: t
    required property var ctl
    required property var theme
    readonly property bool shot: ctl.engine.screenshot !== ""
    title: "SnipBoard Notification"
    flags: shot ? Qt.Window : (Qt.ToolTip | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
                               | Qt.BypassWindowManagerHint)
    color: shot ? "#2E3843" : "transparent"
    visible: false
    // Room around the card for its shadow (the Mac picture has 20 px of desktop around it).
    readonly property int margin: 20
    width: card.width + margin * 2
    height: card.height + margin * 2

    property string doc: ""
    property string heroUrl: ""
    property real imgW: 0
    property real imgH: 0
    property string line1: ""
    property string line2: ""
    property bool hasButton: false
    property bool opened: false
    readonly property alias screenshotTimer: shotTimer

    function lines(outcome) {
        if (outcome === "saved") return ["Screenshot copied to clipboard", "Automatically saved to screenshots folder."]
        if (outcome === "failed") return ["Screenshot wasn't automatically saved", "Your screenshot was still copied to the clipboard."]
        return ["Screenshot copied to clipboard", "Select here to mark up and share the image."]
    }

    function showSnip(r) {
        releaseDoc()
        const l = lines(r.outcome)
        doc = r.doc
        heroUrl = r.url
        imgW = r.w
        imgH = r.h
        line1 = l[0]
        line2 = l[1]
        hasButton = true
        present()
    }

    function showText(title, detail) {
        releaseDoc()
        doc = ""
        heroUrl = ""
        imgW = 0
        imgH = 0
        line1 = title
        line2 = detail
        hasButton = false
        present()
    }

    function present() {
        opened = false
        if (!shot) {
            const s = JSON.parse(ctl.snipper.screenAt())
            const ax = s.ax || 0, ay = s.ay || 0, aw = s.aw || 1280, ah = s.ah || 800
            x = ax + aw - width - 16 + margin
            y = ay + ah - height - 16 + margin
        }
        card.opacity = shot ? 1 : 0
        show()
        raise()
        fadeIn.restart()
        if (!shot) hideTimer.restart()
    }

    function dismiss() {
        hideTimer.stop()
        fadeOut.stop()
        hide()
        releaseDoc()
    }

    // The snip stays in memory while the notification can still open it.
    function releaseDoc() {
        if (doc !== "" && !opened) ctl.snipper.dropDoc(doc)
        doc = ""
    }

    function openEditor() {
        if (doc === "") { dismiss(); return }
        opened = true
        const d = doc
        hideTimer.stop()
        hide()
        doc = ""
        ctl.openInEditor(d, 0)
    }

    Timer { id: hideTimer; interval: 6000; onTriggered: fadeOut.restart() }
    NumberAnimation { id: fadeIn; target: card; property: "opacity"; to: 1; duration: 200 }
    SequentialAnimation {
        id: fadeOut
        NumberAnimation { target: card; property: "opacity"; to: 0; duration: 300 }
        ScriptAction { script: t.dismiss() }
    }

    Item {
        id: content
        anchors.fill: parent
        Rectangle { visible: t.shot; anchors.fill: parent; color: "#2E3843" }

        Repeater {
            model: 5
            Rectangle {
                required property int index
                x: t.margin - index * 2
                y: t.margin - index * 2 + 4
                width: card.width + index * 4
                height: card.height + index * 4
                radius: 8 + index * 2
                opacity: card.opacity
                color: Qt.rgba(0, 0, 0, 0.06 - index * 0.011)
            }
        }

        Rectangle {
            id: card
            x: t.margin
            y: t.margin
            width: 364
            readonly property real heroH: t.imgW > 0 ? Math.min(180, width * t.imgH / Math.max(1, t.imgW)) : 0
            height: heroH + 40 + 56 + (t.hasButton ? 48 : 8)
            radius: 8
            color: "#F3F3F3"
            clip: true

            Rectangle {
                visible: card.heroH > 0
                width: card.width
                height: card.heroH
                color: "#E5E5E5"
                Image {
                    readonly property real iw: Math.min(card.width, card.heroH * t.imgW / Math.max(1, t.imgH))
                    x: Math.round((card.width - iw) / 2)
                    width: iw
                    height: card.heroH
                    source: t.heroUrl
                    cache: false
                    smooth: true
                    mipmap: true
                    fillMode: Image.Stretch
                }
            }
            Image {
                x: 16
                y: card.heroH + 14
                width: 16
                height: 16
                source: "image://snip/appicon"
                smooth: true
                mipmap: true
            }
            Text {
                x: 40
                y: card.heroH + 14
                height: 16
                verticalAlignment: Text.AlignVCenter
                text: "SnipBoard"
                color: t.theme.text
                font.family: t.theme.fontFamily
                font.pointSize: t.theme.pt(12)
            }
            Text {
                x: 16
                y: card.heroH + 42
                width: card.width - 32
                elide: Text.ElideRight
                text: t.line1
                color: t.theme.text
                font.family: t.theme.fontFamily
                font.pointSize: t.theme.pt(14)
                font.weight: Font.DemiBold
            }
            Text {
                x: 16
                y: card.heroH + 64
                width: card.width - 32
                elide: Text.ElideRight
                text: t.line2
                color: t.theme.secondary
                font.family: t.theme.fontFamily
                font.pointSize: t.theme.pt(14)
            }
            MouseArea {
                anchors.fill: parent
                onClicked: t.openEditor()
            }
            FluentButton {
                visible: t.hasButton
                theme: t.theme
                style: "standard"
                title: "Markup and share"
                x: 16
                y: card.height - 44
                width: card.width - 32
                onClicked: t.openEditor()
            }
            Rectangle {
                anchors.fill: parent
                radius: 8
                color: "transparent"
                border.color: Qt.rgba(0, 0, 0, 0.1)
                border.width: 1
            }
        }
    }

    Timer {
        id: shotTimer
        interval: 1200
        onTriggered: content.grabToImage(function (r) {
            r.saveToFile(t.ctl.engine.screenshot)
            Qt.quit()
        })
    }
}
