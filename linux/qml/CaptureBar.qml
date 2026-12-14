// The floating snipping toolbar (Mac: OverlayToolbarView), 329 × 48, at the
// top centre of a screen: Snip | Record, Snipping area ▾, Quick markup | Color picker, Text extractor | Close.
// Text extractor swaps this bar for ExtractorBar.
import QtQuick

Item {
    id: bar
    required property var theme
    required property var ctl
    width: 329
    height: 48
    signal areaMenu(Item anchor)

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
    ModeToggle {
        theme: bar.theme
        x: 9
        y: 8
        segmentWidth: 37
        overlayStyle: true
        kind: "snip"
    }
    FluentButton {
        id: areaButton
        theme: bar.theme
        x: 92
        y: 8
        width: 50
        glyph: bar.ctl.modeGlyph(bar.ctl.mode)
        chevron: true
        tip: "Snipping area"
        onClicked: bar.areaMenu(areaButton)
    }
    FluentButton {
        theme: bar.theme
        x: 150
        y: 8
        width: 36
        glyph: "quickMarkup"
        tip: "Quick markup (Ctrl + E)"
        toggled: bar.ctl.quickMarkup
        onClicked: bar.ctl.toggleMarkup()
    }
    Rectangle { x: 193; y: 12; width: 1; height: 24; color: theme.separator }
    FluentButton {
        theme: bar.theme
        x: 198
        y: 8
        width: 36
        glyph: "colorPicker"
        tip: "Color picker"
        toggled: bar.ctl.colorPicker
        onClicked: bar.ctl.togglePicker()
    }
    FluentButton {
        theme: bar.theme
        x: 240
        y: 8
        width: 36
        glyph: "ocr"
        tip: "Text extractor (" + bar.ctl.cfg.textExtractorShortcut + ")"
        toggled: bar.ctl.extractor
        onClicked: bar.ctl.switchToExtractor()
    }
    Rectangle { x: 282; y: 12; width: 1; height: 24; color: theme.separator }
    FluentButton {
        theme: bar.theme
        x: 287
        y: 8
        width: 36
        glyph: "close"
        tip: "Close (Esc)"
        onClicked: bar.ctl.cancel()
    }
}
