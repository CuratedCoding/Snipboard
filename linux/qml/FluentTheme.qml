// The Windows 11 light colours the Mac app's main window, snipping toolbar and editor use (Fluent.swift). The Mac
// keeps these windows light whatever the system theme, and so does SnipBoard here.
import QtQuick

QtObject {
    property string fontFamily: Application.font.family
    readonly property bool dark: false
    readonly property color windowBg: "#F3F3F3"
    readonly property color canvasBg: "#F9F9F9"
    readonly property color divider: "#E1E1E1"
    readonly property color accent: "#0067BF"
    readonly property color accentHover: "#1975C8"
    readonly property color accentText: "#003E92"
    readonly property color text: "#1A1A1A"
    readonly property color secondary: "#5D5D5D"
    readonly property color disabled: "#A0A0A0"
    readonly property color controlFill: "#FBFBFB"
    readonly property color controlFillHover: "#F6F6F6"
    readonly property color controlFillPressed: "#F5F5F5"
    readonly property color controlStroke: "#E5E5E5"
    readonly property color controlStrokeBottom: "#CCCCCC"
    readonly property color subtleHover: Qt.rgba(0, 0, 0, 0.037)
    readonly property color subtlePressed: Qt.rgba(0, 0, 0, 0.024)
    readonly property color segmentTrack: "#EDEDED"
    readonly property color flyout: "#F9F9F9"
    readonly property color flyoutStroke: Qt.rgba(0, 0, 0, 0.10)
    readonly property color separator: Qt.rgba(0, 0, 0, 0.12)
    readonly property color overlayBar: Qt.rgba(0xF3 / 255, 0xF3 / 255, 0xF3 / 255, 0.96)
    // For the shared menu and tooltips.
    readonly property color hover: Qt.rgba(0, 0, 0, 0.037)
    readonly property color pressed: Qt.rgba(0, 0, 0, 0.024)
    readonly property color focus: "#1A1A1A"
    function pt(px) { return px * 0.75 }
}
