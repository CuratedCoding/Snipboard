//! Pasting from the clipboard history into another app (Mac: ClipPaster).
//!
//! For each item: put its saved data back on the clipboard (not recorded again), make sure the app you were using
//! is active again, then send the paste keystroke. Several items are pasted one after another in the order given,
//! never joined together. With no app to paste into, the first item is just put on the clipboard.

use std::sync::mpsc;
use std::time::Duration;

use uuid::Uuid;

use crate::clip::model::ClipKind;
use crate::clip::monitor;
use crate::state;
use crate::x11;

/// Puts an entry back on the clipboard (Qt main thread). Returns its kind, or None if it couldn't.
pub fn restore_item(id: Uuid, plain: bool) -> Option<ClipKind> {
    let (snap, kind, has_plain) = state::with_store(|s| {
        let it = s.item(id)?.clone();
        Some((s.snapshot(&it), it.kind, it.has_plain_text))
    })?;
    monitor::restore(&snap, plain && has_plain).then_some(kind)
}

/// Starts pasting `ids` (called on the Qt main thread, after the panel is hidden).
pub fn paste(ids: Vec<Uuid>, plain: bool) {
    let Some(first) = ids.first().copied() else { return };
    let target = x11::last_external_window();
    if target == 0 {
        restore_item(first, plain);
        return;
    }
    std::thread::spawn(move || {
        x11::activate(target);
        if !x11::wait_active(target, Duration::from_millis(800)) {
            eprintln!("SnipBoard paste: the app to paste into didn't become active");
        }
        let keys = x11::paste_keys_for(target);
        let n = ids.len();
        for (i, id) in ids.into_iter().enumerate() {
            // The clipboard belongs to the Qt main thread: restore there and wait for it.
            let (tx, rx) = mpsc::channel();
            let tx = std::sync::Arc::new(std::sync::Mutex::new(Some(tx)));
            state::for_each_view(move |_obj| {
                if let Some(tx) = tx.lock().unwrap().take() {
                    let _ = tx.send(restore_item(id, plain));
                }
            });
            let Ok(Some(kind)) = rx.recv_timeout(Duration::from_secs(3)) else {
                eprintln!("SnipBoard paste: couldn't put item {} back on the clipboard", i + 1);
                return;
            };
            std::thread::sleep(Duration::from_millis(30));
            x11::wait_modifiers_released(Duration::from_secs(1));
            if !x11::send_paste(keys) {
                eprintln!("SnipBoard paste: couldn't send the paste keystroke");
                return;
            }
            if i + 1 < n {
                let gap = if matches!(kind, ClipKind::Image | ClipKind::Files) { 400 } else { 150 };
                std::thread::sleep(Duration::from_millis(gap));
            }
        }
    });
}
