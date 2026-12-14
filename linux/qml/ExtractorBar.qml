// The Text Extractor toolbar, as PowerToys draws it (OverlayPage.xaml): at the top centre of every screen, the
// language, Single line, Table, Settings and Cancel, with PowerToys' tooltips. 324 × 48, corner radius 8.
import QtQuick

Item {
    id: bar
    required property var theme
    required property var ctl
    readonly property var cfg: ctl.cfg
    width: 324
    height: 48
    signal languageMenu(Item anchor)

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
        color: Qt.rgba(0xF3 / 255, 0xF3 / 255, 0xF3 / 255, 0.97)
        border.color: Qt.rgba(0, 0, 0, 0.1)
        border.width: 1
    }
    FluentButton {
        id: languageButton
        objectName: "extractorLanguage"
        theme: bar.theme
        style: "standard"
        x: 8
        y: 8
        width: 140
        title: bar.cfg.ocrLanguageTitle
        chevron: true
        tip: "Selected language"
        onClicked: bar.languageMenu(languageButton)
    }
    FluentButton {
        theme: bar.theme
        x: 152
        y: 8
        width: 36
        glyph: "singleLine"
        tip: "Format result as a single line (S)"
        toggled: bar.cfg.extractorSingleLine
        onClicked: bar.ctl.snipper.setOption("extractorSingleLine", JSON.stringify(!bar.cfg.extractorSingleLine))
    }
    FluentButton {
        theme: bar.theme
        x: 192
        y: 8
        width: 36
        glyph: "table"
        tip: "Format result as a table (T)"
        toggled: bar.cfg.extractorTable
        onClicked: bar.ctl.snipper.setOption("extractorTable", JSON.stringify(!bar.cfg.extractorTable))
    }
    FluentButton {
        theme: bar.theme
        style: "standard"
        x: 232
        y: 8
        width: 40
        glyph: "settings"
        tip: "Settings"
        onClicked: bar.ctl.extractorSettings()
    }
    FluentButton {
        theme: bar.theme
        style: "standard"
        x: 276
        y: 8
        width: 40
        glyph: "cancel"
        tip: "Cancel (Esc)"
        onClicked: bar.ctl.cancel()
    }
}
