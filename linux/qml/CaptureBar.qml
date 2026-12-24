// The floating snipping toolbar (Mac: OverlayToolbarView), 345 × 48, at the
// top centre of a screen until its grip is dragged: Snip | Record, Snipping area ▾, Quick markup | Color picker, Text extractor | Close.
// Text extractor swaps this bar for ExtractorBar.
import QtQuick

Item {
    id: bar
    required property var theme
    required property var ctl
    width: 345
    height: 48
    signal areaMenu(Item anchor)
    // The grip was dragged: the pointer and where the toolbar was taken hold of, both in the toolbar's coordinates.
    signal gripMoved(point at, point grab)
    signal gripDropped()
    readonly property bool gripping: grip.dragging

    // A soft shadow, as the Mac panel has.
    Repeater {
        model: 4
        Rectangle {
            required property int index
            x: -index * 2
            y: -index * 2 + 3
            width: bar.width + index * 4
            height: bar.height + index * 4
            radius: 8 + index * 2
            color: Qt.rgba(0, 0, 0, 0.05 - index * 0.011)
        }
    }
    Rectangle {
        anchors.fill: parent
        radius: 8
        color: theme.overlayBar
        border.color: Qt.rgba(0, 0, 0, 0.1)
        border.width: 1
    }
    // The toolbar itself never starts a selection; a right-click still goes through (cancel, or the menu).
    MouseArea { anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.ArrowCursor; acceptedButtons: Qt.LeftButton }
    BarGrip { id: grip; theme: bar.theme; bar: bar }
    ModeToggle {
        theme: bar.theme
        x: 25
        y: 8
        segmentWidth: 37
        overlayStyle: true
        kind: "snip"
    }
    FluentButton {
        id: areaButton
        theme: bar.theme
        x: 108
        y: 8
        width: 50
        glyph: bar.ctl.modeGlyph(bar.ctl.mode)
        chevron: true
        tip: "Snipping area"
        onClicked: bar.areaMenu(areaButton)
    }
    FluentButton {
        theme: bar.theme
        x: 166
        y: 8
        width: 36
        glyph: "quickMarkup"
        tip: "Quick markup (Ctrl + E)"
        toggled: bar.ctl.quickMarkup
        onClicked: bar.ctl.toggleMarkup()
    }
    Rectangle { x: 209; y: 12; width: 1; height: 24; color: theme.separator }
    FluentButton {
        theme: bar.theme
        x: 214
        y: 8
        width: 36
        glyph: "colorPicker"
        tip: "Color picker"
        toggled: bar.ctl.colorPicker
        onClicked: bar.ctl.togglePicker()
    }
    FluentButton {
        theme: bar.theme
        x: 256
        y: 8
        width: 36
        glyph: "ocr"
        tip: "Text extractor (" + bar.ctl.cfg.textExtractorShortcut + ")"
        toggled: bar.ctl.extractor
        onClicked: bar.ctl.switchToExtractor()
    }
    Rectangle { x: 298; y: 12; width: 1; height: 24; color: theme.separator }
    FluentButton {
        theme: bar.theme
        x: 303
        y: 8
        width: 36
        glyph: "close"
        tip: "Close (Esc)"
        onClicked: bar.ctl.cancel()
    }
}
