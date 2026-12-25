// SnipBoard: runs the PP-OCRv6 text-reading models with ONNX Runtime (Microsoft's build, which SnipBoard
// ships). Only the helper process uses it (src/ppocr.rs); the library is opened there, by its full path, so SnipBoard
// itself doesn't load it and a copy installed on the computer is never used.
#pragma once
#include "rust/cxx.h"
#include <cstdint>

namespace snipboard {
/// Opens the ONNX Runtime at `library` and loads both models (does nothing if they're loaded). Throws with a message if that isn't possible.
void ocr_open(rust::Str library, rust::Str det_path, rust::Str rec_path);
/// Where the text is: `data` is 1×3×h×w; returns a h×w map of "this pixel is text" (0–1).
rust::Vec<float> ocr_detect(rust::Slice<const float> data, std::int32_t h, std::int32_t w);
/// Reads `n` line pictures of 3×48×w each (may run on several threads at once). For each of the n×T steps, the best character's number and its
/// probability, and the probability of its plain letter (`plain[number]`, for letters with accents; else 0).
/// Returns the number of characters the model knows.
std::int32_t ocr_read(rust::Slice<const float> data, std::int32_t n, std::int32_t w, rust::Slice<const std::int32_t> plain,
                      rust::Vec<std::int32_t> &ids, rust::Vec<float> &probs, rust::Vec<float> &plains);
} // namespace snipboard
