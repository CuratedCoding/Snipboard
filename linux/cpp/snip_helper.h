// SnipBoard: the Qt side of snipping (frozen screen pictures, crops, borders, saving) and the "snip" image
// provider that QML shows them through (image://snip/<id>).
#pragma once
#include "rust/cxx.h"
#include <cstddef>
#include <cstdint>

class QQmlApplicationEngine;

namespace snipboard {
struct SnipScreen;
struct ImageSize;
struct ReadBuf;

void snip_register(QQmlApplicationEngine &engine);
rust::Vec<SnipScreen> snip_grab();
rust::String snip_pixel(std::int32_t screen, double x, double y);
rust::String snip_region(std::int32_t screen, double x, double y, double w, double h, rust::Str mask, rust::Str ink);
rust::String snip_full();
void snip_drop_screens();
void snip_drop(rust::Str id);
bool snip_border(rust::Str id, std::uint32_t px, rust::Str color);
bool snip_png(rust::Str id, ReadBuf &out);
bool snip_save(rust::Str id, rust::Str path);
rust::String snip_load_file(rust::Str path);
rust::String snip_load_png(rust::Slice<const std::uint8_t> png);
bool snip_put_png(rust::Str name, rust::Slice<const std::uint8_t> png);
ImageSize snip_size(rust::Str id);
ImageSize snip_bgr(rust::Str id, ReadBuf &out);
bool snip_ocr_prepare(rust::Slice<const std::uint8_t> bgr, std::uint32_t width, std::uint32_t height, double scale, rust::Str path);
bool grab_keyboard(rust::Str title);
void release_keyboard(rust::Str title);
void open_url(rust::Str url);
// Asks for a folder, starting in `start`, and hands the answer to Rust's folder_picked ("" when cancelled).
void pick_folder(std::uint32_t id, rust::Str title, rust::Str start);
} // namespace snipboard
