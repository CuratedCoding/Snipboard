use cxx_qt_build::{CxxQtBuilder, QmlModule};

fn main() {
    CxxQtBuilder::new_qml_module(QmlModule::new("SnipBoard").qml_files(["qml/main.qml", "qml/Glyph.qml", "qml/Tip.qml", "qml/FullText.qml", "qml/IconButton.qml", "qml/Tile.qml", "qml/FluentMenu.qml", "qml/SearchBox.qml", "qml/ConfirmDialog.qml", "qml/Toggle.qml", "qml/StdButton.qml", "qml/SettingsCard.qml", "qml/ShortcutCard.qml", "qml/SettingsHeader.qml", "qml/SettingsPage.qml", "qml/ClipTheme.qml", "qml/ClipboardView.qml", "qml/FluentTheme.qml", "qml/FluentButton.qml", "qml/ModeToggle.qml", "qml/CaptureBar.qml", "qml/ExtractorBar.qml", "qml/BarGrip.qml", "qml/QuitDialog.qml", "qml/CaptureOverlay.qml", "qml/Snipping.qml", "qml/Toast.qml", "qml/SnipperWindow.qml", "qml/Editor.qml", "qml/AiBox.qml", "qml/TextBox.qml", "qml/ModelSetup.qml", "qml/BuiltinSetup.qml", "qml/PictureSetup.qml", "qml/ActionEditor.qml"]))
        .include_dir("vendor/onnxruntime/include")
        .qt_module("Quick")
        .qt_module("Widgets")
        .qt_module("Network")
        .qt_module("DBus")
        .files(["src/engine.rs", "src/qt_clipboard.rs", "src/snipper.rs", "src/aibridge.rs"])
        .cpp_file("cpp/clipboard_helper.cpp")
        .cpp_file("cpp/snip_helper.cpp")
        .cpp_file("cpp/ai_helper.cpp")
        .cpp_file("cpp/ocr_engine.cpp")
        .cpp_file("cpp/kde_shortcuts.cpp")
        .cpp_file("cpp/format_helper.cpp")
        .build();
    println!("cargo:rerun-if-changed=cpp/clipboard_helper.cpp");
    println!("cargo:rerun-if-changed=cpp/clipboard_helper.h");
    println!("cargo:rerun-if-changed=cpp/snip_helper.cpp");
    println!("cargo:rerun-if-changed=cpp/snip_helper.h");
    println!("cargo:rerun-if-changed=cpp/ai_helper.cpp");
    println!("cargo:rerun-if-changed=cpp/ai_helper.h");
    println!("cargo:rerun-if-changed=cpp/ocr_engine.cpp");
    println!("cargo:rerun-if-changed=cpp/ocr_engine.h");
    println!("cargo:rerun-if-changed=cpp/kde_shortcuts.cpp");
    println!("cargo:rerun-if-changed=cpp/kde_shortcuts.h");
    println!("cargo:rerun-if-changed=cpp/format_helper.cpp");
    println!("cargo:rerun-if-changed=cpp/format_helper.h");
    println!("cargo:rerun-if-changed=packaging/icons");
}
