// An icon drawn from the same 16 x 16 shapes as the Mac app's Glyph (UI/Icons.swift): thin round-capped strokes.
// The delay icons (timer3, timer5, timer10) carry their number inside, as the Mac's drawTimerBadge does.
import QtQuick
import QtQuick.Shapes

Item {
    id: g
    property string name
    property color color: "black"
    property real size: 16
    property real sizeY: size
    width: size
    height: sizeY

    function line(a, b, c, d) { return "M" + a + "," + b + " L" + c + "," + d + " " }
    function poly(pts, close) {
        var s = "M" + pts[0][0] + "," + pts[0][1]
        for (var i = 1; i < pts.length; i++) s += " L" + pts[i][0] + "," + pts[i][1]
        return s + (close ? " Z " : " ")
    }
    function rrect(x, y, w, h, r) {
        return "M" + (x + r) + "," + y + " L" + (x + w - r) + "," + y + " A" + r + "," + r + " 0 0 1 " + (x + w) + "," + (y + r)
             + " L" + (x + w) + "," + (y + h - r) + " A" + r + "," + r + " 0 0 1 " + (x + w - r) + "," + (y + h)
             + " L" + (x + r) + "," + (y + h) + " A" + r + "," + r + " 0 0 1 " + x + "," + (y + h - r)
             + " L" + x + "," + (y + r) + " A" + r + "," + r + " 0 0 1 " + (x + r) + "," + y + " Z "
    }
    function oval(x, y, w, h) {
        var rx = w / 2, ry = h / 2, cx = x + rx, cy = y + ry
        return "M" + (cx - rx) + "," + cy + " A" + rx + "," + ry + " 0 1 0 " + (cx + rx) + "," + cy
             + " A" + rx + "," + ry + " 0 1 0 " + (cx - rx) + "," + cy + " Z "
    }
    function dot(x, y, r) { return oval(x - r, y - r, 2 * r, 2 * r) }

    readonly property var gear: [[14.38, 8.48], [14.08, 10.0], [12.46, 10.25], [11.79, 11.26], [12.18, 12.85], [10.88, 13.71], [9.56, 12.75], [8.37, 12.99], [7.52, 14.38], [6.0, 14.08], [5.75, 12.46], [4.74, 11.79], [3.15, 12.18], [2.29, 10.88], [3.25, 9.56], [3.01, 8.37], [1.62, 7.52], [1.92, 6.0], [3.54, 5.75], [4.21, 4.74], [3.82, 3.15], [5.12, 2.29], [6.44, 3.25], [7.63, 3.01], [8.48, 1.62], [10.0, 1.92], [10.25, 3.54], [11.26, 4.21], [12.85, 3.82], [13.71, 5.12], [12.75, 6.44], [12.99, 7.63]]
    readonly property var pinHead: [[9.6, 1.8], [14.2, 6.4], [12.7, 7.3], [10.2, 9.8], [10.6, 12.6], [9.4, 13.6], [2.4, 6.6], [3.4, 5.4], [6.2, 5.8], [8.7, 3.3]]

    readonly property string timerArc: "M10.75,13.76 A5.5,5.5 0 1 1 13.17,10.88 " + line(6.5, 1.5, 9.5, 1.5) + line(8, 9, 8, 6)
    readonly property var shapes: ({
        more: { s: "", f: dot(3, 8, 1.1) + dot(8, 8, 1.1) + dot(13, 8, 1.1) },
        close: { s: line(3.5, 3.5, 12.5, 12.5) + line(12.5, 3.5, 3.5, 12.5), f: "" },
        search: { s: oval(2, 2, 8.5, 8.5) + line(9.3, 9.3, 14, 14), f: "" },
        copy: { s: rrect(5, 1.5, 8.5, 10.5, 1.5) + poly([[3, 4.5], [2.5, 5.5], [2.5, 12.5], [4, 14.5], [10, 14.5], [11, 13.5]]), f: "" },
        clipboard: { s: rrect(3, 3, 10, 11.5, 1.5) + rrect(5.5, 1.5, 5, 3, 1) + line(5.5, 8, 10.5, 8) + line(5.5, 10.5, 9, 10.5), f: "" },
        pin: { s: poly(pinHead, true) + line(5.9, 10.1, 1.8, 14.2), f: "" },
        pinFilled: { s: poly(pinHead, true) + line(5.9, 10.1, 1.8, 14.2), f: poly(pinHead, true) },
        dragHandle: { s: "", f: dot(6, 4, 0.95) + dot(10, 4, 0.95) + dot(6, 8, 0.95) + dot(10, 8, 0.95) + dot(6, 12, 0.95) + dot(10, 12, 0.95) },
        plainText: { s: line(3.5, 3, 12.5, 3) + line(8, 3, 8, 13.5) + line(6.2, 13.5, 9.8, 13.5), f: "" },
        trash: { s: line(2.5, 4, 13.5, 4) + poly([[6, 4], [6, 2.3], [10, 2.3], [10, 4]]) + poly([[3.8, 4], [4.7, 13.7], [11.3, 13.7], [12.2, 4]])
                    + line(6.8, 6.6, 7, 11.2) + line(9.2, 6.6, 9, 11.2), f: "" },
        sendToTop: { s: line(3, 2.5, 13, 2.5) + poly([[4.5, 9], [8, 5.5], [11.5, 9]]) + line(8, 5.5, 8, 14), f: "" },
        selectMode: { s: rrect(2, 2, 12, 12, 2) + poly([[4.8, 8.2], [7, 10.4], [11.4, 6]]), f: "" },
        check: { s: poly([[3, 8.5], [6.5, 12], [13, 4.5]]), f: "" },
        document: { s: poly([[3.5, 1.5], [9.5, 1.5], [12.5, 4.5], [12.5, 14.5], [3.5, 14.5]], true) + poly([[9.5, 1.5], [9.5, 4.5], [12.5, 4.5]]), f: "" },
        power: { s: line(8, 1.8, 8, 7.5) + "M5,3.6 A5.6,5.6 0 1,0 11,3.6 ", f: "" },
        settings: { s: poly(gear, true) + oval(5.8, 5.8, 4.4, 4.4), f: "" },
        chevronDown: { s: poly([[3.5, 6], [8, 10.5], [12.5, 6]]), f: "" },
        chevronUp: { s: poly([[3.5, 10], [8, 5.5], [12.5, 10]]), f: "" },
        // AI (Mac: Glyph.intelligence): sparkles, a large four-point star and a small one.
        intelligence: { s: poly([[7, 2], [8.4, 6.6], [13, 8], [8.4, 9.4], [7, 14], [5.6, 9.4], [1, 8], [5.6, 6.6]], true)
                          + poly([[12.5, 1], [13.1, 2.9], [15, 3.5], [13.1, 4.1], [12.5, 6], [11.9, 4.1], [10, 3.5], [11.9, 2.9]], true), f: "" },
        // Send (the AI box), stop (cancel a request), a saved action (lightning) and help.
        send: { s: poly([[2, 2.5], [14, 8], [2, 13.5], [4.5, 8]], true) + line(4.5, 8, 9, 8), f: "" },
        stop: { s: "", f: rrect(4, 4, 8, 8, 1.5) },
        bolt: { s: poly([[9.5, 1.5], [3.5, 9], [7.5, 9], [6.5, 14.5], [12.5, 7], [8.5, 7]], true), f: "" },
        help: { s: oval(1.5, 1.5, 13, 13) + "M6,6.2 A2,2 0 1 1 8.6,8 C8,8.3 8,8.8 8,9.6 ", f: dot(8, 11.7, 0.9) },
        edit: { s: poly([[10.5, 2.5], [13.5, 5.5], [5.5, 13.5], [2, 14], [2.5, 10.5]], true) + line(9, 4, 12, 7), f: "" },
        arrowUp: { s: poly([[4, 7], [8, 3], [12, 7]]) + line(8, 3, 8, 13), f: "" },
        arrowDown: { s: poly([[4, 9], [8, 13], [12, 9]]) + line(8, 3, 8, 13), f: "" },
        star: { s: poly([[8, 1.8], [9.8, 5.9], [14.2, 6.3], [10.9, 9.2], [11.9, 13.6], [8, 11.3], [4.1, 13.6], [5.1, 9.2], [1.8, 6.3], [6.2, 5.9]], true), f: "" },
        add: { s: line(8, 2.5, 8, 13.5) + line(2.5, 8, 13.5, 8), f: "" },
        camera: { s: rrect(1.5, 4, 13, 9.5, 2) + poly([[5.2, 4], [6.2, 2.5], [9.8, 2.5], [10.8, 4]]) + oval(5.5, 6.2, 5, 5), f: "" },
        video: { s: rrect(1.5, 4, 9, 8, 1.8) + poly([[10.5, 7], [14.5, 4.8], [14.5, 11.2], [10.5, 9]], true), f: "" },
        rectSnip: { s: poly([[9.5, 12.5], [3.5, 12.5], [2.5, 11.5], [2.5, 4.5], [3.5, 3.5], [12.5, 3.5], [13.5, 4.5], [13.5, 9]]) + line(12, 10.5, 12, 15) + line(9.8, 12.8, 14.2, 12.8), f: "" },
        windowSnip: { s: rrect(2.5, 3, 11, 10, 1.5) + line(2.5, 5.8, 13.5, 5.8) + line(11.5, 10, 11.5, 14.5) + line(9.3, 12.2, 13.7, 12.2), f: "" },
        fullscreenSnip: { s: rrect(1.5, 3, 13, 10, 1.5) + poly([[4, 7], [4, 5.5], [5.5, 5.5]]) + poly([[10.5, 5.5], [12, 5.5], [12, 7]]) + poly([[4, 9], [4, 10.5], [5.5, 10.5]]) + poly([[10.5, 10.5], [12, 10.5], [12, 9]]), f: "" },
        freeformSnip: { s: "M9,12.5 C4,14 1,10 2.5,6.5 C4,3 8,1.5 11,3 C14,4.5 14.5,7 13.5,9 " + line(12, 10.5, 12, 15) + line(9.8, 12.8, 14.2, 12.8), f: "" },
        timerOff: { s: "M10.75,4.24 A5.5,5.5 0 1 1 6.12,3.83 " + line(6.5, 1.5, 9.5, 1.5) + line(8, 9, 8, 6) + line(2, 2.5, 14, 15), f: "" },
        timer3: { s: timerArc, f: "" },
        timer5: { s: timerArc, f: "" },
        timer10: { s: timerArc, f: "" },
        ocr: { s: poly([[2, 5], [2, 3.5], [3.5, 2], [5, 2]]) + poly([[11, 2], [12.5, 2], [14, 3.5], [14, 5]]) + poly([[2, 11], [2, 12.5], [3.5, 14], [5, 14]]) + poly([[11, 14], [12.5, 14], [14, 12.5], [14, 11]]) + line(5, 5.5, 11, 5.5) + line(5, 8, 11, 8) + line(5, 10.5, 9, 10.5), f: "" },
        textActions: { s: poly([[2, 5], [2, 3.5], [3.5, 2], [5, 2]]) + poly([[11, 2], [12.5, 2], [14, 3.5], [14, 5]]) + poly([[2, 11], [2, 12.5], [3.5, 14], [5, 14]]) + poly([[11, 14], [12.5, 14], [14, 12.5], [14, 11]]) + poly([[5.5, 11], [8, 5], [10.5, 11]]) + line(6.4, 9, 9.6, 9), f: "" },
        folderOpen: { s: poly([[1.5, 12.5], [1.5, 4], [2.5, 3], [6, 3], [7.5, 4.5], [12, 4.5], [13, 5.5], [13, 7]]) + poly([[1.5, 12.5], [3.6, 7.5], [4.6, 7], [14.5, 7], [12.5, 12.5], [1.5, 12.5]], true), f: "" },
        back: { s: line(2.5, 8, 14, 8) + poly([[7.5, 3], [2.5, 8], [7.5, 13]]), f: "" },
        pen: { s: poly([[2.5, 13.5], [3.2, 10.5], [11, 2.7], [13.3, 5], [5.5, 12.8], [2.5, 13.5]], true) + line(9.6, 4.1, 11.9, 6.4), f: "" },
        highlighter: { s: poly([[4, 10], [10.5, 2.5], [14, 5.5], [7, 12.5], [4, 10]], true) + poly([[4, 10], [2.5, 13.5], [5.5, 13.5], [7, 12.5]]), f: "" },
        eraser: { s: poly([[6, 13.5], [2.5, 10], [9.5, 3], [14, 7.5], [8, 13.5], [6, 13.5]], true) + line(5.5, 7, 10, 11.5) + line(8, 13.5, 14, 13.5), f: "" },
        shapes: { s: oval(1.5, 1.5, 7.5, 7.5) + rrect(6.5, 6.5, 8, 8, 1.2), f: "" },
        text: { s: line(3, 3, 13, 3) + line(8, 3, 8, 13.5) + line(6, 13.5, 10, 13.5) + line(3, 3, 3, 4.5) + line(13, 3, 13, 4.5), f: "" },
        crop: { s: poly([[4, 1.5], [4, 12], [14.5, 12]]) + poly([[1.5, 4], [12, 4], [12, 14.5]]), f: "" },
        undo: { s: poly([[5.5, 2.5], [2.5, 5.5], [5.5, 8.5]]) + "M2.5,5.5 C2.5,5.5 14,4 13.5,9.5 C13.2,12.5 10.5,13.5 8,13.5 ", f: "" },
        redo: { s: poly([[10.5, 2.5], [13.5, 5.5], [10.5, 8.5]]) + "M13.5,5.5 C13.5,5.5 2,4 2.5,9.5 C2.8,12.5 5.5,13.5 8,13.5 ", f: "" },
        save: { s: poly([[2.5, 13.5], [2.5, 3.5], [3.5, 2.5], [11, 2.5], [13.5, 5], [13.5, 12.5], [12.5, 13.5], [2.5, 13.5]], true) + poly([[5, 2.5], [5, 5.5], [10, 5.5], [10, 2.5]]) + rrect(4.5, 8.5, 7, 5, 0.5), f: "" },
        share: { s: poly([[9.5, 2], [14, 6], [9.5, 10]]) + "M14,6 C14,6 5,4.5 3.5,13 ", f: "" },
        zoom: { s: oval(2, 2, 9, 9) + line(9.6, 9.6, 14, 14) + line(6.5, 4.5, 6.5, 8.5) + line(4.5, 6.5, 8.5, 6.5), f: "" },
        print: { s: poly([[4, 5], [4, 2], [12, 2], [12, 5]]) + rrect(1.5, 5, 13, 6.5, 1.5) + rrect(4, 9, 8, 5.5, 0.5), f: "" },
        pictures: { s: rrect(1.5, 2.5, 13, 11, 1.5) + poly([[1.5, 11.5], [5.5, 7.5], [9.5, 11.5]]) + poly([[8, 10], [10.5, 7.5], [14.5, 11.5]]) + oval(10, 4.5, 2, 2), f: "" },
        quickMarkup: { s: poly([[8, 13.5], [3, 13.5], [1.5, 12], [1.5, 3.5], [3, 2], [12.5, 2], [14, 3.5], [14, 7]]) + poly([[1.5, 10.5], [4.5, 7.5], [7, 10]]) + oval(9.5, 4, 2, 2) + poly([[9, 14.5], [9.4, 12.6], [13.5, 8.5], [15, 10], [10.9, 14.1], [9, 14.5]], true), f: "" },
        colorPicker: { s: poly([[2, 14], [2.5, 11.5], [8.5, 5.5], [10.5, 7.5], [4.5, 13.5], [2, 14]], true) + poly([[7.3, 4.3], [11.7, 8.7]]) + "M9.4,6.6 C9.4,6.6 12,4 12,4 " + oval(10.3, 1.8, 3.9, 3.9), f: "" },
        cancel: { s: line(3.5, 3.5, 12.5, 12.5) + line(12.5, 3.5, 3.5, 12.5), f: "" },
        stop: { s: rrect(3.5, 3.5, 9, 9, 1.5), f: "" },
        singleLine: { s: line(2, 8, 14, 8) + poly([[11.5, 5.5], [14, 8], [11.5, 10.5]]) + line(2, 4, 2, 12), f: "" },
        table: { s: rrect(1.5, 2.5, 13, 11, 1.5) + line(1.5, 6, 14.5, 6) + line(1.5, 9.8, 14.5, 9.8) + line(6, 2.5, 6, 13.5), f: "" },
        language: { s: oval(2, 2, 12, 12) + line(2, 8, 14, 8) + oval(5.2, 2, 5.6, 12), f: "" },
        line: { s: line(3, 13, 13, 3), f: "" },
        arrow: { s: line(3, 13, 13, 3) + poly([[7, 3], [13, 3], [13, 9]]), f: "" },
        rectangle: { s: rrect(2.5, 3.5, 11, 9, 0.5), f: "" },
        oval: { s: oval(2, 3.5, 12, 9), f: "" }
    })
    readonly property var d: shapes[name] || { s: "", f: "" }

    Shape {
        width: 16
        height: 16
        transform: Scale { xScale: g.size / 16; yScale: g.sizeY / 16 }
        layer.enabled: true
        layer.samples: 8
        layer.smooth: true
        ShapePath {
            strokeColor: g.d.s ? g.color : "transparent"
            strokeWidth: 16 / g.size
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: g.d.s || "M0,0" }
        }
        ShapePath {
            strokeColor: "transparent"
            fillColor: g.d.f ? g.color : "transparent"
            PathSvg { path: g.d.f || "M0,0" }
        }
    }
    Text {
        readonly property string badge: g.name === "timer3" ? "3" : g.name === "timer5" ? "5" : g.name === "timer10" ? "10" : ""
        visible: badge !== ""
        text: badge
        color: g.color
        font.pixelSize: Math.max(5, Math.round(g.size * 0.45))
        font.weight: Font.DemiBold
        x: Math.round(g.size / 2 - implicitWidth / 2)
        y: Math.round(g.sizeY * 0.56 - implicitHeight / 2)
    }
}
