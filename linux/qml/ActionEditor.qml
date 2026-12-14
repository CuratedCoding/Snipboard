// Adding or changing a saved action (Settings > AI > Saved actions): a name for the AI box's Actions menu, and the
// instruction it sends (PowerToys Advanced Paste's custom actions).
import QtQuick
import QtQuick.Controls

Popup {
    id: ae
    required property var ai
    required property var theme
    property var action: ({})
    property string model: ""
    property real temperature: 0.3
    readonly property var cfg: JSON.parse(ai.config || "{}")
    readonly property var profiles: cfg.profiles || []
    readonly property var freedom: cfg.freedom || []
    modal: true
    focus: true
    padding: 20
    width: Math.min(460, (parent ? parent.width : 460) - 40)
    x: Math.round(((parent ? parent.width : width) - width) / 2)
    y: Math.round(((parent ? parent.height : height) - height) / 3)
    closePolicy: Popup.CloseOnEscape

    function edit(a) {
        action = a || { id: "", name: "", prompt: "", model: "" }
        model = action.model || ""
        temperature = typeof action.temperature === "number" ? action.temperature : (cfg.freeTemperature || 0.3)
        nameBox.text = action.name
        promptBox.text = action.prompt
        open()
        Qt.callLater(() => (a ? promptBox : nameBox).input.forceActiveFocus())
    }

    function save() {
        if (promptBox.text.trim() === "") { promptBox.input.forceActiveFocus(); return }
        ai.saveAction(JSON.stringify({ id: action.id, name: nameBox.text, prompt: promptBox.text, model: model, temperature: temperature }))
        close()
    }

    Overlay.modal: Rectangle { color: ae.theme.dark ? Qt.rgba(0, 0, 0, 0.35) : Qt.rgba(0, 0, 0, 0.15) }
    background: Rectangle {
        radius: 8
        color: ae.theme.dark ? "#2B2B2B" : "#FBFBFB"
        border.color: ae.theme.dark ? Qt.rgba(1, 1, 1, 0.1) : Qt.rgba(0, 0, 0, 0.1)
        border.width: 1
    }

    contentItem: Column {
        spacing: 8
        Text {
            text: ae.action.id ? "Edit action" : "Add an action"
            color: ae.theme.text
            font.family: ae.theme.fontFamily
            font.pointSize: ae.theme.pt(17)
            font.weight: Font.DemiBold
        }
        Text {
            width: parent.width
            wrapMode: Text.Wrap
            text: "Saved actions appear in the clipboard's AI box. Choosing one sends its instruction with the selected tile."
            color: ae.theme.secondary
            font.family: ae.theme.fontFamily
            font.pointSize: ae.theme.pt(12)
        }
        Item { width: 1; height: 4 }
        Text { text: "Name"; color: ae.theme.text; font.family: ae.theme.fontFamily; font.pointSize: ae.theme.pt(14) }
        TextBox {
            id: nameBox
            theme: ae.theme
            width: parent.width
            placeholder: "For example: Make it shorter"
            accessibleName: "Action name"
            onAccepted: promptBox.input.forceActiveFocus()
        }
        Text { text: "Instruction"; color: ae.theme.text; font.family: ae.theme.fontFamily; font.pointSize: ae.theme.pt(14) }
        TextBox {
            id: promptBox
            theme: ae.theme
            width: parent.width
            lines: 4
            placeholder: "What should it do with the text?"
            accessibleName: "Instruction"
        }
        Text { text: "Model"; color: ae.theme.text; font.family: ae.theme.fontFamily; font.pointSize: ae.theme.pt(14) }
        StdButton {
            id: modelButton
            theme: ae.theme
            dropdown: true
            readonly property var own: ae.profiles.find(p => p.id === ae.model)
            text: own ? own.name : "The one picked in the AI box"
            onClicked: {
                const items = [{ title: "The one picked in the AI box", selected: !own, action: () => ae.model = "" }]
                for (const p of ae.profiles) items.push({ title: p.name, selected: p.id === ae.model, action: () => ae.model = p.id })
                const pt = modelButton.mapToItem(ae.contentItem, 0, modelButton.height)
                modelMenu.show(items, pt.x, pt.y, true)
            }
        }
        Text { text: "Wording"; color: ae.theme.text; font.family: ae.theme.fontFamily; font.pointSize: ae.theme.pt(14) }
        StdButton {
            id: freedomButton
            theme: ae.theme
            dropdown: true
            // The closest choice (a value from an older or hand-edited file still shows something sensible).
            readonly property var current: ae.freedom.reduce((best, f) => !best || Math.abs(f.value - ae.temperature) < Math.abs(best.value - ae.temperature) ? f : best, null)
            text: current ? current.title : "Balanced"
            onClicked: {
                const items = ae.freedom.map(f => ({ title: f.title, selected: current === f, action: () => ae.temperature = f.value }))
                const pt = freedomButton.mapToItem(ae.contentItem, 0, freedomButton.height)
                modelMenu.show(items, pt.x, pt.y, true)
            }
        }
        Text {
            width: parent.width
            wrapMode: Text.Wrap
            text: freedomButton.current ? freedomButton.current.detail + "." : ""
            color: ae.theme.secondary
            font.family: ae.theme.fontFamily
            font.pointSize: ae.theme.pt(12)
        }
        Item { width: 1; height: 6 }
        Item {
            width: parent.width
            height: 32
            StdButton {
                id: cancel
                theme: ae.theme
                text: "Cancel"
                x: saveB.x - width - 8
                onClicked: ae.close()
            }
            FluentButton {
                id: saveB
                theme: ae.theme
                style: "accent"
                title: "Save"
                width: 86
                x: parent.width - width
                enabled: promptBox.text.trim() !== ""
                onClicked: ae.save()
            }
        }
    }

    FluentMenu {
        id: modelMenu
        theme: ae.theme
        parent: ae.contentItem
    }
}
