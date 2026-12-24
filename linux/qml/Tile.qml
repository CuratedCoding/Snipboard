// One history entry (Mac: ClipTileView): a rounded card with a text preview, thumbnail or file names.
// The pin and the ··· menu are always shown; Paste as Plain Text (T) and the drag handle appear on hover or
// keyboard focus. In Select mode a numbered checkbox appears on the left.
import QtQuick
import QtQuick.Effects

Item {
    id: t
    required property var panel
    required property var theme
    required property int index
    required property string itemId
    required property string kind
    required property bool pinned
    required property string display
    required property string label
    required property string thumb
    required property real aspect
    required property string fileText
    required property int fileCount
    required property string fileIcon
    required property bool canPlain
    required property bool offersPlain
    required property string lookLight      // the text in its look, for tiles the AI box formatted ("" = none)
    required property string lookDark

    readonly property bool selectMode: panel.selectMode
    readonly property bool focused: panel.focusedId === itemId
    readonly property int selectNumber: panel.selection.indexOf(itemId) + 1
    readonly property bool hovered: hover.hovered
    readonly property bool showsExtras: (hovered || focused) && !selectMode
    readonly property bool showsPlain: showsExtras && canPlain
    readonly property bool showsHandle: showsExtras && panel.dragEnabled
    property bool dragging: false
    readonly property real leftX: 12 + (selectMode ? 34 : 0)
    readonly property real contentW: Math.max(40, width - 12 - 44 - (selectMode ? 34 : 0))
    readonly property var terms: panel.highlightTerms
    readonly property bool hasLook: lookLight !== "" && terms.length === 0
    // (Qt doesn't count the lines of formatted text.)
    readonly property int allLines: hasLook ? Math.ceil(previewText.implicitHeight / 18 - 0.3) : previewText.lineCount
    readonly property int lines: Math.min(3, Math.max(1, allLines))
    // A picture on a text tile sits at its right.
    readonly property bool hasPicture: thumb !== "" && kind !== "image" && kind !== "files"

    width: ListView.view ? ListView.view.width : 340
    height: kind === "image" ? 92 : kind === "files" ? (fileCount > 1 ? 84 : 72) : Math.max(72, 12 + lines * 18 + 12 + 14, hasPicture ? sidePicture.height + 16 : 0)
    z: dragging ? 10 : 0
    Accessible.role: Accessible.Button
    Accessible.name: (pinned ? "Pinned. " : "") + label

    HoverHandler { id: hover }

    // The mouse rests on a tile that only shows the start of its text: all of it beside the panel.
    readonly property bool hasMoreText: previewText.visible && (previewText.truncated || t.allLines > 3)
    readonly property bool wantsFullText: hovered && hasMoreText && !dragging && !panel.menuOpen
    onWantsFullTextChanged: panel.fullText(t, wantsFullText)
    Component.onDestruction: if (panel) panel.fullText(t, false)

    Rectangle {
        anchors.fill: parent
        radius: 8
        color: (t.dragging || t.hovered) ? theme.tileHover : theme.tileFill
        border.color: theme.tileStroke
        border.width: 1
    }
    // Shadow while dragging (a few soft rounded layers; RectangularShadow needs a newer Qt than Debian's 6.8).
    Repeater {
        model: t.dragging ? 4 : 0
        Rectangle {
            required property int index
            z: -1
            x: -index * 1.5
            y: 3 - index * 1.5 + 1
            width: t.width + index * 3
            height: t.height + index * 3
            radius: 8 + index * 1.5
            color: Qt.rgba(0, 0, 0, theme.dark ? 0.16 : 0.06)
        }
    }

    // The card itself: one click pastes (floating panel) or chooses it (clipboard page), or checks the tile in Select
    // mode; right-click: menu.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onPressed: function (m) {
            panel.panelMouseDown("list")
            if (m.button === Qt.RightButton) panel.showTileMenu(t, m.x, m.y, true)
        }
        onClicked: function (m) {
            if (m.button !== Qt.LeftButton) return
            if (t.selectMode) panel.toggleSelection(t.itemId, (m.modifiers & Qt.ShiftModifier) !== 0)
            else panel.tileClicked(t)
        }
        // While the AI box is open, or on the Snipper Interface's clipboard page, a click chooses the tile and a
        // double-click pastes it (as on the Mac).
        onDoubleClicked: function (m) {
            if (m.button === Qt.LeftButton && (panel.aiActive || panel.embedded) && !t.selectMode) panel.paste([t.itemId], false)
        }
    }

    // Select-mode checkbox, numbered in click order (the paste order).
    Rectangle {
        visible: t.selectMode
        x: 10
        y: Math.round(t.height / 2 - 11)
        width: 22
        height: 22
        radius: 4
        color: t.selectNumber > 0 ? theme.accent : "transparent"
        border.width: t.selectNumber > 0 ? 0 : 1.2
        border.color: theme.secondary
        Text {
            anchors.centerIn: parent
            visible: t.selectNumber > 0
            text: t.selectNumber
            color: theme.dark ? "black" : "white"
            font.family: theme.fontFamily
            font.pointSize: theme.pt(t.selectNumber > 99 ? 9 : 12)
            font.weight: Font.DemiBold
        }
    }

    // Text preview: up to 3 lines; search terms highlighted.
    Text {
        id: previewText
        visible: t.kind !== "image" && t.kind !== "files"
        x: t.leftX
        y: 12
        width: t.contentW - (t.hasPicture ? sidePicture.width + 8 : 0)
        height: t.terms.length || t.hasLook ? t.lines * 18 : implicitHeight
        clip: t.terms.length > 0 || t.hasLook
        text: t.terms.length ? panel.highlighted(t.display) : t.hasLook ? (theme.dark ? t.lookDark : t.lookLight) : t.display
        textFormat: t.terms.length || t.hasLook ? Text.RichText : Text.PlainText
        wrapMode: Text.Wrap
        maximumLineCount: 3
        elide: Text.ElideRight
        lineHeight: 18
        lineHeightMode: Text.FixedHeight
        color: theme.text
        font.family: theme.fontFamily
        font.pointSize: theme.pt(13.5)
    }

    // The picture on a tile the AI box put one on.
    Item {
        id: sidePicture
        visible: t.hasPicture
        width: 76
        height: Math.min(76, Math.round(76 / Math.max(0.3, t.aspect)))
        x: t.leftX + t.contentW - width
        y: Math.round((t.height - height) / 2)
        Image {
            id: sideImage
            anchors.fill: parent
            source: t.hasPicture ? t.thumb : ""
            fillMode: Image.PreserveAspectFit
            visible: false
            smooth: true
            mipmap: true
            asynchronous: true
        }
        Rectangle {
            id: sideMask
            anchors.fill: parent
            radius: 4
            visible: false
            layer.enabled: true
        }
        MultiEffect {
            anchors.fill: parent
            source: sideImage
            maskEnabled: true
            maskSource: sideMask
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1.0
        }
    }

    // Image thumbnail with rounded corners.
    Item {
        visible: t.kind === "image"
        readonly property real h: t.height - 16
        readonly property real w0: Math.min(t.contentW * 0.62, h * t.aspect)
        readonly property real ih: Math.min(h, w0 / Math.max(0.01, t.aspect))
        readonly property real iw: ih < w0 / Math.max(0.01, t.aspect) ? ih * t.aspect : w0
        x: t.leftX - 4
        y: Math.round((t.height - ih) / 2)
        width: Math.round(iw)
        height: Math.round(ih)
        Image {
            id: thumbImage
            anchors.fill: parent
            source: t.thumb
            visible: false
            smooth: true
            mipmap: true
            asynchronous: true
        }
        Rectangle {
            id: thumbMask
            anchors.fill: parent
            radius: 4
            visible: false
            layer.enabled: true
        }
        MultiEffect {
            anchors.fill: parent
            source: thumbImage
            maskEnabled: true
            maskSource: thumbMask
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1.0
            visible: t.thumb !== ""
        }
        Text {
            visible: t.thumb === ""
            y: 14 - parent.y
            x: 4
            text: t.label
            color: theme.secondary
            font.family: theme.fontFamily
            font.pointSize: theme.pt(13.5)
        }
    }

    // File icon and names (two names, then "+N more").
    Item {
        visible: t.kind === "files"
        anchors.fill: parent
        Image {
            id: fileIconImage
            visible: t.fileIcon !== ""
            source: t.fileIcon
            x: t.leftX - 2
            y: Math.round(t.height / 2 - 16)
            width: 32
            height: 32
            sourceSize: Qt.size(64, 64)
            smooth: true
        }
        Glyph {
            visible: t.fileIcon === ""
            name: "document"
            size: 32
            color: theme.secondary
            x: t.leftX - 2
            y: Math.round(t.height / 2 - 16)
        }
        Column {
            x: t.leftX - 2 + 32 + 8
            width: t.contentW - 40
            anchors.verticalCenter: parent.verticalCenter
            Repeater {
                model: t.fileText.split("\n")
                Text {
                    required property string modelData
                    width: parent.width
                    height: 18
                    text: modelData
                    elide: Text.ElideMiddle
                    verticalAlignment: Text.AlignVCenter
                    color: theme.text
                    font.family: theme.fontFamily
                    font.pointSize: theme.pt(13.5)
                }
            }
        }
    }

    // Right column: ··· (always), pin (always, filled when pinned), T (hover / focus, when it changes something).
    component Part: Item {
        id: part
        property string glyph
        property real glyphSize: 16
        property string tip
        signal activated()
        width: 30
        height: 28
        Rectangle {
            anchors.fill: parent
            radius: 4
            color: pma.containsMouse && !t.selectMode ? theme.hover : "transparent"
        }
        Glyph {
            anchors.centerIn: parent
            name: part.glyph
            size: part.glyphSize
            color: theme.text
        }
        MouseArea {
            id: pma
            anchors.fill: parent
            hoverEnabled: true
            enabled: !t.selectMode
            onPressed: panel.panelMouseDown("list")
            onClicked: part.activated()
        }
        Tip {
            theme: t.theme
            text: part.tip
            want: pma.containsMouse && !pma.pressed
        }
    }

    Part {
        id: moreButton
        x: t.width - 38
        y: 6
        glyph: "more"
        tip: "More options"
        onActivated: panel.showTileMenu(t, x, y, false)
    }
    Part {
        x: t.width - 38
        y: t.height - 34
        glyph: t.pinned ? "pinFilled" : "pin"
        glyphSize: 15
        tip: t.pinned ? "Unpin item" : "Pin item"
        onActivated: panel.togglePin(t.itemId)
    }
    Part {
        visible: t.showsPlain
        x: t.width - 70
        y: t.height - 34
        glyph: "plainText"
        glyphSize: 14
        tip: "Paste as plain text"
        onActivated: panel.paste([t.itemId], true)
    }

    // Drag handle: reorder within the tile's own section (pinned or history).
    Item {
        visible: t.showsHandle || t.dragging
        x: 0
        y: Math.round(t.height / 2 - 14)
        width: 14
        height: 28
        Glyph {
            anchors.centerIn: parent
            name: "dragHandle"
            size: 12
            sizeY: 16
            color: theme.secondary
        }
        MouseArea {
            id: handle
            anchors.fill: parent
            hoverEnabled: true
            preventStealing: true
            cursorShape: t.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            onPressed: { panel.panelMouseDown("list"); t.dragging = true }
            onPositionChanged: function (m) {
                if (!t.dragging) return
                const p = mapToItem(t.ListView.view.contentItem, m.x, m.y)
                panel.dragTo(t, p.y)
            }
            onReleased: { t.dragging = false; panel.endDrag(t) }
            onCanceled: { t.dragging = false; panel.endDrag(t) }
        }
        Tip {
            theme: t.theme
            text: "Drag to reorder"
            want: handle.containsMouse && !handle.pressed
        }
    }

    // Keyboard focus outline, or the accent outline of the tile the AI box works on (Mac: isWriteSource).
    readonly property bool aiSource: panel.aiActive && panel.aiSourceId === itemId
    Rectangle {
        anchors.fill: parent
        anchors.margins: t.aiSource ? 1.5 : 1
        radius: 8
        color: "transparent"
        border.color: t.aiSource ? theme.accent : theme.focus
        border.width: t.aiSource ? 3 : 2
        visible: (t.focused || t.aiSource) && !t.dragging
    }
}
