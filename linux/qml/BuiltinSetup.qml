// Setting up the built-in model (Settings > AI > Built-in model): a small model that runs on this computer with no
// server to set up. The person picks one of SnipBoard's tested models (downloaded once, with progress) or a GGUF
// file of their own, names it, and can test it. SnipBoard starts the engine when the model is used and stops it
// after a few idle minutes (src/builtin.rs).
import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Window

Window {
    id: bs
    required property var ai
    required property var theme
    property var profile: ({})
    property bool isNew: true
    property string model: ""            // a catalog id or a file's path
    property string ownFile: ""          // the person's own GGUF file, when chosen
    property string ownTitle: ""
    property string fileError: ""
    // Downloads: model id -> {request, done, total}; one at a time.
    property string downloading: ""
    property int downloadRequest: 0
    property real downloadDone: 0
    property real downloadTotal: 1
    property string downloadMessage: ""
    property bool downloadOk: true
    property bool moving: false          // the busy model is being moved, not downloaded
    property string busyFolder: ""       // where it's going
    // The folder picker: for which model, and whether it's choosing where to download or where to move.
    property string pickFor: ""
    property bool pickToMove: false
    // Test.
    property bool testing: false
    property int testRequest: 0
    property string testMessage: ""
    property bool testOk: true
    property string saveError: ""
    readonly property var cfg: JSON.parse(ai.config || "{}")
    readonly property var info: cfg.builtin || ({ models: [] })
    readonly property bool isOwn: model !== "" && !(info.models || []).some(m => m.id === model)

    title: "SnipBoard Built-in Model"
    flags: Qt.Dialog
    modality: Qt.ApplicationModal
    width: 600
    height: Math.min(720, Screen.desktopAvailableHeight - 80)
    minimumWidth: 480
    minimumHeight: 420
    color: theme.windowBg
    visible: false

    // Opens the window for a new built-in model (p = null) or a saved one.
    function edit(p) {
        isNew = !p
        profile = p ? JSON.parse(JSON.stringify(p)) : { id: "", name: "", endpoint: "", engine: "builtin", model: "", thinking: "off",
                                                        offSwitch: info.offSwitch || "", promptSwitch: "", firstReplySecs: 120,
                                                        quietSecs: 60, backup: true, hasKey: false }
        const rec = (info.models || []).find(m => m.recommended)
        model = p ? p.model : (rec ? rec.id : "")
        ownFile = isOwn ? model : ""
        ownTitle = ownFile !== "" ? (p ? p.name : "") : ""
        fileError = ""
        nameBox.text = p && p.name !== titleOf(p.model) ? p.name : ""
        testMessage = ""
        saveError = ""
        if (downloading === "") downloadMessage = ""
        flick.contentY = 0
        show()
        raise()
        requestActivate()
    }

    function titleOf(id) {
        const m = (info.models || []).find(x => x.id === id)
        if (m) return m.title
        const parts = id.split("/")
        return parts[parts.length - 1].replace(/\.gguf$/i, "")
    }

    function sizeOf(n) { return n >= 1e9 ? (n / 1e9).toFixed(2) + " GB" : Math.round(n / 1e6) + " MB" }

    function downloaded(id) {
        const m = (info.models || []).find(x => x.id === id)
        return m ? m.downloaded : id !== ""
    }

    function current() {
        const p = JSON.parse(JSON.stringify(profile))
        p.engine = "builtin"
        p.endpoint = ""
        p.model = model
        p.name = nameBox.text.trim() || titleOf(model)
        p.thinking = "off"
        if (!p.offSwitch) p.offSwitch = info.offSwitch || ""
        return p
    }

    // "file:///home/a%20b" -> "/home/a b"
    function pathOf(url) {
        const u = url.toString()
        return u.startsWith("file://") ? decodeURIComponent(u.substring(7)) : u
    }

    // Download: SnipBoard's own models folder is made first, and the picker opens there, so pressing Choose keeps
    // the model with SnipBoard; anyone who wants it elsewhere can go to another folder (or make one) right there.
    function startDownload(id) {
        pickFor = id
        pickToMove = false
        folderDialog.title = "Where should " + titleOf(id) + " be stored?"
        folderDialog.currentFolder = ai.prepareModelsFolder()
        folderDialog.open()
    }

    function changeFolder(id, folder) {
        pickFor = id
        pickToMove = true
        folderDialog.title = "Move " + titleOf(id) + " to another folder"
        folderDialog.currentFolder = "file://" + folder
        folderDialog.open()
    }

    function begin(id, folder, move) {
        downloading = id
        moving = move
        busyFolder = pathOf(folder)
        downloadDone = 0
        downloadTotal = 1
        downloadOk = true
        downloadMessage = ""
        downloadRequest = move ? ai.moveModel(id, folder) : ai.download(id, folder)
    }

    function cancelDownload() {
        ai.cancel(downloadRequest)
        if (moving) return          // the move reports its own end (the old file is kept)
        downloading = ""
        downloadOk = true
        downloadMessage = "The download was cancelled."
    }

    function save() {
        saveError = ""
        if (model === "") { saveError = "Choose a model first."; return }
        const r = JSON.parse(ai.saveProfile(JSON.stringify(current()), "", false))
        if (!r.ok) { saveError = r.error; if (r.id !== undefined) { profile.id = r.id; isNew = false } return }
        close()
    }

    function test() {
        if (!downloaded(model)) { testOk = false; testMessage = "Download the model first."; return }
        testing = true
        testOk = true
        testMessage = "Starting the built-in model and sending a test…"
        testRequest = ai.test(JSON.stringify(current()), "", false)
    }

    onClosing: {
        if (testing) ai.cancel(testRequest)
        testing = false
        // A download carries on in the background; its result shows when the window is opened again.
    }

    Connections {
        target: bs.ai
        function onDownloadProgress(request, done, total) {
            if (request !== bs.downloadRequest) return
            bs.downloadDone = done
            bs.downloadTotal = Math.max(1, total)
        }
        function onDownloadFinished(request, ok, message) {
            if (request !== bs.downloadRequest) return
            bs.downloading = ""
            bs.moving = false
            bs.downloadOk = ok
            bs.downloadMessage = message
        }
        function onTested(request, ok, message) {
            if (request !== bs.testRequest) return
            bs.testing = false
            bs.testOk = ok
            bs.testMessage = message
        }
    }

    FolderDialog {
        id: folderDialog
        onAccepted: bs.begin(bs.pickFor, selectedFolder.toString(), bs.pickToMove)
    }

    FileDialog {
        id: fileDialog
        title: "Choose a model file (GGUF)"
        nameFilters: ["GGUF models (*.gguf)", "All files (*)"]
        onAccepted: {
            const r = JSON.parse(bs.ai.checkModelFile(selectedFile.toString()))
            if (!r.ok) { bs.fileError = r.error; return }
            bs.fileError = ""
            bs.ownFile = r.path
            bs.ownTitle = r.title
            bs.model = r.path
        }
    }

    component Label: Text {
        color: bs.theme.text
        font.family: bs.theme.fontFamily
        font.pointSize: bs.theme.pt(14)
        wrapMode: Text.Wrap
    }
    component Detail: Text {
        color: bs.theme.secondary
        font.family: bs.theme.fontFamily
        font.pointSize: bs.theme.pt(12)
        wrapMode: Text.Wrap
        lineHeightMode: Text.FixedHeight
        lineHeight: 16
    }
    component Section: Text {
        color: bs.theme.text
        font.family: bs.theme.fontFamily
        font.pointSize: bs.theme.pt(14)
        font.weight: Font.DemiBold
        topPadding: 14
    }
    component Card: Rectangle {
        default property alias content: inner.data
        property real pad: 16
        width: col.width
        height: inner.childrenRect.height + 2 * pad
        radius: 4
        color: bs.theme.card
        border.color: bs.theme.cardStroke
        border.width: 1
        Item {
            id: inner
            x: parent.pad
            y: parent.pad
            width: parent.width - 2 * parent.pad
        }
    }
    // A round choice mark, as Windows draws a radio button.
    component Radio: Rectangle {
        property bool on: false
        width: 20
        height: 20
        radius: 10
        color: on ? bs.theme.accent : bs.theme.controlFill
        border.color: on ? bs.theme.accent : bs.theme.secondary
        border.width: 1
        Rectangle {
            visible: parent.on
            anchors.centerIn: parent
            width: 8
            height: 8
            radius: 4
            color: "white"
        }
    }

    Item {
        id: page
        anchors.fill: parent
        Keys.onEscapePressed: bs.close()

        Flickable {
            id: flick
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
                text: bs.isNew ? "Add the built-in model" : "Edit built-in model"
                color: bs.theme.text
                font.family: bs.theme.fontFamily
                font.pointSize: bs.theme.pt(20)
                font.weight: Font.DemiBold
            }

            Column {
                id: col
                x: 28
                y: 64
                width: flick.width - 56
                spacing: 4

                Detail {
                    width: parent.width
                    text: "A small model that runs on this computer, with no server to set up. Nothing you send leaves this computer. "
                          + "SnipBoard starts it when you use it and stops it after " + (bs.info.idleMinutes || 5)
                          + " minutes without use, which frees its memory. It's slower than a model on a server with a graphics card."
                }
                Detail {
                    visible: bs.info.engineFound === false
                    width: parent.width
                    topPadding: 6
                    color: bs.theme.warning
                    text: "SnipBoard's built-in engine is missing (it belongs in /usr/lib/snipboard/llama). Reinstall SnipBoard to use the built-in model."
                }

                Section { text: "Model" }
                Card {
                    pad: 0
                    Column {
                        width: parent.width
                        Repeater {
                            model: bs.info.models || []
                            Item {
                                id: row
                                required property var modelData
                                required property int index
                                readonly property bool chosen: bs.model === modelData.id
                                readonly property bool busy: bs.downloading === modelData.id
                                width: parent.width
                                height: rowCol.height + 28
                                Rectangle {
                                    anchors.fill: parent
                                    color: rowMa.containsMouse && !row.chosen ? bs.theme.subtleHover : "transparent"
                                }
                                MouseArea {
                                    id: rowMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: bs.model = row.modelData.id
                                }
                                Radio { x: 16; y: 16; on: row.chosen }
                                Column {
                                    id: rowCol
                                    x: 48
                                    y: 14
                                    width: parent.width - 48 - 16 - actionArea.width - 12
                                    spacing: 3
                                    Row {
                                        spacing: 8
                                        Label { text: row.modelData.title; font.weight: Font.DemiBold }
                                        Rectangle {
                                            visible: row.modelData.recommended
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: recText.implicitWidth + 12
                                            height: 18
                                            radius: 9
                                            color: Qt.rgba(0, 0.4, 0.75, 0.12)
                                            Text {
                                                id: recText
                                                anchors.centerIn: parent
                                                text: "Recommended"
                                                color: bs.theme.accent
                                                font.family: bs.theme.fontFamily
                                                font.pointSize: bs.theme.pt(11)
                                            }
                                        }
                                    }
                                    Detail { width: parent.width; text: row.modelData.detail }
                                    Detail {
                                        width: parent.width
                                        text: row.modelData.sizeText + " download · " + row.modelData.license + " licence"
                                              + (row.modelData.downloaded ? " · Downloaded" : "")
                                    }
                                    Detail {
                                        visible: row.modelData.folderMissing && !row.busy
                                        width: parent.width
                                        color: bs.theme.warning
                                        text: "Its folder can't be found: " + row.modelData.folder + ". If it's on a drive that isn't connected, connect it; or download the model again."
                                    }
                                    // Where it's stored: the folder can be typed (Enter moves the model) or picked.
                                    Item {
                                        visible: row.modelData.downloaded && !row.busy
                                        width: parent.width
                                        height: visible ? folderCol.height + 8 : 0
                                        Column {
                                            id: folderCol
                                            y: 8
                                            width: parent.width
                                            spacing: 4
                                            Detail { text: "Stored in" }
                                            Row {
                                                spacing: 8
                                                TextBox {
                                                    id: folderBox
                                                    theme: bs.theme
                                                    width: folderCol.width - changeButton.width - 8
                                                    text: row.modelData.folder
                                                    accessibleName: "Folder for " + row.modelData.title
                                                    onAccepted: if (text.trim() !== row.modelData.folder) bs.begin(row.modelData.id, text, true)
                                                    input.onActiveFocusChanged: if (!input.activeFocus) text = Qt.binding(() => row.modelData.folder)
                                                }
                                                StdButton {
                                                    id: changeButton
                                                    theme: bs.theme
                                                    width: 90
                                                    text: "Change…"
                                                    enabled: bs.downloading === ""
                                                    onClicked: bs.changeFolder(row.modelData.id, row.modelData.folder)
                                                }
                                            }
                                            Detail { width: parent.width; text: row.modelData.file; elide: Text.ElideMiddle; wrapMode: Text.NoWrap }
                                        }
                                    }
                                    // Downloaded before it could see: the file for that is fetched by itself.
                                    Item {
                                        visible: row.modelData.addPictures !== "" && !row.busy
                                        width: parent.width
                                        height: visible ? addCol.height + 8 : 0
                                        Column {
                                            id: addCol
                                            y: 8
                                            width: parent.width
                                            spacing: 6
                                            Detail { width: parent.width; text: "With one more file it can look at pictures in the clipboard and answer questions about them." }
                                            StdButton {
                                                theme: bs.theme
                                                text: "Add Pictures (" + row.modelData.addPictures + ")"
                                                enabled: bs.downloading === ""
                                                onClicked: bs.begin(row.modelData.id, row.modelData.folder, false)
                                            }
                                        }
                                    }
                                    // Download progress.
                                    Item {
                                        visible: row.busy
                                        width: parent.width
                                        height: visible ? 26 : 0
                                        Rectangle {
                                            y: 10
                                            width: parent.width
                                            height: 4
                                            radius: 2
                                            color: bs.theme.controlStroke
                                            Rectangle {
                                                width: parent.width * Math.min(1, bs.downloadDone / bs.downloadTotal)
                                                height: 4
                                                radius: 2
                                                color: bs.theme.accent
                                            }
                                        }
                                        Detail {
                                            y: 16
                                            width: parent.width
                                            elide: Text.ElideMiddle
                                            wrapMode: Text.NoWrap
                                            text: (bs.moving ? "Moving to " : "Downloading to ") + bs.busyFolder + " · "
                                                  + Math.floor(100 * bs.downloadDone / bs.downloadTotal) + "% of " + bs.sizeOf(bs.downloadTotal)
                                        }
                                    }
                                }
                                Item {
                                    id: actionArea
                                    width: 110
                                    height: 32
                                    x: parent.width - 16 - width
                                    y: 14
                                    StdButton {
                                        theme: bs.theme
                                        visible: !row.modelData.downloaded || row.busy
                                        enabled: row.busy || bs.downloading === ""
                                        width: parent.width
                                        text: row.busy ? "Cancel" : "Download"
                                        onClicked: row.busy ? bs.cancelDownload() : bs.startDownload(row.modelData.id)
                                    }
                                    StdButton {
                                        theme: bs.theme
                                        visible: row.modelData.downloaded && !row.busy
                                        enabled: bs.downloading === ""
                                        width: parent.width
                                        text: "Delete file"
                                        onClicked: { deleteDialog.modelId = row.modelData.id; deleteDialog.title = "Delete " + row.modelData.title + "?"; deleteDialog.open() }
                                    }
                                }
                                Rectangle { width: parent.width; height: 1; y: parent.height - 1; color: bs.theme.cardStroke }
                            }
                        }
                        // A GGUF file of the person's own.
                        Item {
                            id: ownRow
                            width: parent.width
                            height: ownCol.height + 28
                            Rectangle {
                                anchors.fill: parent
                                color: ownMa.containsMouse && !bs.isOwn ? bs.theme.subtleHover : "transparent"
                            }
                            MouseArea {
                                id: ownMa
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: bs.ownFile !== "" ? bs.model = bs.ownFile : fileDialog.open()
                            }
                            Radio { x: 16; y: 16; on: bs.isOwn }
                            Column {
                                id: ownCol
                                x: 48
                                y: 14
                                width: parent.width - 48 - 16 - 110 - 12
                                spacing: 3
                                Label { text: "A model file of your own"; font.weight: Font.DemiBold }
                                Detail {
                                    width: parent.width
                                    text: bs.ownFile !== "" ? bs.ownFile
                                          : "Any chat model in GGUF format (a file ending in .gguf), for example one downloaded for LM Studio. Small instruct models work best."
                                }
                                Detail { visible: bs.fileError !== ""; width: parent.width; color: bs.theme.warning; text: bs.fileError }
                            }
                            StdButton {
                                theme: bs.theme
                                width: 110
                                x: parent.width - 16 - width
                                y: 14
                                text: "Choose file…"
                                onClicked: fileDialog.open()
                            }
                        }
                    }
                }
                Detail {
                    visible: bs.downloadMessage !== ""
                    width: parent.width
                    topPadding: 4
                    text: bs.downloadMessage
                    color: bs.downloadOk ? bs.theme.secondary : bs.theme.warning
                }
                Detail {
                    width: parent.width
                    topPadding: 4
                    text: "When you download a model, you choose where it's stored. SnipBoard's own models folder is " + (bs.info.folder || "") + "."
                }

                Section { text: "Name" }
                Card {
                    Column {
                        width: parent.width
                        spacing: 8
                        Label { width: parent.width; text: "Name in the model picker" }
                        TextBox {
                            id: nameBox
                            theme: bs.theme
                            width: parent.width
                            placeholder: bs.model !== "" ? bs.titleOf(bs.model) : "The model's name"
                            accessibleName: "Name in the model picker"
                        }
                    }
                }

                Section { text: "Backup" }
                Card {
                    pad: 0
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
                            Detail { width: parent.width; text: "When the model picked in the clipboard can't be reached, the backups are tried in the order of the list. The built-in model is a good backup: it's always there." }
                        }
                        Toggle {
                            theme: bs.theme
                            x: parent.width - 48 - 92
                            anchors.verticalCenter: parent.verticalCenter
                            checked: bs.profile.backup === true
                            onToggled: function (on) { const p = JSON.parse(JSON.stringify(bs.profile)); p.backup = on; bs.profile = p; checked = Qt.binding(() => bs.profile.backup === true) }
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
            color: bs.theme.windowBg
            Rectangle { width: parent.width; height: 1; color: bs.theme.cardStroke }
            StdButton {
                id: testButton
                theme: bs.theme
                x: 28
                y: 16
                text: bs.testing ? "Testing…" : "Test"
                onClicked: bs.testing ? null : bs.test()
            }
            Text {
                id: testText
                x: testButton.x + testButton.width + 12
                width: cancelButton.x - x - 12
                y: 16
                height: Math.max(32, implicitHeight)
                verticalAlignment: Text.AlignVCenter
                text: bs.saveError !== "" ? bs.saveError : bs.testMessage
                color: bs.saveError !== "" || !bs.testOk ? bs.theme.warning : bs.theme.secondary
                wrapMode: Text.Wrap
                font.family: bs.theme.fontFamily
                font.pointSize: bs.theme.pt(12)
            }
            StdButton {
                id: cancelButton
                theme: bs.theme
                x: saveButton.x - width - 8
                y: 16
                text: "Cancel"
                onClicked: bs.close()
            }
            FluentButton {
                id: saveButton
                theme: bs.theme
                style: "accent"
                title: "Save"
                x: parent.width - 28 - width
                y: 16
                width: 86
                onClicked: bs.save()
            }
        }

        ConfirmDialog {
            id: deleteDialog
            property string modelId: ""
            theme: bs.theme
            parent: page
            message: "Its file is deleted from this computer. You can download it again later."
            confirmTitle: "Delete"
            onConfirmed: {
                bs.ai.removeDownload(modelId)
                if (bs.model === modelId) bs.testMessage = ""
            }
        }
    }

    // Screenshot mode: the window with a download under way.
    function showSample() {
        edit(null)
        downloading = "qwen3-1.7b"
        downloadDone = 0.42 * 1282439264
        downloadTotal = 1282439264
        busyFolder = info.folder || ""
    }
    function grabPage(path) {
        page.grabToImage(function (r) { r.saveToFile(path); Qt.quit() })
    }
}
