// Colours and type for the clipboard (Mac: ClipTheme). The floating panel follows the app theme (light / dark /
// system); the clipboard page in the Snipper Interface is always light, like the rest of that window.
import QtQuick

QtObject {
    property bool dark: false
    // Pictures (--screenshot): no translucency, since nothing is behind the panel to blur.
    property bool opaque: false
    readonly property color text: dark ? "white" : "#1A1A1A"
    readonly property color secondary: dark ? Qt.rgba(1, 1, 1, 0.62) : "#5D5D5D"
    readonly property color disabled: dark ? Qt.rgba(1, 1, 1, 0.3) : "#A0A0A0"
    readonly property color hover: dark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(0, 0, 0, 0.045)
    readonly property color pressed: dark ? Qt.rgba(1, 1, 1, 0.05) : Qt.rgba(0, 0, 0, 0.03)
    readonly property color toggled: dark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.06)
    readonly property color focus: dark ? "white" : "#1A1A1A"
    readonly property color accent: dark ? "#60CDFF" : "#0067BF"
    readonly property color highlight: dark ? Qt.rgba(0x60 / 255, 0xCD / 255, 1, 0.35) : Qt.rgba(0, 0x67 / 255, 0xBF / 255, 0.22)
    readonly property color fieldFill: dark ? "#2D2D2D" : Qt.rgba(1, 1, 1, 0.95)
    readonly property color tileFill: dark ? Qt.rgba(0x2D / 255, 0x2D / 255, 0x2D / 255, 0.95) : Qt.rgba(1, 1, 1, 0.92)
    readonly property color tileHover: dark ? Qt.rgba(0x36 / 255, 0x36 / 255, 0x36 / 255, 0.98) : "#FDFDFD"
    readonly property color tileStroke: dark ? Qt.rgba(1, 1, 1, 0.07) : Qt.rgba(0, 0, 0, 0.075)
    readonly property color panelTint: dark ? Qt.rgba(0x20 / 255, 0x20 / 255, 0x20 / 255, opaque ? 1 : 0.82)
                                            : Qt.rgba(0xF3 / 255, 0xF3 / 255, 0xF3 / 255, opaque ? 1 : 0.86)
    readonly property color panelStroke: dark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.10)
    // The clipboard page's background (Mac: Fluent.canvasBackground).
    readonly property color embeddedBackground: "#F9F9F9"
    readonly property string fontFamily: Qt.fontFamilies().indexOf("Inter") >= 0 ? "Inter" : Application.font.family
    function pt(px) { return px * 0.75 }
}
