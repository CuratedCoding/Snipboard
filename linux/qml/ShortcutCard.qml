// One feature's shortcut in Settings: its keys and "Change", with "Add another" for a second shortcut that does the
// same. The second one gets a card of its own below, with "Remove". Keys that are taken are only reported for it.
import QtQuick

Column {
    id: sc
    required property var theme
    // The Settings window: it records the keys and holds the messages.
    required property var settings
    required property string shortcutId        // "snip", "textExtractor" or "clipboard"
    property string title
    property string keys: ""
    property string problem: ""
    property string secondKeys: ""
    property string secondProblem: ""
    readonly property string secondId: shortcutId + "2"
    readonly property bool hasSecond: secondKeys !== ""
    readonly property bool adding: !hasSecond && settings.recording && settings.recordingId === secondId
    // Adding one didn't work: there's no second card, so the reason shows on the first.
    readonly property bool secondFailed: !hasSecond && !adding && settings.shortcutMessage !== "" && settings.shortcutMessageId === secondId

    component KeyLabel: Text {
        property bool mine
        property string shown
        x: parent.width - 110 - width
        // Wide enough for "Press new shortcut…" and for long key names, whatever the font.
        width: Math.min(220, Math.max(120, Math.ceil(implicitWidth)))
        height: parent.height
        horizontalAlignment: Text.AlignRight
        verticalAlignment: Text.AlignVCenter
        text: mine ? "Press new shortcut…" : shown
        color: mine ? sc.theme.accent : sc.theme.text
        font.family: sc.theme.fontFamily
        font.pointSize: sc.theme.pt(14)
        font.weight: mine ? Font.Normal : Font.DemiBold
        elide: Text.ElideLeft
    }

    SettingsCard {
        theme: sc.theme
        width: sc.width
        trailingWidth: firstKeys.width + 110
        title: sc.title
        detail: sc.settings.shortcutDetail(sc.secondFailed ? sc.secondId : sc.shortcutId, sc.problem)
        detailColor: sc.settings.shortcutDetailColor(sc.secondFailed ? sc.secondId : sc.shortcutId)
        link: sc.hasSecond || sc.adding ? "" : "Add another"
        onLinkClicked: sc.settings.changeShortcut(sc.secondId, changeButton, "")
        KeyLabel { id: firstKeys; shown: sc.keys; mine: sc.settings.recording && sc.settings.recordingId === sc.shortcutId }
        StdButton {
            id: changeButton
            theme: sc.theme
            text: firstKeys.mine ? "Cancel" : sc.problem ? "Fix…" : "Change"
            width: 86
            x: parent.width - 16 - 86
            y: Math.round(parent.height / 2 - 16)
            onClicked: sc.settings.changeShortcut(sc.shortcutId, changeButton, sc.problem)
        }
    }
    SettingsCard {
        visible: sc.hasSecond || sc.adding
        theme: sc.theme
        width: sc.width
        textLeft: 32
        trailingWidth: otherKeys.width + 110
        title: "Second shortcut"
        detail: sc.settings.shortcutDetail(sc.secondId, sc.secondProblem)
        detailColor: sc.settings.shortcutDetailColor(sc.secondId)
        link: sc.hasSecond && !otherKeys.mine ? "Remove" : ""
        onLinkClicked: sc.settings.removeShortcut(sc.secondId)
        KeyLabel { id: otherKeys; shown: sc.secondKeys; mine: sc.settings.recording && sc.settings.recordingId === sc.secondId }
        StdButton {
            theme: sc.theme
            text: otherKeys.mine ? "Cancel" : "Change"
            width: 86
            x: parent.width - 16 - 86
            y: Math.round(parent.height / 2 - 16)
            onClicked: sc.settings.changeShortcut(sc.secondId, changeButton, "")
        }
    }
}
