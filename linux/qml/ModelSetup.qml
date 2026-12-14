// Adding or changing one AI model (Settings > AI > Add a model / Edit). The person pastes the server's address,
// SnipBoard finds out what's there (Ollama, LM Studio, vLLM, SGLang, llama.cpp or another OpenAI-compatible
// service) and lists its models, and the person picks one. Thinking (Off / On / Model default) belongs to the
// model: the foldout shows the switch that's sent to turn thinking off, the engine's own unless edited, with a
// hover hint offering the model family's own switch. Test sends a tiny request and says what happened.
import QtQuick
import QtQuick.Controls
import QtQuick.Window

Window {
    id: ms
    required property var ai
    required property var theme
    property var profile: ({})
    property bool isNew: true
    // Detection.
    property var models: []
    property string detectMessage: ""
    property bool detectOk: true
    property bool detecting: false
    property int detectRequest: 0
    property string detectedEngine: ""
    // Test.
    property bool testing: false
    property int testRequest: 0
    property string testMessage: ""
    property bool testOk: true
    property string saveError: ""
    property bool keyChanged: false
    property bool switchOpen: false
    property string hintText: ""
    property string hintSwitch: ""
    property string hintPrompt: ""
    readonly property var cfg: JSON.parse(ai.config || "{}")

    title: "SnipBoard Model Setup"
    flags: Qt.Dialog
    modality: Qt.ApplicationModal
    width: 600
    height: Math.min(780, Screen.desktopAvailableHeight - 80)
    minimumWidth: 480
    minimumHeight: 420
    color: theme.windowBg
    visible: false

    // Opens the window for a new model (p = null) or a saved one.
    function edit(p, noDetect) {
        isNew = !p
        profile = p ? JSON.parse(JSON.stringify(p)) : { id: "", name: "", endpoint: "", engine: "openai", model: "", thinking: "off",
                                                        offSwitch: ai.defaultSwitch("openai"), promptSwitch: "", firstReplySecs: 120,
                                                        quietSecs: 60, backup: true, hasKey: false }
        urlBox.text = p ? p.endpoint : ""
        keyBox.text = ""
        keyChanged = false
        modelBox.text = p ? p.model : ""
        nameBox.text = p && p.name !== p.model ? p.name : ""
        switchBox.text = profile.offSwitch
        promptBox.text = profile.promptSwitch || ""
        models = []
        detectMessage = ""
        detectOk = true
        detectedEngine = p ? p.engine : ""
        testMessage = ""
        saveError = ""
        switchOpen = false
        updateHint()
        flick.contentY = 0
        show()
        raise()
        requestActivate()
        if (p && !noDetect) detect()
        else urlBox.input.forceActiveFocus()
    }

    function engineTitle(e) {
        const x = (cfg.engines || []).find(en => en.id === e)
        return x ? x.title : e
    }

    // Screenshot mode: a saved model with its models found and the switch open, without asking any server.
    function showSample(p) {
        edit(p, true)
        models = ["gemma3:12b", "llama3.2:3b", "qwen3:8b", "qwen3:30b-a3b"]
        detectMessage = "Found Ollama 0.12.3 with 4 models."
        detectedEngine = p.engine
        switchOpen = true
        testOk = true
        testMessage = "It works. Ollama answered in 1.4 s with thinking off."
    }
    function grabPage(path) {
        page.grabToImage(function (r) { r.saveToFile(path); Qt.quit() })
    }

    function set(k, v) { const p = JSON.parse(JSON.stringify(profile)); p[k] = v; profile = p }

    function current() {
        const p = JSON.parse(JSON.stringify(profile))
        p.endpoint = urlBox.text.trim()
        p.model = modelBox.text.trim()
        p.name = nameBox.text.trim() || p.model
        p.offSwitch = switchBox.text
        p.promptSwitch = promptBox.text.trim()
        return p
    }

    function detect() {
        if (urlBox.text.trim() === "") { detectOk = false; detectMessage = "Type or paste the address of the AI server, or pick a preset."; return }
        detecting = true
        detectMessage = "Looking for an AI server at that address…"
        detectOk = true
        detectRequest = ai.detect(urlBox.text, keyChanged ? keyBox.text : "", profile.id || "")
    }

    function updateHint() {
        const h = ai.hint(modelBox.text.trim(), profile.engine || "")
        if (h === "") { hintText = ""; hintSwitch = ""; hintPrompt = ""; return }
        const o = JSON.parse(h)
        hintText = o.text
        hintSwitch = o.switch
        hintPrompt = o.prompt
    }

    function useHint() {
        if (hintSwitch !== "") switchBox.text = hintSwitch
        if (hintPrompt !== "") promptBox.text = hintPrompt
        switchOpen = true
        if (profile.thinking !== "off") set("thinking", "off")
    }

    function save() {
        saveError = ""
        if (!ai.validSwitch(switchBox.text)) { switchOpen = true; saveError = "The thinking off switch isn't valid JSON. Fix it, or press Reset."; return }
        const r = JSON.parse(ai.saveProfile(JSON.stringify(current()), keyBox.text, keyChanged))
        if (!r.ok && r.id === undefined) { saveError = r.error; return }
        if (!r.ok) { saveError = r.error; profile.id = r.id; isNew = false; return }
        close()
    }

    function test() {
        testing = true
        testOk = true
        testMessage = "Sending a tiny test request…"
        testRequest = ai.test(JSON.stringify(current()), keyBox.text, keyChanged)
    }

    onClosing: {
        if (testing) ai.cancel(testRequest)
        if (detecting) ai.cancel(detectRequest)
        testing = false
        detecting = false
    }

    Connections {
        target: ms.ai
        function onDetected(request, result) {
            if (request !== ms.detectRequest) return
            ms.detecting = false
            const d = JSON.parse(result)
            ms.detectOk = d.ok
            ms.detectMessage = d.message
            if (!d.ok) return
            ms.models = d.models
            // A new engine brings its own off switch (unless the person edited it).
            if (d.engine !== ms.profile.engine) {
                const wasDefault = switchBox.text.trim() === "" || switchBox.text === ms.ai.defaultSwitch(ms.profile.engine)
                ms.set("engine", d.engine)
                if (wasDefault) switchBox.text = d.offSwitch
            }
            ms.detectedEngine = d.engine
            if (modelBox.text === "" && d.models.length === 1) modelBox.text = d.models[0]
            ms.updateHint()
        }
        function onTested(request, ok, message) {
            if (request !== ms.testRequest) return
            ms.testing = false
            ms.testOk = ok
            ms.testMessage = message
        }
    }

    component Label: Text {
        color: ms.theme.text
        font.family: ms.theme.fontFamily
        font.pointSize: ms.theme.pt(14)
        wrapMode: Text.Wrap
    }
    component Detail: Text {
        color: ms.theme.secondary
        font.family: ms.theme.fontFamily
        font.pointSize: ms.theme.pt(12)
        wrapMode: Text.Wrap
        lineHeightMode: Text.FixedHeight
        lineHeight: 16
    }
    component Section: Text {
        color: ms.theme.text
        font.family: ms.theme.fontFamily
        font.pointSize: ms.theme.pt(14)
        font.weight: Font.DemiBold
        topPadding: 14
    }
    component Card: Rectangle {
        default property alias content: inner.data
        property real pad: 16
        width: col.width
        height: inner.childrenRect.height + 2 * pad
        radius: 4
        color: ms.theme.card
        border.color: ms.theme.cardStroke
        border.width: 1
        Item {
            id: inner
            x: parent.pad
            y: parent.pad
            width: parent.width - 2 * parent.pad
        }
    }

    Item {
        id: page
        anchors.fill: parent
        Keys.onEscapePressed: if (!menu.visible) ms.close()

        Flickable {
            id: flick
            x: 0
            y: 0
            width: parent.width
            height: parent.height - bottomBar.height
            contentWidth: width
            contentHeight: col.y + col.height + 24
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            ScrollBar.vertical: ScrollBar { policy: flick.contentHeight > flick.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }

            Text {
                x: 28
                y: 20
                text: ms.isNew ? "Add a model" : "Edit model"
                color: ms.theme.text
                font.family: ms.theme.fontFamily
                font.pointSize: ms.theme.pt(20)
                font.weight: Font.DemiBold
            }

            Column {
                id: col
                x: 28
                y: 64
                width: flick.width - 56
                spacing: 4

                Section { text: "Server"; topPadding: 0 }
                Card {
                    Column {
                        width: parent.width
                        spacing: 8
                        Label { width: parent.width; text: "Address" }
                        Item {
                            width: parent.width
                            height: 32
                            TextBox {
                                id: urlBox
                                theme: ms.theme
                                width: parent.width - presetButton.width - detectButton.width - 16
                                placeholder: "For example http://192.168.0.20:11434"
                                accessibleName: "Server address"
                                onAccepted: ms.detect()
                            }
                            StdButton {
                                id: presetButton
                                theme: ms.theme
                                dropdown: true
                                text: "Presets"
                                x: urlBox.width + 8
                                onClicked: {
                                    const p = presetButton.mapToItem(page, presetButton.width, presetButton.height)
                                    menu.show((ms.cfg.presets || []).map(pr => ({ title: pr.title, action: () => { urlBox.text = pr.url; ms.detect() } })), p.x, p.y, false)
                                }
                            }
                            StdButton {
                                id: detectButton
                                theme: ms.theme
                                text: ms.detecting ? "Looking…" : "Detect"
                                x: parent.width - width
                                onClicked: ms.detect()
                            }
                        }
                        Detail {
                            width: parent.width
                            visible: text !== ""
                            text: ms.detectMessage
                            color: ms.detectOk ? ms.theme.secondary : ms.theme.warning
                        }
                        Detail {
                            width: parent.width
                            visible: ms.detectMessage === ""
                            text: "On this computer, another computer on your network, or an online service. Ollama, LM Studio, vLLM, SGLang and llama.cpp are recognised; any OpenAI-compatible service works."
                        }
                        Item { width: 1; height: 4 }
                        Label { width: parent.width; text: "API key" }
                        Item {
                            width: parent.width
                            height: 32
                            TextBox {
                                id: keyBox
                                theme: ms.theme
                                secret: true
                                width: parent.width - (removeKeyButton.visible ? removeKeyButton.width + 8 : 0)
                                placeholder: ms.profile.hasKey && !ms.keyChanged ? "Saved in KDE Wallet" : "Only for online services"
                                accessibleName: "API key"
                                onEdited: ms.keyChanged = true
                            }
                            StdButton {
                                id: removeKeyButton
                                theme: ms.theme
                                visible: ms.profile.hasKey === true && !(ms.keyChanged && keyBox.text === "")
                                text: "Remove key"
                                x: parent.width - width
                                onClicked: { keyBox.text = ""; ms.keyChanged = true }
                            }
                        }
                        Detail {
                            width: parent.width
                            text: ms.keyChanged && keyBox.text === "" && ms.profile.hasKey ? "The saved key will be removed when you save."
                                  : "Kept in KDE Wallet, never in a file. Local servers usually don't need one."
                        }
                    }
                }

                Section { text: "Model" }
                Card {
                    Column {
                        width: parent.width
                        spacing: 8
                        Label { width: parent.width; text: "Model" }
                        TextBox {
                            id: modelBox
                            theme: ms.theme
                            width: parent.width
                            placeholder: ms.models.length ? "Pick one below, or type to filter" : "The model's name, for example qwen3:8b"
                            accessibleName: "Model"
                            onTextChanged: ms.updateHint()
                        }
                        // The server's models, filtered by what's typed.
                        Rectangle {
                            id: modelList
                            readonly property var shown: ms.models.filter(m => modelBox.text === "" || m === modelBox.text || m.toLowerCase().indexOf(modelBox.text.toLowerCase()) >= 0)
                            visible: ms.models.length > 0 && !(shown.length === 1 && shown[0] === modelBox.text)
                            width: parent.width
                            height: visible ? Math.min(5, Math.max(1, shown.length)) * 30 + 6 : 0
                            radius: 4
                            color: ms.theme.controlFill
                            border.color: ms.theme.controlStroke
                            ListView {
                                x: 3
                                y: 3
                                width: parent.width - 6
                                height: parent.height - 6
                                clip: true
                                model: modelList.shown
                                boundsBehavior: Flickable.StopAtBounds
                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                                delegate: Rectangle {
                                    required property string modelData
                                    width: ListView.view.width
                                    height: 30
                                    radius: 3
                                    color: mma.containsMouse ? ms.theme.subtleHover : "transparent"
                                    Text {
                                        x: 8
                                        width: parent.width - 16
                                        height: 30
                                        verticalAlignment: Text.AlignVCenter
                                        elide: Text.ElideRight
                                        text: parent.modelData
                                        color: ms.theme.text
                                        font.family: ms.theme.fontFamily
                                        font.pointSize: ms.theme.pt(13.5)
                                    }
                                    MouseArea {
                                        id: mma
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        onClicked: modelBox.text = parent.modelData
                                    }
                                }
                            }
                            Text {
                                visible: modelList.shown.length === 0
                                x: 10
                                height: 36
                                verticalAlignment: Text.AlignVCenter
                                text: "No model's name contains “" + modelBox.text + "”."
                                color: ms.theme.secondary
                                font.family: ms.theme.fontFamily
                                font.pointSize: ms.theme.pt(12)
                            }
                        }
                        Item { width: 1; height: 4 }
                        Label { width: parent.width; text: "Name in the model picker" }
                        TextBox {
                            id: nameBox
                            theme: ms.theme
                            width: parent.width
                            placeholder: modelBox.text || "The model's name"
                            accessibleName: "Name in the model picker"
                        }
                    }
                }

                Section { text: "Thinking" }
                Card {
                    Column {
                        width: parent.width
                        spacing: 8
                        // Off / On / Model default.
                        Row {
                            id: thinkingRow
                            spacing: 0
                            Repeater {
                                model: [{ id: "off", title: "Off" }, { id: "on", title: "On" }, { id: "default", title: "Model default" }]
                                Rectangle {
                                    required property var modelData
                                    required property int index
                                    readonly property bool sel: ms.profile.thinking === modelData.id
                                    width: index === 2 ? 132 : 72
                                    height: 32
                                    radius: 4
                                    color: sel ? ms.theme.accent : (tma.containsMouse ? ms.theme.controlFillHover : ms.theme.controlFill)
                                    border.color: sel ? ms.theme.accent : ms.theme.controlStroke
                                    Text {
                                        anchors.centerIn: parent
                                        text: parent.modelData.title
                                        color: parent.sel ? (ms.theme.dark ? "black" : "white") : ms.theme.text
                                        font.family: ms.theme.fontFamily
                                        font.pointSize: ms.theme.pt(13.5)
                                    }
                                    MouseArea {
                                        id: tma
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        onClicked: ms.set("thinking", parent.modelData.id)
                                    }
                                    Accessible.role: Accessible.RadioButton
                                    Accessible.name: "Thinking " + modelData.title
                                    Accessible.checked: sel
                                }
                            }
                        }
                        Detail {
                            width: parent.width
                            text: ms.profile.thinking === "off" ? "Off asks the server to skip thinking, so answers come much sooner. It sends the switch below with each request."
                                  : ms.profile.thinking === "on" ? "On asks the model to think first: slower, sometimes better for hard requests."
                                  : "Sends nothing about thinking: the model does what it was set up to do."
                        }
                        // The foldout: the switch that's sent.
                        Item {
                            width: parent.width
                            height: 30
                            Rectangle {
                                anchors.fill: parent
                                radius: 4
                                color: foldMa.containsMouse ? ms.theme.subtleHover : "transparent"
                            }
                            Glyph {
                                name: "chevronDown"
                                size: 12
                                x: 6
                                y: 9
                                rotation: ms.switchOpen ? 0 : -90
                                color: ms.theme.text
                            }
                            Text {
                                x: 24
                                height: 30
                                verticalAlignment: Text.AlignVCenter
                                text: "Thinking off switch" + (ms.detectedEngine !== "" ? " (" + ms.engineTitle(ms.profile.engine) + ")" : "")
                                color: ms.theme.text
                                font.family: ms.theme.fontFamily
                                font.pointSize: ms.theme.pt(13.5)
                            }
                            MouseArea {
                                id: foldMa
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: ms.switchOpen = !ms.switchOpen
                            }
                            // The model family's own switch, offered on hover.
                            Item {
                                id: hintIcon
                                visible: ms.hintText !== ""
                                width: 30
                                height: 30
                                x: parent.width - 30
                                Glyph { name: "help"; size: 16; x: 7; y: 7; color: ms.theme.accent }
                                HoverHandler { id: hintHover }
                                TapHandler { onTapped: ms.useHint() }
                                Accessible.role: Accessible.Button
                                Accessible.name: "Model family's switch: " + ms.hintText
                            }
                        }
                        Column {
                            visible: ms.switchOpen
                            width: parent.width
                            spacing: 6
                            Detail { width: parent.width; text: "Added to each request when Thinking is Off (JSON). On flips it. Changes apply to this model only." }
                            TextBox {
                                id: switchBox
                                theme: ms.theme
                                width: parent.width
                                lines: 4
                                monospace: true
                                accessibleName: "Thinking off switch"
                            }
                            Item {
                                width: parent.width
                                height: 32
                                Detail {
                                    width: parent.width - resetButton.width - 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: ms.ai.validSwitch(switchBox.text) ? "" : "This isn't valid JSON: it should look like {\"think\": false}."
                                    color: ms.theme.warning
                                }
                                StdButton {
                                    id: resetButton
                                    theme: ms.theme
                                    text: "Reset"
                                    x: parent.width - width
                                    onClicked: { switchBox.text = ms.ai.defaultSwitch(ms.profile.engine); promptBox.text = "" }
                                }
                            }
                            Label { width: parent.width; text: "Also add to the message" }
                            TextBox {
                                id: promptBox
                                theme: ms.theme
                                width: parent.width
                                placeholder: "Nothing (some models read a switch like /no_think)"
                                accessibleName: "Also add to the message"
                            }
                        }
                    }
                }

                Section { text: "Waiting" }
                Card {
                    pad: 0
                    Column {
                        width: parent.width
                        Repeater {
                            model: [
                                { key: "firstReplySecs", title: "Wait for the first reply", detail: "How long the model may take to start. Loading a model or reading a long text can take a while." },
                                { key: "quietSecs", title: "Stop if it goes quiet for", detail: "Once it has started, how long a pause is allowed. Thinking counts as progress." }
                            ]
                            Item {
                                required property var modelData
                                width: parent.width
                                height: Math.max(64, limitText.height + 26)
                                Column {
                                    id: limitText
                                    x: 16
                                    width: parent.width - 16 - limitButton.width - 32
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 2
                                    Label { width: parent.width; text: modelData.title }
                                    Detail { width: parent.width; text: modelData.detail }
                                }
                                StdButton {
                                    id: limitButton
                                    theme: ms.theme
                                    dropdown: true
                                    text: ms.ai.limitTitle(ms.profile[modelData.key] || 0)
                                    x: parent.width - 16 - width
                                    anchors.verticalCenter: parent.verticalCenter
                                    onClicked: {
                                        const k = modelData.key
                                        const p = limitButton.mapToItem(page, limitButton.width, limitButton.height)
                                        menu.show((ms.cfg.limits || []).map(l => ({ title: l.title, selected: ms.profile[k] === l.secs, action: () => ms.set(k, l.secs) })), p.x, p.y, false)
                                    }
                                }
                                Rectangle { width: parent.width; height: 1; y: parent.height - 1; color: ms.theme.cardStroke }
                            }
                        }
                        Item {
                            width: parent.width
                            height: Math.max(64, backupText.height + 26)
                            Column {
                                id: backupText
                                x: 16
                                width: parent.width - 16 - 92 - 48
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 2
                                Label { width: parent.width; text: "Use as a backup" }
                                Detail { width: parent.width; text: "When the model picked in the clipboard can't be reached, the backups are tried in the order of the list." }
                            }
                            Toggle {
                                theme: ms.theme
                                x: parent.width - 48 - 92
                                anchors.verticalCenter: parent.verticalCenter
                                checked: ms.profile.backup === true
                                onToggled: function (on) { ms.set("backup", on); checked = Qt.binding(() => ms.profile.backup === true) }
                            }
                        }
                    }
                }
            }
        }

        // Test, Cancel and Save, always visible.
        Rectangle {
            id: bottomBar
            y: parent.height - height
            width: parent.width
            height: Math.max(64, testText.implicitHeight + 32)
            color: ms.theme.windowBg
            Rectangle { width: parent.width; height: 1; color: ms.theme.cardStroke }
            StdButton {
                id: testButton
                theme: ms.theme
                x: 28
                y: 16
                text: ms.testing ? "Testing…" : "Test"
                onClicked: ms.testing ? null : ms.test()
            }
            Text {
                id: testText
                x: testButton.x + testButton.width + 12
                width: cancelButton.x - x - 12
                y: 16
                height: Math.max(32, implicitHeight)
                verticalAlignment: Text.AlignVCenter
                text: ms.saveError !== "" ? ms.saveError : ms.testMessage
                color: ms.saveError !== "" || !ms.testOk ? ms.theme.warning : ms.theme.secondary
                wrapMode: Text.Wrap
                font.family: ms.theme.fontFamily
                font.pointSize: ms.theme.pt(12)
            }
            StdButton {
                id: cancelButton
                theme: ms.theme
                x: saveButton.x - width - 8
                y: 16
                text: "Cancel"
                onClicked: ms.close()
            }
            FluentButton {
                id: saveButton
                theme: ms.theme
                style: "accent"
                title: "Save"
                x: parent.width - 28 - width
                y: 16
                width: 86
                onClicked: ms.save()
            }
        }

        // The hover hint: the model family's own switch.
        Rectangle {
            visible: hintHover.hovered && ms.hintText !== ""
            readonly property point at: hintIcon.mapToItem(page, 0, 0)
            width: Math.min(340, page.width - 40)
            height: hintBody.implicitHeight + 20
            x: Math.max(12, at.x + hintIcon.width - width)
            y: at.y + hintIcon.height + 6 + height > page.height ? at.y - height - 6 : at.y + hintIcon.height + 6
            z: 20
            radius: 6
            color: ms.theme.dark ? "#2C2C2C" : "#F9F9F9"
            border.color: ms.theme.dark ? Qt.rgba(1, 1, 1, 0.1) : Qt.rgba(0, 0, 0, 0.1)
            Text {
                id: hintBody
                x: 10
                y: 10
                width: parent.width - 20
                wrapMode: Text.Wrap
                text: ms.hintText + (ms.hintSwitch !== "" || ms.hintPrompt !== "" ? " Click the ? to use it." : "")
                color: ms.theme.text
                font.family: ms.theme.fontFamily
                font.pointSize: ms.theme.pt(12)
            }
        }

        FluentMenu {
            id: menu
            theme: ms.theme
            parent: page
        }
    }
}
