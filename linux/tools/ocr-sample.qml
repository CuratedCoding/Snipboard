// Known text for the X11 test's Text Extractor checks, at a fixed place on the test display.
import QtQuick
import QtQuick.Window

Window {
    title: "OCR sample"
    flags: Qt.FramelessWindowHint
    x: 600
    y: 100
    width: 560
    height: 460
    visible: true
    color: "white"
    Text { x: 20; y: 20; text: "Invoice 2026 for Linux"; color: "#1A1A1A"; font.family: "Noto Sans"; font.pixelSize: 22 }
    Text { x: 20; y: 70; text: "Contact pat@example.com today"; color: "#1A1A1A"; font.family: "Noto Sans"; font.pixelSize: 22 }
    Text { x: 20; y: 120; text: "Tesseract"; color: "#1A1A1A"; font.family: "Noto Sans"; font.pixelSize: 22 }
    // A small table for Table mode (screen y 420-520).
    Repeater {
        model: [["Item", "Qty", "Price"], ["Blue pens", "4", "2.50"], ["Paper", "", "9.00"]]
        Item {
            required property var modelData
            required property int index
            Text { x: 20; y: 330 + index * 40; text: modelData[0]; color: "#1A1A1A"; font.family: "Noto Sans"; font.pixelSize: 22 }
            Text { x: 260; y: 330 + index * 40; text: modelData[1]; color: "#1A1A1A"; font.family: "Noto Sans"; font.pixelSize: 22 }
            Text { x: 380; y: 330 + index * 40; text: modelData[2]; color: "#1A1A1A"; font.family: "Noto Sans"; font.pixelSize: 22 }
        }
    }
}
