// The floating clipboard panel (Mac: ClipboardPanel + ClipboardView). Opened with Meta+Shift+V; one click on a
// tile pastes it into the window that was in front. With --screenshot it draws the Mac app's sample pictures.
import QtQuick
import QtQuick.Controls
import QtQuick.Window
import SnipBoard

Window {
    id: win
    readonly property bool shot: engine.screenshot !== ""
    title: "SnipBoard Clipboard"
    flags: shot ? Qt.Window : (Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint)
    color: shot ? "#323E4B" : "transparent"
    width: shot ? 400 : 360
    height: shot ? 720 : 520
    minimumWidth: shot ? 400 : 360
    maximumWidth: shot ? 400 : 360
    minimumHeight: shot ? 720 : 184
    visible: false
    // For the Snipper Interface's clipboard page, and for the view below (whose own properties have these names).
    readonly property var aiEngine: ai
    readonly property var clipEngine: engine
    readonly property var clipTheme: appTheme
    readonly property var snipCtl: snipping
    readonly property var fullText: fullTextWindow

    Clipboard {
        id: engine
        onShowRequested: win.toggle()
        onSettingsRequested: function (section) { win.openSettings(section, false) }
        onSnipRequested: snipping.start("hotkey", 0)
        onMainRequested: snipping.openMain()
        onExtractorRequested: snipping.startExtractor("hotkey")
        onQuitAsked: quitDialog.ask()
    }
    // The tray menu's Quit asks first.
    QuitDialog {
        id: quitDialog
        snipper: snipper
        fontFamily: appTheme.fontFamily
        onConfirmed: engine.quit()
    }

    // AI: model profiles, saved actions and requests (Settings > AI and the panel's AI box).
    Ai { id: ai }
    readonly property var aiCfg: JSON.parse(ai.config || "{}")

    // Snips, the snipping toolbar, the notification and the Snipper Interface windows.
    Snipper { id: snipper }
    Snipping {
        id: snipping
        snipper: snipper
        engine: engine
        panelWindow: win
        fontFamily: appTheme.fontFamily
    }

    // Colours and type, from the Mac app (ClipTheme): the floating panel follows the app theme.
    ClipTheme {
        id: appTheme
        dark: engine.state === "clipboard-dark" || engine.state === "clipboard-look-dark" || (!win.shot && (engine.theme === "dark"
              || (engine.theme !== "light" && Application.styleHints.colorScheme === Qt.ColorScheme.Dark)))
        opaque: win.shot
    }

    // ---- Showing and hiding ----

    property bool wasActive: false
    onActiveChanged: {
        if (active) {
            wasActive = true
            if (!shot) engine.panelShown(win.title, win.width, win.height, false)
            return
        }
        // A click outside closes the panel (Mac: it closes when another app becomes active).
        if (wasActive && visible && !shot) {
            lostFocusAt = Date.now()
            hidePanel()
        }
        wasActive = false
    }

    // Minimizing the Snipper Interface or Settings leaves the panel open. The click on their minimize button has just
    // taken the keyboard, which closed the panel: it comes back as it was.
    property double lostFocusAt: 0
    function windowMinimized() {
        if (shot || (!visible && Date.now() - lostFocusAt > 1500)) return
        show()
        raise()
        requestActivate()
        shownTimer.restart()
    }

    function toggle() {
        if (visible && active) hidePanel()
        else openPanel()
    }

    function openPanel() {
        panel.prepareForShow()
        if (!visible) {
            const p = JSON.parse(engine.placement(engine.preferredHeight()))
            programmaticResize = true
            x = p.x
            y = p.y
            height = p.h
            programmaticResize = false
        }
        show()
        raise()
        requestActivate()
        shownTimer.restart()
    }

    // After Text Extractor: the panel with the new tile chosen (it's below any pinned ones), so Enter pastes it.
    function showNewest() {
        openPanel()
        panel.focusNewest()
    }

    function hidePanel() {
        fullTextWindow.close()
        panel.closePopups()
        hide()
    }

    onVisibleChanged: if (visible && !shot) engine.panelShown(win.title, win.width, win.height, false)

    Timer {
        id: shownTimer
        interval: 60
        onTriggered: {
            engine.panelShown(win.title, win.width, win.height, true)
            blurAgainTimer.restart()
        }
    }
    // The blur request is sent again once the window manager has finished showing the panel: a request sent while
    // the window is still being mapped can be lost.
    Timer {
        id: blurAgainTimer
        interval: 400
        onTriggered: if (win.visible) engine.panelShown(win.title, win.width, win.height, false)
    }

    // A stretched height is remembered (for 2 hours, unless a tile count is set in Settings).
    property bool programmaticResize: false
    onHeightChanged: {
        if (shot || !visible) return
        engine.panelShown(win.title, win.width, win.height, false)
        if (!programmaticResize) stretchTimer.restart()
    }
    Timer {
        id: stretchTimer
        interval: 500
        onTriggered: engine.rememberStretch(win.height)
    }

    // Settings is a page of the Snipper Interface (Mac: MainWindowController.showSettings); the panel closes first.
    // fromPanel: asked for in the panel, which then comes back when Settings closes.
    function openSettings(section, fromPanel) {
        if (visible) hidePanel()
        snipping.openSettings(section, fromPanel)
    }

    // "Open in SnipBoard Editor" on a picture tile.
    function openInEditor(itemId) {
        if (visible) hidePanel()
        snipping.openClipImage(engine, itemId)
    }

    FullText {
        id: fullTextWindow
        backend: engine
        snipper: snipper
        theme: appTheme
        panelWindow: win
    }


    readonly property var snipStates: ["snipper", "editor", "capture", "extractor", "toast", "settings"]
    Component.onCompleted: {
        if (shot && engine.state === "quit") {
            quitDialog.takeScreenshot(engine.screenshot)
        } else if (shot && snipStates.some(p => engine.state.startsWith(p))) {
            snipping.takeScreenshot(engine.state)
        } else if (shot) {
            panel.prepareForShow()
            panel.applyScreenshotState()
            show()
            shotTimer.start()
        } else if (engine.startAction === "clipboard") {
            openPanel()
        } else if (engine.startAction === "snip") {
            snipping.start("hotkey", 0)
        } else if (engine.startAction === "text") {
            snipping.startExtractor("hotkey")
        } else if (engine.startAction === "main") {
            snipping.openMain()
        }
    }

    Timer {
        id: shotTimer
        interval: 1200
        onTriggered: frame.grabToImage(function (r) {
            r.saveToFile(engine.screenshot)
            Qt.quit()
        })
    }

    // Screenshot mode: the picture is 400×720 with the panel at (20, 20), as in the Mac app's pictures.
    Item {
        id: frame
        anchors.fill: parent

        Rectangle {
            visible: win.shot
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0; color: "#2B323C" }
                GradientStop { position: 1; color: "#3C4A57" }
            }
        }

        ClipboardView {
            id: panel
            x: win.shot ? 20 : 0
            y: win.shot ? 20 : 0
            width: win.shot ? 360 : win.width
            height: win.shot ? 680 : win.height
            engine: win.clipEngine
            ai: win.aiEngine
            aiCfg: win.aiCfg
            appTheme: win.clipTheme
            snipping: win.snipCtl
            fullTextWindow: win.fullText
            hostWindow: win
            shot: win.shot
            onCloseRequested: win.hidePanel()
            onSettingsRequested: function (section) { win.openSettings(section, true) }
            onEditorRequested: function (itemId) { win.openInEditor(itemId) }
        }
    }
}
