// SnipBoard for Linux.
mod ai;
mod ai_format;
mod ai_run;
mod aibridge;
mod apps;
mod builtin;
mod autostart;
mod clip;
mod engine;
mod format;
mod look;
mod ocr;
mod paste;
mod pictures;
mod placement;
mod kde;
mod ppocr;
mod qt_clipboard;
mod restyle;
mod settings;
mod shortcut;
mod snipper;
mod state;
mod x11;

use std::fs::File;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::Path;

use chrono::Utc;
use cxx_qt_lib::{QQmlApplicationEngine, QString, QUrl};

use clip::model::{Entry, Snapshot, PNG, URI_LIST};
use clip::store::ClipStore;
use qt_clipboard::{ffi, qt_image_info, take_png};

const HELP: &str = "SnipBoard: snips, screenshots and clipboard history.

Usage: snipboard [options]
  (no options)              open the Snipper Interface (starting SnipBoard if it isn't running)
  --snip                    start a snip (the same as Meta+Shift+S)
  --text-extractor          open Text Extractor, to copy the text in an area of the screen (Meta+Shift+T)
  --clipboard               open the clipboard panel (the same as Meta+Shift+V)
  --background              start without opening anything (how SnipBoard starts at login)
  --settings                open Settings
  --quit                    quit the running SnipBoard
  --clipboard-store <dir>   keep the clipboard history and settings in <dir> (for tests)
  --screenshot <file.png>   save a picture of one of SnipBoard's windows with sample content, then quit
  --state <name>            what the screenshot shows: clipboard, clipboard-dark, clipboard-select, clipboard-search,
                            clipboard-ai, clipboard-ai-busy, clipboard-look, settings, settings-clipboard, settings-text,
                            settings-ai, settings-model, settings-builtin, settings-pictures, settings-action, snipper, snipper-modemenu,
                            snipper-delaymenu, snipper-moremenu, snipper-clipboard, editor, editor-compact, editor-text, capture,
                            extractor, toast, quit
  --help                    show this help

Shortcuts (the Windows key is Meta): Meta+Shift+S starts a snip, Meta+Shift+V opens the clipboard panel,
Meta+Shift+T opens Text Extractor. They can be changed in Settings. SnipBoard starts hidden at login and has an icon in the system tray.

AI: the clipboard panel's AI button rewrites a tile's text, changes how it looks, or answers questions about a
picture, with a model set up in Settings > AI (built in, Ollama, LM Studio, vLLM, SGLang, llama.cpp or any
OpenAI-compatible service). Help: /usr/share/snipboard/ai-help.html";

/// The "app" that the AI box's tiles come from.
pub const SOURCE_AI: &str = "snipboard-ai";

/// The tray icon, from the Mac app's icon.
const TRAY_ICONS: &[&[u8]] = &[
    include_bytes!("../packaging/icons/snipboard-16.png"),
    include_bytes!("../packaging/icons/snipboard-22.png"),
    include_bytes!("../packaging/icons/snipboard-24.png"),
    include_bytes!("../packaging/icons/snipboard-32.png"),
    include_bytes!("../packaging/icons/snipboard-48.png"),
    include_bytes!("../packaging/icons/snipboard-64.png"),
];

/// A choice in the tray icon's menu (or a click on the icon).
pub fn tray_action(action: &str) {
    match action {
        "clipboard" => state::for_each_view(|obj| obj.show_requested()),
        "snip" => state::for_each_view(|obj| obj.snip_requested()),
        "main" => state::for_each_view(|obj| obj.main_requested()),
        "text" => state::for_each_view(|obj| obj.extractor_requested()),
        "settings" => open_settings(""),
        "quit" => state::for_each_view(|obj| obj.quit_asked()),
        _ => {}
    }
}

fn open_settings(section: &'static str) {
    state::for_each_view(move |obj| obj.settings_requested(QString::from(section)));
}

/// A global shortcut was pressed.
fn shortcut_pressed(id: &str) {
    match shortcut::base(id) {
        "clipboard" => state::for_each_view(|obj| obj.show_requested()),
        "snip" => state::for_each_view(|obj| obj.snip_requested()),
        "textExtractor" => state::for_each_view(|obj| obj.extractor_requested()),
        _ => {}
    }
}

/// Grabs a global shortcut at start. If another app holds it, Settings and the panel say so.
fn grab_at_start(id: &str, text: &str, default: &str, what: &str) -> shortcut::Combo {
    let combo = shortcut::Combo::parse(text).unwrap_or_else(|| shortcut::Combo::parse(default).unwrap());
    if let Err(e) = x11::grab(id, &combo) {
        eprintln!("SnipBoard: {}: {e}", combo.text());
        let kde = kde::holder(&combo);
        state::set_notice(Some(match &kde {
            Some(t) => format!("{} belongs to {}, so it can't {what}. You can take it over in Settings.", combo.display(), t.owner()),
            None => format!("{} is already used by another app, so it can't {what}. Choose another shortcut in Settings.", combo.display()),
        }));
        state::set_shortcut_problem(id, Some(kde.map(|t| format!("Not working: it belongs to {}.", t.owner())).unwrap_or(e)));
    }
    combo
}

/// The second shortcuts, after all the first ones. One that another app holds is only marked in Settings: the
/// feature still has its first shortcut.
fn grab_seconds_at_start(s: &settings::Settings) {
    for id in shortcut::IDS.map(|i| format!("{i}2")) {
        if let Some(combo) = shortcut::Combo::parse(s.shortcut(&id)) {
            if let Err(e) = x11::grab(&id, &combo) {
                eprintln!("SnipBoard: {}: {e}", combo.text());
                state::set_shortcut_problem(&id, Some(format!("Not working. {e}")));
            }
        }
    }
}

/// Sends a command ("show" or "quit") to a running SnipBoard. False if none is listening.
fn tell_running(socket: &Path, cmd: &str) -> bool {
    match UnixStream::connect(socket) {
        Ok(mut s) => s.write_all(format!("{cmd}\n").as_bytes()).is_ok(),
        Err(_) => false,
    }
}

/// Listens for commands from later starts of SnipBoard: "main" (the Snipper Interface), "show" (the clipboard
/// panel), "snip", "text" (Text Extractor), "settings" and "quit".
fn listen(socket: &Path) {
    let _ = std::fs::remove_file(socket);
    let Ok(listener) = UnixListener::bind(socket) else {
        eprintln!("SnipBoard: can't listen on {}", socket.display());
        return;
    };
    std::thread::spawn(move || {
        for stream in listener.incoming().flatten() {
            let mut line = String::new();
            if BufReader::new(stream).read_line(&mut line).is_err() {
                continue;
            }
            match line.trim() {
                "show" => state::for_each_view(|obj| obj.show_requested()),
                "main" => state::for_each_view(|obj| obj.main_requested()),
                "snip" => state::for_each_view(|obj| obj.snip_requested()),
                "text" => state::for_each_view(|obj| obj.extractor_requested()),
                "settings" => open_settings(""),
                "quit" => state::for_each_view(|obj| obj.quit()),
                _ => {}
            }
        }
    });
}

/// The Mac screenshot mode's example history (never used with the real history).
fn populate_samples(store: &mut ClipStore, state: &str) {
    if state.starts_with("clipboard-look") {
        // Tiles the AI box formatted.
        let picture = take_png(|b| {
            ffi::sample_image_png(b);
            true
        });
        for (text, request, with_picture) in [
            ("Buy milk\nCall the plumber\nBook the dentist", "make it a bulleted list", false),
            ("Meet at the harbour on Saturday at nine", "make it italic, underline Saturday and highlight nine in yellow", true),
            ("The quick brown fox jumps over the lazy dog, then it runs through the long grass, over the hill, past the mill and all the way back home again before anyone notices.", "make it bold and dark blue", false),
            ("Spring launch\nEverything is ready for Friday", "centre it, make the first line a heading and make Friday red", false),
        ] {
            let mut e = restyle::editor(text, None, false, request);
            e.apply_plainly(None);
            if let Some(p) = picture.as_deref().filter(|_| with_picture).and_then(restyle::copied_picture) {
                e.add_picture(p);
            }
            store.add(&e.snapshot(), Some(SOURCE_AI.into()), None, Utc::now(), &qt_image_info);
        }
        return;
    }
    let file = store.root.join("Quarterly report 2026.pdf");
    let _ = std::fs::write(&file, b"%PDF-1.4");
    let uri = format!("file://{}\r\n", file.display().to_string().replace(' ', "%20"));
    let png = take_png(|b| {
        ffi::sample_image_png(b);
        true
    })
    .unwrap_or_default();
    if std::env::var_os("SNIPBOARD_SHOWCASE").is_some() {
        // The README pictures: the same entries as the Mac app's.
        let file = store.root.join("Spring launch budget.pdf");
        let _ = std::fs::write(&file, b"%PDF-1.4");
        let uri = format!("file://{}\r\n", file.display().to_string().replace(' ', "%20"));
        for s in [
            Snapshot::text("Pick up the name badges before 5 pm and email the venue about the projector"),
            Snapshot { entries: vec![Entry { format: URI_LIST.into(), data: uri.into_bytes() }] },
            Snapshot::text("https://www.example.com/spring-launch"),
            Snapshot::text("Order 48217, ready on Friday"),
            Snapshot { entries: vec![Entry { format: PNG.into(), data: png }] },
            Snapshot::text("hey, cant make the meeting tmrw, can we push it to friday? also teh photos are late"),
            Snapshot::text("pat@example.com"),
        ] {
            store.add(&s, None, None, Utc::now(), &qt_image_info);
        }
        if let Some(id) = store.items().iter().find(|i| i.preview == "pat@example.com").map(|i| i.id) {
            store.pin(id);
        }
        return;
    }
    let samples = [
        Snapshot::text("Pick up dry cleaning before 5 pm and email the venue about the projector"),
        Snapshot { entries: vec![Entry { format: URI_LIST.into(), data: uri.into_bytes() }] },
        Snapshot::text("https://www.example.com/articles/windows-clipboard-history"),
        Snapshot { entries: vec![Entry { format: PNG.into(), data: png }] },
        Snapshot::text("4 Tips to Get More Out of the Clipboard: pin the things you paste every day, search instead of scrolling, and paste several items at once in the order you pick them."),
        Snapshot::text("pat@example.com"),
        Snapshot::text("✔︎"),
    ];
    for s in &samples {
        store.add(s, None, None, Utc::now(), &qt_image_info);
    }
    if let Some(id) = store.items().iter().find(|i| i.preview == "pat@example.com").map(|i| i.id) {
        store.pin(id);
    }
}

fn main() {
    let mut opts = state::Options { state: "clipboard".into(), start: "main".into(), ..Default::default() };
    let mut quit = false;
    let mut args = std::env::args().skip(1);
    while let Some(a) = args.next() {
        match a.as_str() {
            "--clipboard-store" => opts.store = args.next().map(Into::into),
            "--screenshot" => opts.screenshot = args.next(),
            "--state" => opts.state = args.next().unwrap_or_default(),
            "--background" => opts.background = true,
            "--quit" => quit = true,
            "--settings" => opts.start = "settings".into(),
            "--snip" => opts.start = "snip".into(),
            "--text-extractor" => opts.start = "text".into(),
            "--clipboard" => opts.start = "clipboard".into(),
            "--ai-detect" | "--ai-ask" | "--ai-format" | "--ai-download" => {
                let mode = match a.as_str() {
                    "--ai-detect" => "detect",
                    "--ai-download" => "download",
                    "--ai-format" => "format",
                    _ => "ask",
                };
                std::process::exit(ai_run::command_line(mode, args.collect()));
            }
            "--format" => std::process::exit(restyle::command(args.collect())),
            "--ai-move-model" => std::process::exit(ai_run::move_command(args.collect())),
            // The text reader's helper process (ppocr.rs).
            "--read-text" => ppocr::helper(),
            "--ocr-test" => {
                let pic = args.next().unwrap_or_default();
                let mode = args.next().unwrap_or_default();
                let technical = args.next().is_some_and(|a| a == "technical");
                ocr::self_test(&pic, &mode, technical);
                return;
            }
            // Added by session managers; SnipBoard asks not to be restored (its autostart entry starts it).
            "-session" | "--session" => {
                args.next();
            }
            "--help" | "-h" => {
                println!("{HELP}");
                return;
            }
            other => {
                eprintln!("Unknown option {other}\n\n{HELP}");
                std::process::exit(2);
            }
        }
    }

    let shot = opts.screenshot.is_some();
    let root = if shot {
        let d = std::env::temp_dir().join(format!("snipboard-shot-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        d
    } else {
        opts.store.clone().unwrap_or_else(ClipStore::default_root)
    };
    if let Err(e) = std::fs::create_dir_all(&root) {
        eprintln!("SnipBoard can't create its history folder {}: {e}", root.display());
        std::process::exit(1);
    }
    let socket = root.join(".socket");
    if quit {
        if !tell_running(&socket, "quit") {
            eprintln!("SnipBoard isn't running.");
        }
        return;
    }

    // One SnipBoard per history folder, so two copies never write the same history.
    let lock = File::create(root.join(".lock")).expect("lock file");
    if lock.try_lock().is_err() {
        let cmd = match opts.start.as_str() {
            "settings" => "settings",
            "snip" => "snip",
            "text" => "text",
            "clipboard" => "show",
            _ => "main",
        };
        if opts.background || !tell_running(&socket, cmd) {
            eprintln!("SnipBoard is already running.");
        }
        return;
    }

    let settings_path = settings::Settings::path(if shot { Some(root.as_path()) } else { opts.store.as_deref() });
    let mut settings = settings::Settings::load(&settings_path);
    if shot {
        settings = settings::Settings::default();
    }
    state::set_settings(settings, settings_path);

    ffi::app_create();
    ffi::app_setup();

    let mut store = ClipStore::open(&root);
    if shot {
        populate_samples(&mut store, &opts.state);
    }
    state::set_store(store);
    if opts.background {
        opts.start = String::new();
    }
    let want_settings = opts.start == "settings";
    state::set_options(opts);

    if !shot {
        ffi::start_clipboard_watch();
        listen(&socket);
        autostart::first_start();
        let watching = x11::start_watcher(shortcut_pressed);
        let s = state::settings();
        let (clip, snip, text) = match watching {
            Ok(()) => (
                grab_at_start("clipboard", &s.clipboard_shortcut, shortcut::DEFAULT_CLIPBOARD, "open the clipboard"),
                grab_at_start("snip", &s.snip_shortcut, shortcut::DEFAULT_SNIP, "start a snip"),
                grab_at_start("textExtractor", &s.text_extractor_shortcut, shortcut::DEFAULT_TEXT_EXTRACTOR, "open Text Extractor"),
            ),
            Err(e) => {
                eprintln!("SnipBoard: {e}");
                for id in shortcut::IDS {
                    state::set_shortcut_problem(id, Some(e.clone()));
                }
                let parse = |t: &str, d: &str| shortcut::Combo::parse(t).unwrap_or_else(|| shortcut::Combo::parse(d).unwrap());
                (
                    parse(&s.clipboard_shortcut, shortcut::DEFAULT_CLIPBOARD),
                    parse(&s.snip_shortcut, shortcut::DEFAULT_SNIP),
                    parse(&s.text_extractor_shortcut, shortcut::DEFAULT_TEXT_EXTRACTOR),
                )
            }
        };
        for png in TRAY_ICONS {
            ffi::tray_icon_add(png);
        }
        grab_seconds_at_start(&s);
        let shown = ffi::tray_start(&clip.text(), &snip.text(), &text.text());
        state::set_tray_shown(shown);
        if !shown {
            eprintln!("SnipBoard: there's no system tray, so no tray icon. Run snipboard --settings for Settings.");
        }
    }

    let mut engine = QQmlApplicationEngine::new();
    if let Some(mut engine) = engine.as_mut() {
        ffi::snip_register(engine.as_mut());
        // The app icon for SnipBoard's own windows (image://snip/appicon).
        ffi::snip_put_png("appicon", TRAY_ICONS[3]);
        ffi::snip_put_png("appicon64", TRAY_ICONS[5]);
        engine.load(&QUrl::from("qrc:/qt/qml/SnipBoard/qml/main.qml"));
    }

    if want_settings && !shot {
        open_settings("");
    }
    ffi::app_exec();
    builtin::shutdown();
    let _ = std::fs::remove_file(&socket);
    if shot {
        let _ = std::fs::remove_dir_all(&root);
    }
    drop(lock);
}
