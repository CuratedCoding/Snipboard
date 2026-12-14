// SnipBoard: the Qt side of the AI feature: streaming HTTP requests (QNetworkAccessManager) and API keys in
// KDE Wallet (over D-Bus).
#pragma once
#include "rust/cxx.h"
#include <cstdint>

namespace snipboard {
struct WalletResult;

// Starts a request. Every piece of body that arrives, and the end, are handed to Rust's ai_http_event.
// first_ms: how long to wait for the first sign of life (ai_http_activity); silence_ms: how long the reply may then
// go quiet. 0 = no limit.
void ai_http_start(std::uint32_t id, rust::Str method, rust::Str url, rust::Slice<const rust::String> headers,
                   rust::Slice<const std::uint8_t> body, std::uint32_t first_ms, std::uint32_t silence_ms);
// The reply showed real progress (a token): from now on only the silence limit applies, counted from here.
void ai_http_activity(std::uint32_t id);
// Stops a request at once (the connection is closed, so the server stops too). No event follows.
void ai_http_cancel(std::uint32_t id);
// Waits `ms`, then hands ai_http_event(id, 1, -100, 0) to Rust: a pause between checks, on the Qt thread.
void ai_timer(std::uint32_t id, std::uint32_t ms);

// op: "available", "read", "write" or "remove". Keys live in the "SnipBoard" folder of the network wallet.
WalletResult wallet_call(rust::Str op, rust::Str key, rust::Str value);
}
