// Settings (Mac: SettingsView, the Settings page of the main window): a page of the Snipper Interface with the
// Mac's back arrow, the same cards and wording, and only the settings that exist on Linux so far. Opened from the
// Snipper Interface's ··· menu, the tray icon, the clipboard's ··· menu ("Clipboard Settings") or `snipboard --settings`.
import QtQuick
import QtQuick.Controls
import QtQuick.Window

FocusScope {
    id: sw
    // The Snipper Interface window the page is in.
    required property var host
    required property var backend
    property var snipper: null
    // The AI models and saved actions (Ai.config).
    property var ai: null
    readonly property var acfg: ai ? JSON.parse(ai.config || "{}") : ({})
    // The snipping settings (Snipper.config).
    readonly property var scfg: snipper ? JSON.parse(snipper.config) : ({})
    function setOption(name, value) { if (snipper) snipper.setOption(name, JSON.stringify(value)) }
    property string fontFamily: Application.font.family
    readonly property bool shot: backend.screenshot !== ""
    signal backRequested()

    property var cfg: ({})
    function reload() {
        cfg = JSON.parse(backend.settingsJson())
        if (snipper) snipper.refresh()
    }

    // Shows the page from the top, or with "clipboard", "textExtractor" or "ai" that section at the top.
    function open(section) {
        reload()
        loginError = ""
        Qt.callLater(function () {
            const head = section === "clipboard" ? clipboardHeader : section === "textExtractor" ? textExtractorHeader
                       : section === "ai" ? aiHeader : null
            sw.scrollTo(head)
        })
    }
    // Puts a section's header at the top (its position in the page, not in its column).
    function scrollTo(head) {
        flick.contentY = head ? Math.max(0, Math.min(head.mapToItem(content, 0, 0).y - 20, flick.contentHeight - flick.height)) : 0
    }

    // The page's height down to the Shortcuts heading: every snipping setting shows, and the heading's gap becomes the
    // bottom margin (Mac: heightThroughSnipping).
    function heightThroughSnipping() {
        rows.forceLayout()
        return rows.y + shortcutsHeader.y + shortcutsHeader.gap
    }

    // Leaving the page or the window stops recording a shortcut.
    function closing() {
        if (recording) stopRecording()
        menu.close()
    }
    onVisibleChanged: if (!visible) closing()
    Connections {
        target: sw.host
        function onActiveChanged() {
            if (sw.host.active) { if (sw.visible) sw.reload() }
            else if (sw.recording) sw.stopRecording()
        }
    }

    // Windows 11 Settings colours, as the Mac app uses them (Fluent.swift). Like the rest of the Snipper Interface,
    // the page stays light whatever the theme (the theme is for the clipboard panel).
    QtObject {
        id: pageTheme
        readonly property bool dark: false
        readonly property color windowBg: "#F3F3F3"
        readonly property color card: "#FBFBFB"
        readonly property color cardStroke: "#E5E5E5"
        readonly property color text: "#1A1A1A"
        readonly property color secondary: "#5D5D5D"
        readonly property color disabled: "#A0A0A0"
        readonly property color accent: "#0067BF"
        readonly property color accentHover: "#1975C8"
        readonly property color hyperlink: "#003E92"
        readonly property color warning: "#C42B1C"
        readonly property color controlFill: "#FBFBFB"
        readonly property color controlFillHover: "#F6F6F6"
        readonly property color controlFillPressed: "#F5F5F5"
        readonly property color controlStroke: "#E5E5E5"
        readonly property color controlStrokeBottom: "#CCCCCC"
        readonly property color subtleHover: Qt.rgba(0, 0, 0, 0.037)
        readonly property color subtlePressed: Qt.rgba(0, 0, 0, 0.024)
        readonly property color toggleOffStroke: "#8A8A8A"
        readonly property color toggleOffKnob: "#5D5D5D"
        readonly property color toggleOnKnob: "#FFFFFF"
        // For the shared menu.
        readonly property color hover: Qt.rgba(0, 0, 0, 0.045)
        readonly property color pressed: Qt.rgba(0, 0, 0, 0.03)
        // For the shared confirmation box (the built-in model's Delete file).
        readonly property color fieldFill: controlFill
        readonly property color tileStroke: controlStroke
        readonly property color focus: text
        readonly property string fontFamily: sw.fontFamily
        function pt(px) { return px * 0.75 }
    }

    property string loginError: ""
    property bool recording: false
    property string recordingId: ""          // "snip", "textExtractor" or "clipboard", + "2" for a second shortcut
    property string shortcutMessage: ""
    property string shortcutMessageId: ""
    property bool shortcutMessageIsWarning: false

    function tilesTitle(n) { return n === 0 ? "Automatic" : n + " items" }
    function themeTitle(t) { return t === "light" ? "Light" : t === "dark" ? "Dark" : "Use system setting" }

    function showMenu(button, items) {
        const p = button.mapToItem(page, button.width, button.height)
        menu.show(items, p.x, p.y, false)
    }

    property var recordButton: null
    function startRecording(id, button) {
        recording = true
        recordingId = id
        recordButton = button
        shortcutMessage = ""
        recorder.forceActiveFocus()
        // While this has the keyboard, shortcuts other apps hold arrive here too (Meta+V is KDE's until it's taken over).
        if (snipper) snipper.grabKeyboard(host.title)
    }
    function stopRecording() {
        recording = false
        if (snipper) snipper.releaseKeyboard(host.title)
        if (recordButton) recordButton.forceActiveFocus()
        else page.forceActiveFocus()
    }
    // "Change", or "Fix…" when the shortcut isn't working because KDE has it.
    function changeShortcut(id, button, problem) {
        if (recording && recordingId === id) { stopRecording(); return }
        if (problem) {
            const r = JSON.parse(backend.shortcutHolder(id))
            if (r.status === "kde") { askToTake(id, button, r, true); return }
            // Whoever had it has let go since.
            if (r.status === "free" && showResult(id, JSON.parse(backend.takeShortcut(id, r.shortcut)))) return
        }
        startRecording(id, button)
    }
    // A shortcut that belongs to KDE: only taken over after a yes.
    function askToTake(id, button, r, orChange) {
        takeDialog.forId = id
        takeDialog.button = button
        takeDialog.shortcut = r.shortcut
        takeDialog.orChange = orChange
        takeDialog.title = "Use " + r.display + " for SnipBoard?"
        takeDialog.message = "It belongs to " + r.owner + " now, which will no longer open with it. If you choose another shortcut here later, you can give it back."
        takeDialog.open()
    }
    function showResult(id, r) {
        shortcutMessageId = id
        shortcutMessage = r.message || ""
        shortcutMessageIsWarning = r.status === "taken"
        reload()
        if (r.giveBack) {
            backDialog.shortcut = r.giveBack.shortcut
            backDialog.title = "Give " + r.giveBack.display + " back to KDE?"
            backDialog.message = "SnipBoard doesn't use it any more. It belonged to " + r.giveBack.owner + "."
            backDialog.open()
        }
        return r.status === "done"
    }
    function removeShortcut(id) {
        if (recording) stopRecording()
        shortcutMessage = ""
        backend.removeShortcut(id)
        reload()
    }
    function shortcutDetail(id, problem) {
        if (shortcutMessage !== "" && shortcutMessageId === id) return shortcutMessage
        // Waiting for keys: say so, since nothing happens until some are pressed.
        if (recording && recordingId === id) return "Press the new keys together now. Esc cancels."
        return problem || ""
    }
    function shortcutDetailColor(id) {
        if (shortcutMessage !== "" && shortcutMessageId === id) return shortcutMessageIsWarning ? pageTheme.warning : pageTheme.secondary
        return recording && recordingId === id ? pageTheme.secondary : pageTheme.warning
    }
    // Options under a card, shown or hidden with its arrow (Mac: the folder starts open, the border options closed).
    property bool folderExpanded: true
    property bool borderExpanded: false
    readonly property var borderColors: ["#000000", "#FFFFFF", "#8A8A8A", "#E81123", "#FFB900", "#107C10", "#0078D4", "#881798"]

    Item {
        id: page
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: if (!sw.recording && !menu.visible) sw.backRequested()
        Rectangle { anchors.fill: parent; color: pageTheme.windowBg }

        // Captures the new shortcut while "Change" is recording.
        Item {
            id: recorder
            Keys.onPressed: function (e) {
                e.accepted = true
                if (e.key === Qt.Key_Escape) { sw.stopRecording(); return }
                const r = JSON.parse(sw.backend.recordShortcut(sw.recordingId, e.key, e.modifiers))
                if (r.status === "waiting") return
                if (r.status === "rejected") {
                    sw.shortcutMessageId = sw.recordingId
                    sw.shortcutMessage = r.message
                    sw.shortcutMessageIsWarning = false
                    return
                }
                sw.stopRecording()
                if (r.status === "kde") sw.askToTake(sw.recordingId, sw.recordButton, r, false)
                else sw.showResult(sw.recordingId, r)
            }
        }

        Flickable {
            id: flick
            anchors.fill: parent
            contentWidth: width
            contentHeight: content.height + 40
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            ScrollBar.vertical: ScrollBar { policy: flick.contentHeight > flick.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }

            Item {
                id: content
                // Cards keep a 56 px margin on both sides, up to 1000 wide (Mac: SettingsView.layoutRows).
                readonly property real cardW: Math.min(1000, Math.max(200, flick.width - 112))
                readonly property real x0: Math.max(56, Math.round((flick.width - cardW) / 2))
                width: flick.width
                height: rows.y + rows.height

                // Back (Mac: SettingsView.backButton).
                FluentButton {
                    theme: pageTheme
                    glyph: "back"
                    tip: "Back"
                    x: 4
                    y: 18
                    width: 40
                    height: 40
                    onClicked: sw.backRequested()
                }
                Text {
                    x: content.x0
                    y: 24
                    text: "Settings"
                    color: pageTheme.text
                    font.family: pageTheme.fontFamily
                    font.pointSize: pageTheme.pt(20)
                    font.weight: Font.DemiBold
                }

                Column {
                    id: rows
                    x: content.x0
                    y: 76
                    width: content.cardW

                    // ---- Snipping ----
                    SettingsHeader { theme: pageTheme; width: rows.width; text: "Snipping"; first: true }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        hasToggle: true
                        title: "Automatically copy changes"
                        detail: "Edits to your screenshot are automatically copied to your clipboard"
                        Toggle {
                            theme: pageTheme
                            x: parent.width - 48 - 92
                            y: Math.round(parent.height / 2 - 16)
                            checked: sw.scfg.autoCopy === true
                            onToggled: function (on) { sw.setOption("autoCopy", on); checked = Qt.binding(() => sw.scfg.autoCopy === true) }
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        hasToggle: true
                        title: "Automatically save original screenshots"
                        expandable: true
                        expanded: sw.folderExpanded
                        onExpandClicked: sw.folderExpanded = !sw.folderExpanded
                        Toggle {
                            theme: pageTheme
                            x: parent.width - 48 - 92
                            y: Math.round(parent.height / 2 - 16)
                            checked: sw.scfg.autoSave === true
                            onToggled: function (on) { sw.setOption("autoSave", on); checked = Qt.binding(() => sw.scfg.autoSave === true) }
                        }
                    }
                    // "Screenshots are saved to <folder> Change   [Open folder]"
                    Item {
                        visible: sw.folderExpanded
                        width: rows.width
                        height: visible ? 84 : 0
                        Rectangle {
                            y: -5
                            width: parent.width
                            height: 85
                            radius: 4
                            color: pageTheme.card
                            border.color: pageTheme.cardStroke
                            border.width: 1
                        }
                        Text {
                            x: 32
                            y: 14
                            text: "Screenshots are saved to"
                            color: pageTheme.text
                            font.family: pageTheme.fontFamily
                            font.pointSize: pageTheme.pt(14)
                        }
                        Row {
                            x: 32
                            y: 40
                            spacing: 4
                            Text {
                                width: Math.min(implicitWidth, Math.max(60, openFolderButton.x - 32 - 70))
                                elide: Text.ElideLeft
                                text: sw.scfg.folder || ""
                                color: pageTheme.secondary
                                font.family: pageTheme.fontFamily
                                font.pointSize: pageTheme.pt(12)
                            }
                            Text {
                                text: "Change"
                                color: pageTheme.hyperlink
                                font.family: pageTheme.fontFamily
                                font.pointSize: pageTheme.pt(12)
                                font.underline: true
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        sw.folderRequest = sw.ai.pickFolder("Choose where screenshots are saved", sw.scfg.folderUrl || "")
                                    }
                                }
                            }
                        }
                        StdButton {
                            id: openFolderButton
                            theme: pageTheme
                            text: "Open folder"
                            x: parent.width - 127 - 46
                            y: Math.round(parent.height / 2 - 18)
                            onClicked: if (sw.snipper) sw.snipper.openFolder()
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        hasToggle: true
                        title: "Ask to save edited screenshots"
                        Toggle {
                            theme: pageTheme
                            x: parent.width - 48 - 92
                            y: Math.round(parent.height / 2 - 16)
                            checked: sw.scfg.askToSave === true
                            onToggled: function (on) { sw.setOption("askToSave", on); checked = Qt.binding(() => sw.scfg.askToSave === true) }
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        hasToggle: true
                        title: "Multiple windows"
                        detail: "Open new screenshots in different windows"
                        Toggle {
                            theme: pageTheme
                            x: parent.width - 48 - 92
                            y: Math.round(parent.height / 2 - 16)
                            checked: sw.scfg.multipleWindows === true
                            onToggled: function (on) { sw.setOption("multipleWindows", on); checked = Qt.binding(() => sw.scfg.multipleWindows === true) }
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        hasToggle: true
                        title: "Add border to each screenshot"
                        expandable: true
                        expanded: sw.borderExpanded
                        onExpandClicked: sw.borderExpanded = !sw.borderExpanded
                        Toggle {
                            theme: pageTheme
                            x: parent.width - 48 - 92
                            y: Math.round(parent.height / 2 - 16)
                            checked: sw.scfg.addBorder === true
                            onToggled: function (on) { sw.setOption("addBorder", on); checked = Qt.binding(() => sw.scfg.addBorder === true) }
                        }
                    }
                    // Border colour and thickness, under "Add border to each screenshot".
                    Item {
                        visible: sw.borderExpanded
                        width: rows.width
                        height: visible ? 96 : 0
                        Rectangle {
                            y: -5
                            width: parent.width
                            height: 97
                            radius: 4
                            color: pageTheme.card
                            border.color: pageTheme.cardStroke
                            border.width: 1
                        }
                        Text {
                            x: 32
                            y: 14
                            text: "Color"
                            color: pageTheme.text
                            font.family: pageTheme.fontFamily
                            font.pointSize: pageTheme.pt(14)
                        }
                        Repeater {
                            model: sw.borderColors
                            Item {
                                id: bc
                                required property var modelData
                                required property int index
                                x: 120 + index * 30
                                y: 10
                                width: 22
                                height: 22
                                Rectangle {
                                    visible: (sw.scfg.borderColor || "").toUpperCase() === bc.modelData
                                    anchors.fill: parent
                                    anchors.margins: -3
                                    radius: width / 2
                                    color: "transparent"
                                    border.color: pageTheme.accent
                                    border.width: 2
                                }
                                Rectangle {
                                    anchors.fill: parent
                                    radius: 11
                                    color: bc.modelData
                                    border.color: Qt.rgba(0, 0, 0, 0.2)
                                    border.width: 1
                                }
                                MouseArea { anchors.fill: parent; onClicked: sw.setOption("borderColor", bc.modelData) }
                            }
                        }
                        Text {
                            x: 32
                            y: 54
                            text: "Thickness"
                            color: pageTheme.text
                            font.family: pageTheme.fontFamily
                            font.pointSize: pageTheme.pt(14)
                        }
                        Repeater {
                            model: [1, 2, 4, 8]
                            Rectangle {
                                id: bt
                                required property var modelData
                                required property int index
                                readonly property bool on: sw.scfg.borderThickness === modelData
                                x: 120 + index * 56
                                y: 48
                                width: 48
                                height: 28
                                radius: 4
                                color: on ? pageTheme.controlFillPressed : (btma.containsMouse ? pageTheme.controlFillHover : pageTheme.controlFill)
                                border.color: on ? pageTheme.accent : pageTheme.controlStroke
                                border.width: on ? 1.5 : 1
                                Text {
                                    anchors.centerIn: parent
                                    text: bt.modelData + " px"
                                    color: pageTheme.text
                                    font.family: pageTheme.fontFamily
                                    font.pointSize: pageTheme.pt(12)
                                }
                                MouseArea { id: btma; anchors.fill: parent; hoverEnabled: true; onClicked: sw.setOption("borderThickness", bt.modelData) }
                            }
                        }
                    }

                    // ---- Shortcuts ----
                    SettingsHeader { id: shortcutsHeader; theme: pageTheme; width: rows.width; text: "Shortcuts" }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        hasToggle: true
                        title: "Open SnipBoard when you sign in"
                        detail: sw.loginError !== "" ? sw.loginError : "Shortcuts work right after you sign in, without opening SnipBoard first."
                        detailColor: sw.loginError !== "" ? pageTheme.warning : pageTheme.secondary
                        Toggle {
                            theme: pageTheme
                            x: parent.width - 48 - 92
                            y: Math.round(parent.height / 2 - 16)
                            checked: sw.cfg.openAtLogin === true
                            onToggled: function (on) {
                                sw.loginError = sw.backend.setOpenAtLogin(on)
                                sw.reload()
                                checked = Qt.binding(() => sw.cfg.openAtLogin === true)
                            }
                        }
                    }
                    ShortcutCard {
                        theme: pageTheme
                        settings: sw
                        width: rows.width
                        shortcutId: "snip"
                        title: "Open the snipping toolbar"
                        keys: sw.scfg.snipShortcut || ""
                        problem: sw.scfg.snipShortcutProblem || ""
                        secondKeys: sw.scfg.snipShortcut2 || ""
                        secondProblem: sw.scfg.snipShortcut2Problem || ""
                    }
                    ShortcutCard {
                        theme: pageTheme
                        settings: sw
                        width: rows.width
                        shortcutId: "textExtractor"
                        title: "Open Text Extractor"
                        keys: sw.scfg.textExtractorShortcut || ""
                        problem: sw.scfg.textExtractorShortcutProblem || ""
                        secondKeys: sw.scfg.textExtractorShortcut2 || ""
                        secondProblem: sw.scfg.textExtractorShortcut2Problem || ""
                    }
                    ShortcutCard {
                        theme: pageTheme
                        settings: sw
                        width: rows.width
                        shortcutId: "clipboard"
                        title: "Open clipboard history"
                        keys: sw.cfg.shortcut || ""
                        problem: sw.cfg.shortcutProblem || ""
                        secondKeys: sw.cfg.shortcut2 || ""
                        secondProblem: sw.cfg.shortcut2Problem || ""
                    }
                    // ---- Clipboard history ----
                    SettingsHeader { id: clipboardHeader; theme: pageTheme; width: rows.width; text: "Clipboard history" }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        hasToggle: true
                        title: "Clipboard history"
                        detail: "Keeps what you copy so you can paste it again (" + (sw.cfg.shortcut || "") + "). History stays on this computer and is never sent anywhere. Turning this off stops recording but keeps saved items."
                        Toggle {
                            theme: pageTheme
                            x: parent.width - 48 - 92
                            y: Math.round(parent.height / 2 - 16)
                            checked: sw.backend.clipboardEnabled
                            onToggled: function (on) {
                                sw.backend.setHistoryOn(on)
                                checked = Qt.binding(() => sw.backend.clipboardEnabled)
                            }
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        trailingWidth: Math.max(60, tilesButton.implicitWidth + 8)
                        title: "Items shown when opened"
                        detail: "Automatic shows " + (sw.cfg.automaticTiles || 5) + ". If you stretch the panel, it keeps that size for 2 hours. A number always opens at that size."
                        StdButton {
                            id: tilesButton
                            theme: pageTheme
                            dropdown: true
                            text: sw.tilesTitle(sw.cfg.tilesShown || 0)
                            x: parent.width - 16 - width
                            y: Math.round(parent.height / 2 - 16)
                            onClicked: sw.showMenu(tilesButton, (sw.cfg.tileChoices || []).map(n => ({
                                title: sw.tilesTitle(n), selected: sw.cfg.tilesShown === n,
                                action: () => { sw.backend.setTilesShown(n); sw.reload() }
                            })))
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        hasToggle: true
                        title: "AI button"
                        detail: "Shows the AI button in the clipboard: describe a change to a tile's words or how they look, or ask about a picture, and the result is a new tile. Models are set up under AI below; they can run on this computer, another computer or an online service."
                        Toggle {
                            theme: pageTheme
                            x: parent.width - 48 - 92
                            y: Math.round(parent.height / 2 - 16)
                            checked: sw.acfg.showButton === true
                            onToggled: function (on) { if (sw.ai) sw.ai.setShowButton(on); checked = Qt.binding(() => sw.acfg.showButton === true) }
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        hasToggle: true
                        title: "Ask before clearing all history"
                        detail: "Clear Entire History removes pinned items too."
                        Toggle {
                            theme: pageTheme
                            x: parent.width - 48 - 92
                            y: Math.round(parent.height / 2 - 16)
                            checked: sw.cfg.confirmClear === true
                            onToggled: function (on) {
                                sw.backend.setConfirmClear(on)
                                sw.reload()
                                checked = Qt.binding(() => sw.cfg.confirmClear === true)
                            }
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        trailingWidth: Math.max(60, appsButton.implicitWidth + 8)
                        title: "Apps not recorded"
                        detail: "Copies made in these apps never enter the history."
                        StdButton {
                            id: appsButton
                            theme: pageTheme
                            dropdown: true
                            readonly property int n: (sw.cfg.excluded || []).length
                            text: n === 0 ? "None" : n + (n === 1 ? " app" : " apps")
                            x: parent.width - 16 - width
                            y: Math.round(parent.height / 2 - 16)
                            onClicked: {
                                let items = (sw.cfg.excluded || []).map(a => ({
                                    glyph: "close", title: "Remove " + a.name,
                                    action: () => { sw.backend.includeApp(a.id); sw.reload() }
                                }))
                                if (items.length) items.push({ separator: true })
                                items.push({ glyph: "add", title: "Add App…", action: () => sw.showAddApp(appsButton) })
                                sw.showMenu(appsButton, items)
                            }
                        }
                    }

                    // ---- AI (PowerToys Advanced Paste: model providers and custom actions) ----
                    SettingsHeader { id: aiHeader; theme: pageTheme; width: rows.width; text: "AI" }
                    Repeater {
                        model: sw.acfg.profiles || []
                        SettingsCard {
                            id: modelCard
                            required property var modelData
                            required property int index
                            theme: pageTheme
                            width: rows.width
                            trailingWidth: 140
                            title: modelData.name
                            detail: modelData.summary + (modelData.main ? " · Main model" : modelData.backup ? " · Backup" : "")
                                    + "\n" + modelData.where
                            Glyph {
                                visible: modelCard.modelData.main
                                name: "star"
                                size: 14
                                color: pageTheme.accent
                                x: parent.width - 16 - 86 - 8 - 36 - 22
                                y: Math.round(parent.height / 2 - 7)
                            }
                            StdButton {
                                id: modelEdit
                                theme: pageTheme
                                text: "Edit"
                                width: 86
                                x: parent.width - 16 - 36 - 8 - 86
                                y: Math.round(parent.height / 2 - 16)
                                onClicked: modelCard.modelData.engine === "builtin" ? builtinSetup.edit(modelCard.modelData) : modelSetup.edit(modelCard.modelData)
                            }
                            StdButton {
                                id: modelMore
                                theme: pageTheme
                                text: "···"
                                width: 36
                                x: parent.width - 16 - 36
                                y: Math.round(parent.height / 2 - 16)
                                Accessible.name: "More for " + modelCard.modelData.name
                                onClicked: {
                                    const id = modelCard.modelData.id
                                    const n = (sw.acfg.profiles || []).length
                                    const items = []
                                    if (modelCard.index > 0) items.push({ glyph: "star", title: "Make main model", action: () => sw.ai.moveProfile(id, -n) })
                                    if (modelCard.index > 0) items.push({ glyph: "arrowUp", title: "Move up", action: () => sw.ai.moveProfile(id, -1) })
                                    if (modelCard.index < n - 1) items.push({ glyph: "arrowDown", title: "Move down", action: () => sw.ai.moveProfile(id, 1) })
                                    if (items.length) items.push({ separator: true })
                                    items.push({ glyph: "trash", title: "Remove", action: () => sw.ai.removeProfile(id) })
                                    sw.showMenu(modelMore, items)
                                }
                            }
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        trailingWidth: 100
                        title: (sw.acfg.profiles || []).length ? "Add a model" : "Models"
                        detail: (sw.acfg.profiles || []).length
                                ? "The first model is the main one; the clipboard's AI box can pick any. Backups stand in when a model can't be reached."
                                : "Add a model on this computer (Ollama, LM Studio), on another computer on your network, or an online service."
                        StdButton {
                            id: addModelButton
                            theme: pageTheme
                            text: "Add"
                            width: 86
                            x: parent.width - 16 - 86
                            y: Math.round(parent.height / 2 - 16)
                            onClicked: modelSetup.edit(null)
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        trailingWidth: 100
                        title: "Built-in model"
                        detail: "A small model that runs on this computer, with no server to set up. It's downloaded once (about 1.3 GB) and uses about 2.5 GB of memory while in use."
                        StdButton {
                            theme: pageTheme
                            text: "Set up"
                            width: 86
                            x: parent.width - 16 - 86
                            y: Math.round(parent.height / 2 - 16)
                            onClicked: builtinSetup.edit(null)
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        trailingWidth: 100
                        title: "Picture server"
                        detail: sw.acfg.pictures ? "Makes new pictures in the AI box. " + sw.acfg.pictures.summary
                                : "Optional: makes new pictures when you ask the AI box for one, such as “add a picture of a lighthouse”."
                        StdButton {
                            theme: pageTheme
                            text: sw.acfg.pictures ? "Edit" : "Add"
                            width: 86
                            x: parent.width - 16 - 86
                            y: Math.round(parent.height / 2 - 16)
                            onClicked: pictureSetup.edit()
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        trailingWidth: 100
                        title: "Saved actions"
                        detail: "Shown under the AI box's field; Ctrl+1 to Ctrl+9 run the first nine."
                        StdButton {
                            theme: pageTheme
                            text: "Add"
                            width: 86
                            x: parent.width - 16 - 86
                            y: Math.round(parent.height / 2 - 16)
                            onClicked: actionEditor.edit(null)
                        }
                    }
                    Repeater {
                        model: sw.acfg.actions || []
                        SettingsCard {
                            id: actionCard
                            required property var modelData
                            required property int index
                            theme: pageTheme
                            width: rows.width
                            trailingWidth: 140
                            readonly property var own: (sw.acfg.profiles || []).find(p => p.id === modelData.model)
                            title: (index < 9 ? (index + 1) + ".  " : "") + modelData.name
                            detail: modelData.prompt + (own ? "\nUses " + own.name : "")
                            StdButton {
                                theme: pageTheme
                                text: "Edit"
                                width: 86
                                x: parent.width - 16 - 36 - 8 - 86
                                y: Math.round(parent.height / 2 - 16)
                                onClicked: actionEditor.edit(actionCard.modelData)
                            }
                            StdButton {
                                id: actionMore
                                theme: pageTheme
                                text: "···"
                                width: 36
                                x: parent.width - 16 - 36
                                y: Math.round(parent.height / 2 - 16)
                                Accessible.name: "More for " + actionCard.modelData.name
                                onClicked: {
                                    const id = actionCard.modelData.id
                                    const n = (sw.acfg.actions || []).length
                                    const items = []
                                    if (actionCard.index > 0) items.push({ glyph: "arrowUp", title: "Move up", action: () => sw.ai.moveAction(id, -1) })
                                    if (actionCard.index < n - 1) items.push({ glyph: "arrowDown", title: "Move down", action: () => sw.ai.moveAction(id, 1) })
                                    if (items.length) items.push({ separator: true })
                                    items.push({ glyph: "trash", title: "Remove", action: () => sw.ai.removeAction(id) })
                                    sw.showMenu(actionMore, items)
                                }
                            }
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        trailingWidth: 130
                        title: "Help with AI models"
                        detail: "Addresses for each kind of server, API keys, and how the thinking switches work."
                        StdButton {
                            theme: pageTheme
                            text: "Open help"
                            x: parent.width - 16 - width
                            y: Math.round(parent.height / 2 - 16)
                            onClicked: if (sw.ai) Qt.openUrlExternally(sw.ai.helpUrl())
                        }
                    }

                    // ---- Behavior ----
                    SettingsHeader { theme: pageTheme; width: rows.width; text: "Behavior" }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        trailingWidth: Math.max(60, toolbarButton.implicitWidth + 8)
                        title: "Show the toolbar on"
                        detail: "The floating toolbar that appears when you use a shortcut."
                        StdButton {
                            id: toolbarButton
                            theme: pageTheme
                            dropdown: true
                            text: sw.scfg.toolbarOnMouse === false ? "Main display" : "Display with the mouse"
                            x: parent.width - 16 - width
                            y: Math.round(parent.height / 2 - 16)
                            onClicked: sw.showMenu(toolbarButton, [
                                { title: "Display with the mouse", selected: sw.scfg.toolbarOnMouse !== false, action: () => sw.setOption("toolbarOnMouse", true) },
                                { title: "Main display", selected: sw.scfg.toolbarOnMouse === false, action: () => sw.setOption("toolbarOnMouse", false) }
                            ])
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        hasToggle: true
                        title: "Close after a shortcut screenshot"
                        detail: "Copy and save the screenshot, then go away, with no notification or editor."
                        Toggle {
                            theme: pageTheme
                            x: parent.width - 48 - 92
                            y: Math.round(parent.height / 2 - 16)
                            checked: sw.scfg.snipThenClose === true
                            onToggled: function (on) { sw.setOption("snipThenClose", on); checked = Qt.binding(() => sw.scfg.snipThenClose === true) }
                        }
                    }

                    // ---- Appearance ----
                    // ---- Text extractor ----
                    SettingsHeader { id: textExtractorHeader; theme: pageTheme; width: rows.width; text: "Text extractor" }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        hasToggle: true
                        title: "Language correction"
                        detail: "For languages read by Tesseract (Russian, Greek, Korean and others): corrects words using the language's dictionary. Other languages don't need it."
                        Toggle {
                            theme: pageTheme
                            x: parent.width - 48 - 92
                            y: Math.round(parent.height / 2 - 16)
                            checked: sw.scfg.ocrLanguageCorrection === true
                            onToggled: function (on) { sw.setOption("ocrLanguageCorrection", on); checked = Qt.binding(() => sw.scfg.ocrLanguageCorrection === true) }
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        hasToggle: true
                        title: "Technical text"
                        detail: "Keeps exact spelling, symbols and indentation for terminals, source code, file names and paths. Turns off language correction."
                        Toggle {
                            theme: pageTheme
                            x: parent.width - 48 - 92
                            y: Math.round(parent.height / 2 - 16)
                            checked: sw.scfg.ocrTechnicalText === true
                            onToggled: function (on) { sw.setOption("ocrTechnicalText", on); checked = Qt.binding(() => sw.scfg.ocrTechnicalText === true) }
                        }
                    }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        trailingWidth: Math.max(60, languageButton.implicitWidth + 8)
                        title: "Recognition language"
                        detail: "Text is recognized on this computer; nothing is sent anywhere."
                        StdButton {
                            id: languageButton
                            theme: pageTheme
                            dropdown: true
                            text: sw.scfg.ocrLanguageTitle || "Automatic"
                            x: parent.width - 16 - width
                            y: Math.round(parent.height / 2 - 16)
                            onClicked: sw.showMenu(languageButton, JSON.parse(sw.snipper.ocrLanguages()).slice(0, 14).map(l => ({
                                title: l.title, selected: sw.scfg.ocrLanguage === l.code,
                                action: () => sw.setOption("ocrLanguage", l.code)
                            })))
                        }
                    }

                    SettingsHeader { theme: pageTheme; width: rows.width; text: "Appearance" }
                    SettingsCard {
                        theme: pageTheme
                        width: rows.width
                        trailingWidth: Math.max(60, themeButton.implicitWidth + 8)
                        title: "App theme"
                        StdButton {
                            id: themeButton
                            theme: pageTheme
                            dropdown: true
                            text: sw.themeTitle(sw.backend.theme)
                            x: parent.width - 16 - width
                            y: Math.round(parent.height / 2 - 16)
                            onClicked: sw.showMenu(themeButton, ["light", "dark", "system"].map(t => ({
                                title: sw.themeTitle(t), selected: sw.backend.theme === t,
                                action: () => sw.backend.chooseTheme(t)
                            })))
                        }
                    }

                    // ---- About this app (Mac: AboutView) ----
                    Item {
                        width: rows.width
                        height: 170
                        Text {
                            x: 28
                            y: 28
                            text: "About this app"
                            color: pageTheme.text
                            font.family: pageTheme.fontFamily
                            font.pointSize: pageTheme.pt(14)
                            font.weight: Font.DemiBold
                        }
                        Text {
                            x: 28
                            y: 58
                            text: "SnipBoard " + sw.backend.version
                            color: pageTheme.text
                            font.family: pageTheme.fontFamily
                            font.pointSize: pageTheme.pt(14)
                        }
                        Text {
                            x: 28
                            y: 84
                            text: "A Linux screenshot, text-capture, clipboard tool."
                            color: pageTheme.secondary
                            font.family: pageTheme.fontFamily
                            font.pointSize: pageTheme.pt(12)
                        }
                        StdButton {
                            id: diagButton
                            theme: pageTheme
                            x: 28
                            y: 116
                            property bool copied: false
                            text: copied ? "Copied" : "Copy diagnostics"
                            onClicked: { sw.backend.copyDiagnostics(); copied = true; copiedTimer.restart() }
                            Timer { id: copiedTimer; interval: 1500; onTriggered: diagButton.copied = false }
                        }
                    }
                }
            }
        }

        FluentMenu {
            id: menu
            theme: pageTheme
            parent: page
        }
    }

    ConfirmDialog {
        id: takeDialog
        parent: page
        theme: pageTheme
        property string forId: ""
        property string shortcut: ""
        property var button: null
        property bool orChange: false
        confirmTitle: "Use it"
        cancelTitle: orChange ? "Choose another" : "Cancel"
        onConfirmed: sw.showResult(forId, JSON.parse(sw.backend.takeShortcut(forId, shortcut)))
        onDeclined: if (orChange) sw.startRecording(forId, button)
    }
    ConfirmDialog {
        id: backDialog
        parent: page
        theme: pageTheme
        property string shortcut: ""
        confirmTitle: "Give it back"
        cancelTitle: "Leave it free"
        onConfirmed: sw.backend.giveBackShortcut(shortcut, true)
        onDeclined: sw.backend.giveBackShortcut(shortcut, false)
    }

    ModelSetup {
        id: modelSetup
        ai: sw.ai
        theme: pageTheme
        transientParent: sw.host
    }

    BuiltinSetup {
        id: builtinSetup
        ai: sw.ai
        theme: pageTheme
        transientParent: sw.host
    }

    PictureSetup {
        id: pictureSetup
        ai: sw.ai
        theme: pageTheme
        parent: page
    }

    ActionEditor {
        id: actionEditor
        ai: sw.ai
        theme: pageTheme
        parent: page
    }

    property int folderRequest: 0
    Connections {
        target: sw.ai
        function onFolderPicked(request, folder) {
            if (request === sw.folderRequest && folder !== "" && sw.snipper) sw.snipper.chooseFolder(folder)
        }
    }

    // "Add App…": the open apps and apps seen in the history that aren't excluded yet.
    function showAddApp(button) {
        reload()
        let items = (cfg.offerApps || []).slice(0, 14).map(a => ({
            title: a.name, action: () => { backend.excludeApp(a.id); reload() }
        }))
        if (!items.length) items = [{ title: "No other apps are open", disabled: true, action: () => {} }]
        Qt.callLater(() => showMenu(button, items))
    }

    // Screenshot mode (--state settings, settings-clipboard, settings-text, settings-ai, settings-model, settings-builtin,
    // settings-pictures, settings-action): the page as the Mac's pictures show it.
    function takeScreenshot() {
        if (backend.state === "settings-model") {
            open("ai")
            modelSetup.showSample(acfg.profiles[0])
            modelShotTimer.start()
            return
        }
        if (backend.state === "settings-builtin") {
            open("ai")
            builtinSetup.showSample()
            builtinShotTimer.start()
            return
        }
        if (backend.state === "settings-pictures") {
            open("ai")
            pictureSetup.edit()
            actionShotTimer.start()
            return
        }
        if (backend.state === "settings-action") {
            // The action editor is a popup: it is drawn in the window's overlay, so the whole window is grabbed.
            open("ai")
            actionEditor.edit(acfg.actions[1])
            actionShotTimer.start()
            return
        }
        open(backend.state === "settings-clipboard" ? "clipboard" : backend.state === "settings-text" ? "textExtractor"
             : backend.state === "settings-ai" ? "ai" : "")
        shotTimer.start()
    }
    Timer {
        id: modelShotTimer
        interval: 1400
        onTriggered: modelSetup.grabPage(sw.backend.screenshot)
    }
    Timer {
        id: builtinShotTimer
        interval: 1400
        onTriggered: builtinSetup.grabPage(sw.backend.screenshot)
    }
    Timer {
        id: actionShotTimer
        interval: 1400
        onTriggered: sw.host.contentItem.grabToImage(function (r) {
            r.saveToFile(sw.backend.screenshot)
            Qt.quit()
        })
    }
    Timer {
        id: shotTimer
        interval: 1200
        onTriggered: {
            // Scrolled again once everything is laid out.
            const st = sw.backend.state
            sw.scrollTo(st === "settings-clipboard" ? clipboardHeader : st === "settings-text" ? textExtractorHeader : st === "settings-ai" ? aiHeader : null)
            Qt.callLater(() => page.grabToImage(function (r) {
                r.saveToFile(sw.backend.screenshot)
                Qt.quit()
            }))
        }
    }
}
