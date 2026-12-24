// SnipBoard: fonts, formatted text and pictures for the AI box's writing tools.
#pragma once
#include "rust/cxx.h"
#include <cstdint>

namespace snipboard {
struct ImageSize;
struct ReadBuf;

rust::Vec<rust::String> font_families();
rust::String html_runs(rust::Str html);
ImageSize picture_png(rust::Slice<const std::uint8_t> data, std::uint32_t max_pixels, bool flat, ReadBuf &out);
bool draw_svg(rust::Str svg, std::uint32_t side, ReadBuf &out);
}  // namespace snipboard
