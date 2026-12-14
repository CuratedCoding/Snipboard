// "Clear all clipboard history?" (Mac: NSAlert with a "Don't ask again" box), drawn inside the panel.
import QtQuick
import QtQuick.Controls

Popup {
    id: d
    required property var theme
    property string title
    property string message
    property string confirmTitle: "OK"
    property string cancelTitle: "Cancel"
    property bool askAgain: false
    property bool dontAsk: false
    signal confirmed(bool dontAskAgain)
    signal declined()      // the second button or Esc
    modal: true
    focus: true
    padding: 20
    width: Math.min(320, (parent ? parent.width : 320) - 24)
    x: Math.round(((parent ? parent.width : width) - width) / 2)
    y: Math.round(((parent ? parent.height : height) - height) / 2)
    closePolicy: Popup.CloseOnEscape
    property bool answered: false
    onClosed: if (!answered) declined()
    onAboutToShow: answered = false
    onOpened: { dontAsk = false; cancelButton.forceActiveFocus() }

    Overlay.modal: Rectangle { color: d.theme.dark ? Qt.rgba(0, 0, 0, 0.35) : Qt.rgba(0, 0, 0, 0.15); radius: 10 }

    background: Rectangle {
        radius: 8
        color: theme.dark ? "#2B2B2B" : "#FBFBFB"
        border.color: theme.dark ? Qt.rgba(1, 1, 1, 0.1) : Qt.rgba(0, 0, 0, 0.1)
        border.width: 1
    }

    component DialogButton: Rectangle {
        id: db
        property string label
        property bool primary: false
        signal activated()
        width: (d.availableWidth - 8) / 2
        height: 32
        radius: 4
        color: primary ? (bma.pressed ? Qt.darker(theme.accent, 1.15) : bma.containsMouse ? Qt.lighter(theme.accent, 1.08) : theme.accent)
                       : (bma.pressed ? theme.pressed : bma.containsMouse ? theme.hover : theme.fieldFill)
        border.color: primary ? "transparent" : theme.tileStroke
        border.width: 1
        activeFocusOnTab: true
        Keys.onReturnPressed: activated()
        Keys.onEnterPressed: activated()
        Keys.onSpacePressed: activated()
        Text {
            anchors.centerIn: parent
            text: db.label
            color: db.primary ? (theme.dark ? "black" : "white") : theme.text
            font.family: theme.fontFamily
            font.pointSize: theme.pt(13.5)
        }
        Rectangle {
            anchors.fill: parent
            anchors.margins: -3
            radius: 6
            color: "transparent"
            border.color: theme.focus
            border.width: 2
            visible: db.activeFocus
        }
        MouseArea { id: bma; anchors.fill: parent; hoverEnabled: true; onClicked: db.activated() }
    }

    contentItem: Column {
        spacing: 12
        Text {
            width: d.availableWidth
            text: d.title
            wrapMode: Text.Wrap
            color: theme.text
            font.family: theme.fontFamily
            font.pointSize: theme.pt(16)
            font.weight: Font.DemiBold
        }
        Text {
            width: d.availableWidth
            text: d.message
            wrapMode: Text.Wrap
            color: theme.text
            font.family: theme.fontFamily
            font.pointSize: theme.pt(13)
        }
        Row {
            visible: d.askAgain
            spacing: 8
            Rectangle {
                width: 18
                height: 18
                radius: 4
                anchors.verticalCenter: parent.verticalCenter
                color: d.dontAsk ? theme.accent : "transparent"
                border.width: d.dontAsk ? 0 : 1.2
                border.color: theme.secondary
                Glyph { anchors.centerIn: parent; visible: d.dontAsk; name: "check"; size: 12; color: theme.dark ? "black" : "white" }
                MouseArea { anchors.fill: parent; onClicked: d.dontAsk = !d.dontAsk }
            }
            Text {
                text: "Don't ask again"
                anchors.verticalCenter: parent.verticalCenter
                color: theme.text
                font.family: theme.fontFamily
                font.pointSize: theme.pt(13)
                MouseArea { anchors.fill: parent; onClicked: d.dontAsk = !d.dontAsk }
            }
        }
        Item { width: 1; height: 4 }
        Row {
            spacing: 8
            DialogButton {
                label: d.confirmTitle
                primary: true
                onActivated: { d.answered = true; d.close(); d.confirmed(d.dontAsk) }
            }
            DialogButton {
                id: cancelButton
                label: d.cancelTitle
                onActivated: d.close()
            }
        }
    }
}
