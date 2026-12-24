// The AI box under the clipboard's top row (Mac: ClipWriteBox; PowerToys Advanced Paste's prompt box and actions):
// which tile is being worked on and the model picker, a field to describe the change with a send / stop button,
// the saved actions (Ctrl+1…9), and a status line: elapsed time while the answer streams in, a problem in plain
// words, or the hint. The answer arrives as a new tile at the top; Paste result pastes it.
import QtQuick

Item {
    id: box
    required property var theme
    required property var cfg            // the Ai object's config (parsed)
    property string sourcePreview: ""     // first words of the chosen tile ("" = none usable)
    property bool sourceMissing: false    // a tile is selected but it has no text
    property bool sourcePicture: false    // the tile is a picture
    property string profileId: ""
    property bool busy: false
    property string phase: ""             // reading (a picture), connecting, loading (the built-in model), thinking, writing
    property string preview: ""
    property string busyModel: ""
    property real startedAt: 0
    property string status: ""            // a problem (red) or a note (grey)
    property bool statusIsError: false
    property bool hasResult: false
    property alias field: input
    signal send()
    signal stop()
    signal closeRequested()
    signal pasteResult()
    signal runAction(var action)
    signal pickProfile(var button)
    signal setUpRequested()

    readonly property var profiles: cfg.profiles || []
    readonly property var actions: cfg.actions || []
    readonly property var profile: profiles.find(p => p.id === profileId) || profiles[0] || null
    readonly property bool noModels: profiles.length === 0
    readonly property real chipsH: actions.length && !noModels ? chips.height + 6 : 0
    height: 26 + 34 + chipsH + 4 + (busy ? 20 : Math.max(20, statusText.height)) + 4

    // Seconds since the request started, ticking while busy.
    property int elapsed: 0
    Timer {
        interval: 250
        repeat: true
        running: box.busy
        onTriggered: box.elapsed = Math.floor((Date.now() - box.startedAt) / 1000)
    }
    onBusyChanged: elapsed = 0
    function clock(s) { return s < 60 ? s + " s" : Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0") }

    // Line 1: what's being worked on, the model picker, close.
    Text {
        x: 2
        y: 0
        height: 24
        width: pickButton.x - 8
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
        text: box.sourcePreview !== "" ? "Selected tile: “" + box.sourcePreview + "”" : box.sourcePicture ? "Selected tile: a picture" : "Select a text or picture tile to work on"
        color: box.theme.text
        font.family: box.theme.fontFamily
        font.pointSize: box.theme.pt(12)
        font.weight: Font.DemiBold
    }
    IconButton {
        id: pickButton
        theme: box.theme
        visible: !box.noModels
        glyph: "intelligence"
        title: box.profile ? box.profile.name : ""
        tip: "Model for this request"
        height: 24
        width: Math.min(implicitWidth, 150)
        x: closeButton.x - width - 2
        y: 0
        clip: true
        onClicked: box.pickProfile(pickButton)
    }
    IconButton {
        id: closeButton
        theme: box.theme
        glyph: "close"
        tip: box.busy ? "Stop and close (Esc)" : "Close AI (Esc)"
        width: 28
        height: 24
        x: box.width - 28
        y: 0
        onClicked: box.closeRequested()
    }

    // Line 2: the field and send / stop.
    Rectangle {
        id: fieldBox
        y: 26
        width: box.width
        height: 34
        radius: 5
        color: box.theme.fieldFill
        border.color: box.theme.tileStroke
        border.width: 1
        TextInput {
            id: input
            x: 10
            width: parent.width - 10 - 38
            anchors.verticalCenter: parent.verticalCenter
            clip: true
            enabled: !box.noModels
            readOnly: box.busy
            color: box.theme.text
            selectionColor: box.theme.dark ? Qt.rgba(1, 1, 1, 0.25) : Qt.rgba(0, 0, 0, 0.15)
            selectedTextColor: box.theme.text
            selectByMouse: true
            font.family: box.theme.fontFamily
            font.pointSize: box.theme.pt(13.5)
            Accessible.name: "Describe what you want to do with the chosen tile"
            onTextEdited: if (!box.busy) box.status = ""
            Text {
                visible: input.text === ""
                width: input.width
                elide: Text.ElideRight
                text: box.noModels ? "Set up a model first" : box.sourcePicture ? "Ask about it, or say what to do with its text" : "What should it do? e.g. “make it shorter”"
                color: box.theme.secondary
                font: input.font
            }
        }
        IconButton {
            id: sendButton
            theme: box.theme
            glyph: box.busy ? "stop" : "send"
            tip: box.busy ? "Stop (Esc)" : "Send (Enter)"
            enabled: !box.noModels && (box.busy || input.text.trim() !== "")
            width: 30
            height: 28
            x: parent.width - 34
            y: 3
            onClicked: box.busy ? box.stop() : box.send()
        }
        Rectangle {
            visible: input.activeFocus
            x: 1
            width: parent.width - 2
            y: parent.height - 2
            height: 2
            color: box.theme.accent
        }
    }

    // Line 3: saved actions, numbered for Ctrl+1…9.
    Flow {
        id: chips
        visible: box.chipsH > 0
        y: 26 + 34 + 6
        width: box.width
        spacing: 4
        Repeater {
            model: box.actions
            Rectangle {
                id: chip
                required property var modelData
                required property int index
                width: chipText.implicitWidth + 16
                height: 24
                radius: 12
                color: cma.pressed ? box.theme.pressed : cma.containsMouse ? box.theme.hover : "transparent"
                border.color: box.theme.tileStroke
                border.width: 1
                opacity: box.busy ? 0.5 : 1
                Text {
                    id: chipText
                    anchors.centerIn: parent
                    text: (chip.index < 9 ? (chip.index + 1) + "  " : "") + chip.modelData.name
                    color: box.theme.text
                    font.family: box.theme.fontFamily
                    font.pointSize: box.theme.pt(11.5)
                }
                MouseArea {
                    id: cma
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !box.busy
                    onClicked: box.runAction(chip.modelData)
                }
                Tip {
                    theme: box.theme
                    text: chip.index < 9 ? "Ctrl+" + (chip.index + 1) : ""
                    want: cma.containsMouse
                }
                Accessible.role: Accessible.Button
                Accessible.name: chip.modelData.name
            }
        }
    }

    // Line 4: progress, a problem, or the hint; Paste result / Set up.
    readonly property real lineY: 26 + 34 + chipsH + 4
    Text {
        id: phaseText
        visible: box.busy
        x: 2
        y: box.lineY
        height: 20
        verticalAlignment: Text.AlignVCenter
        text: (box.phase === "thinking" ? "Thinking… " : box.phase === "writing" ? "Writing… " : box.phase === "loading" ? "Loading the model… " : box.phase === "reading" ? "Reading the picture… " : "Connecting… ") + box.clock(box.elapsed)
        color: box.theme.secondary
        font.family: box.theme.fontFamily
        font.pointSize: box.theme.pt(11.5)
        font.weight: Font.DemiBold
    }
    Text {
        visible: box.busy
        x: phaseText.x + phaseText.implicitWidth + 8
        y: box.lineY
        width: box.width - x - 2
        height: 20
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideLeft
        text: box.preview !== "" ? box.preview : (box.busyModel !== "" ? box.busyModel : "")
        color: box.theme.secondary
        font.family: box.theme.fontFamily
        font.pointSize: box.theme.pt(11.5)
        font.italic: box.preview !== ""
    }
    Text {
        id: statusText
        visible: !box.busy
        x: 2
        y: box.lineY
        width: box.width - 4 - (actionButton.visible ? actionButton.width + 6 : 0)
        height: Math.max(20, implicitHeight)
        verticalAlignment: Text.AlignVCenter
        wrapMode: Text.Wrap
        maximumLineCount: 4
        elide: Text.ElideRight
        text: box.noModels ? "No AI model is set up yet."
              : box.status !== "" ? box.status
              : box.sourceMissing ? "The selected tile has no text. Select a text or picture tile."
              : "Result goes in a new tile at the top; Enter again retries."
        color: (box.status !== "" && box.statusIsError) || box.sourceMissing ? (box.theme.dark ? "#FF99A4" : "#C42B1C") : box.theme.secondary
        font.family: box.theme.fontFamily
        font.pointSize: box.theme.pt(11.5)
        MouseArea {
            id: statusMa
            anchors.fill: parent
            hoverEnabled: true
            enabled: statusText.truncated
        }
    }
    IconButton {
        id: actionButton
        theme: box.theme
        visible: !box.busy && (box.noModels || box.hasResult)
        glyph: box.noModels ? "settings" : "clipboard"
        title: box.noModels ? "Set up AI" : "Paste result"
        tip: box.noModels ? "Add a model in Settings" : "Paste the new tile into the app you were using"
        height: 24
        x: box.width - width
        y: box.lineY - 2
        onClicked: box.noModels ? box.setUpRequested() : box.pasteResult()
    }
    // A long message shows in full on hover.
    Rectangle {
        visible: statusMa.containsMouse && statusText.truncated
        x: 0
        y: box.lineY + 22
        z: 30
        width: box.width
        height: fullStatus.implicitHeight + 16
        radius: 6
        color: box.theme.dark ? "#2C2C2C" : "#F9F9F9"
        border.color: box.theme.dark ? Qt.rgba(1, 1, 1, 0.1) : Qt.rgba(0, 0, 0, 0.1)
        Text {
            id: fullStatus
            x: 8
            y: 8
            width: parent.width - 16
            wrapMode: Text.Wrap
            text: statusText.text
            color: statusText.color
            font.family: box.theme.fontFamily
            font.pointSize: box.theme.pt(11.5)
        }
    }
}
