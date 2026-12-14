// SnipBoard: the Qt side of the clipboard engine (reading, writing, watching, thumbnails).
#pragma once
#include "rust/cxx.h"
#include <cstddef>
#include <cstdint>

namespace snipboard {
struct MimeEntry;
struct ImageSize;
struct ReadBuf;
struct ScreenGeom;
struct Point2;

void app_create();
int app_exec();
void tray_icon_add(rust::Slice<const std::uint8_t> png);
bool tray_start(rust::Str clipboard_shortcut, rust::Str snip_shortcut, rust::Str text_shortcut);
void tray_set_shortcut(rust::Str id, rust::Str shortcut);
void copy_text(rust::Str text);
rust::String qt_version();
void app_setup();
void start_clipboard_watch();
bool clipboard_owned();
rust::Vec<rust::String> clipboard_formats();
bool read_clipboard(ReadBuf &buf, std::size_t max_bytes);
bool write_clipboard(rust::Slice<const MimeEntry> entries);
ImageSize image_info(rust::Slice<const std::uint8_t> data, std::uint32_t max_pixels, ReadBuf &thumb);
rust::Vec<ScreenGeom> screens();
Point2 cursor_pos();
double device_pixel_ratio();
std::uint64_t window_id(rust::Str title);
void app_quit();
bool file_icon_png(rust::Str path, bool multiple, std::uint32_t size, ReadBuf &out);
void sample_image_png(ReadBuf &out);
} // namespace snipboard
