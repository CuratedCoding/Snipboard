// SnipBoard: KDE's global shortcuts (the kglobalaccel service, over D-Bus): who has one, and changing it.
#pragma once
#include "rust/cxx.h"
#include <cstdint>

namespace snipboard {
struct KdeShortcut;

// The KDE action that has this shortcut (a Qt key with its modifiers). found = false if none has, or it isn't KDE.
KdeShortcut kde_shortcut_holder(std::int32_t key);
// Every shortcut a KDE action has now.
rust::Vec<std::int32_t> kde_action_keys(const KdeShortcut &action);
// Gives a KDE action these shortcuts, as KDE's own Shortcuts settings do: it works at once and is saved by KDE.
bool kde_set_keys(const KdeShortcut &action, rust::Slice<const std::int32_t> keys);
}
