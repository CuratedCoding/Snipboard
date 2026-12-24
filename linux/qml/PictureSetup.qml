// The picture server (Settings > AI > Picture server): an optional service that makes new pictures when the AI box is
// asked for one ("add a picture of a lighthouse"). Anything with OpenAI's images/generations address works.
import QtQuick
import QtQuick.Controls

Popup {
    id: ps
    required property var ai
    required property var theme
    readonly property var cfg: JSON.parse(ai.config || "{}")
    property var saved: null            // the picture server as saved, or null
    property bool testing: false
    property int testRequest: 0
    property string message: ""
    property bool messageOk: true
    property string picture: ""
    modal: true
    focus: true
    padding: 20
    width: Math.min(500, (parent ? parent.width : 500) - 40)
    x: Math.round(((parent ? parent.width : width) - width) / 2)
    y: Math.round(((parent ? parent.height : height) - height) / 3)
    closePolicy: Popup.CloseOnEscape

    function edit() {
        saved = cfg.pictures || null
        urlBox.text = saved ? saved.endpoint : ""
        modelBox.text = saved ? saved.model : ""
        keyBox.text = ""
        message = ""
        picture = ""
        open()
        Qt.callLater(() => urlBox.input.forceActiveFocus())
    }
    function test() {
        if (testing) return
        picture = ""
        messageOk = true
        message = "Making a picture of a lighthouse…"
        testing = true
        testRequest = ai.testPictures(urlBox.text, modelBox.text, keyBox.text)
    }
    function save() {
        const r = JSON.parse(ai.savePictures(urlBox.text, modelBox.text, keyBox.text))
        if (r.ok) { close(); return }
        messageOk = false
        message = r.error
    }
    onClosed: { if (testing) ai.cancel(testRequest); testing = false; keyBox.text = "" }

    Connections {
        target: ps.ai
        function onPicturesTested(request, ok, message, picture) {
            if (request !== ps.testRequest || !ps.testing) return
            ps.testing = false
            ps.messageOk = ok
            ps.message = message
            ps.picture = picture
        }
    }

    Overlay.modal: Rectangle { color: ps.theme.dark ? Qt.rgba(0, 0, 0, 0.35) : Qt.rgba(0, 0, 0, 0.15) }
    background: Rectangle {
        radius: 8
        color: ps.theme.dark ? "#2B2B2B" : "#FBFBFB"
        border.color: ps.theme.dark ? Qt.rgba(1, 1, 1, 0.1) : Qt.rgba(0, 0, 0, 0.1)
        border.width: 1
    }

    component Label: Text {
        color: ps.theme.text
        font.family: ps.theme.fontFamily
        font.pointSize: ps.theme.pt(14)
    }
    component Detail: Text {
        width: parent.width
        wrapMode: Text.Wrap
        color: ps.theme.secondary
        font.family: ps.theme.fontFamily
        font.pointSize: ps.theme.pt(12)
    }

    contentItem: Column {
        spacing: 8
        Text {
            text: "Picture server"
            color: ps.theme.text
            font.family: ps.theme.fontFamily
            font.pointSize: ps.theme.pt(17)
            font.weight: Font.DemiBold
        }
        Detail { text: "Makes new pictures when you ask the AI box for one. Any server with OpenAI's images/generations address works. What you ask for is sent to it. The start of the tile's text goes along only when you ask for a picture of it, as in “draw this”." }
        Item { width: 1; height: 4 }
        Label { text: "Address" }
        TextBox {
            id: urlBox
            theme: ps.theme
            width: parent.width
            placeholder: "http://localhost:8080/v1"
            accessibleName: "Picture server address"
            onAccepted: modelBox.input.forceActiveFocus()
        }
        Label { text: "Model" }
        TextBox {
            id: modelBox
            theme: ps.theme
            width: parent.width
            placeholder: "The server's own, if it has only one"
            accessibleName: "Picture model"
            onAccepted: keyBox.input.forceActiveFocus()
        }
        Label { text: "API key" }
        TextBox {
            id: keyBox
            theme: ps.theme
            secret: true
            width: parent.width
            placeholder: ps.saved && ps.saved.hasKey ? "Saved in KDE Wallet" : "Only if the service needs one"
            accessibleName: "API key"
            onAccepted: ps.save()
        }
        Detail {
            visible: (keyBox.text !== "" || (ps.saved !== null && ps.saved.hasKey)) && ps.ai.isOpen(urlBox.text)
            text: "This address isn't encrypted (http), so the key can be read on the way. That's fine on your own network, but not over the internet."
        }
        Detail {
            visible: ps.message !== ""
            text: ps.message
            color: ps.messageOk ? ps.theme.secondary : ps.theme.warning
        }
        Image {
            visible: ps.picture !== ""
            source: ps.picture
            height: visible ? 140 : 0
            fillMode: Image.PreserveAspectFit
            smooth: true
        }
        Item { width: 1; height: 6 }
        Item {
            width: parent.width
            height: 32
            StdButton {
                id: testButton
                theme: ps.theme
                text: ps.testing ? "Testing…" : "Test"
                onClicked: ps.test()
            }
            StdButton {
                theme: ps.theme
                visible: ps.saved !== null
                text: "Remove"
                x: testButton.width + 8
                onClicked: { ps.ai.removePictures(); ps.close() }
            }
            StdButton {
                theme: ps.theme
                text: "Cancel"
                x: saveButton.x - width - 8
                onClicked: ps.close()
            }
            FluentButton {
                id: saveButton
                theme: ps.theme
                style: "accent"
                title: "Save"
                width: 86
                x: parent.width - width
                enabled: urlBox.text.trim() !== ""
                onClicked: ps.save()
            }
        }
    }
}
