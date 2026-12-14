# SnipBoard for macOS

Needs macOS 14 or later, on a Mac with an Apple chip or an Intel processor. On an Apple chip, the AI button also needs macOS 26 or later with Apple Intelligence turned on; without it the button is grayed out. On an Intel Mac, it uses an AI model you set up (see below).

The Intel version is built from the same code, but it hasn't been tested on an Intel Mac yet.

## Install

Get the disk image for your Mac from [Releases](https://github.com/CuratedCoding/Snipboard/releases): **Apple-silicon** for an M1 or later, **Intel** for an Intel Mac. (Apple menu > About This Mac shows which chip you have.) Open it, drag SnipBoard to Applications, then follow [Opening it the first time](#opening-it-the-first-time).

## Shortcuts

| Keys | Opens |
|---|---|
| ⌥ + Shift + V | Clipboard history |
| ⌥ + Shift + S | Snipping toolbar |
| ⌥ + Shift + T | Text Extractor |
| ⌥ + Shift + R | Screen recording |

You can change them in Settings.

## Build

Install Apple's command line tools (`xcode-select --install`) or Xcode, then run this in this folder:

```bash
./make-app.sh
```

It makes `dist/SnipBoard.app` for your Mac, and two installer disk images in `dist`: one for Macs with an Apple chip and one for Intel Macs. To make only one, set `ARCHS="arm64"` or `ARCHS="x86_64"`. The build is signed ad hoc, so macOS may ask for permissions again after each rebuild. To avoid that, sign with a certificate from your keychain:

```bash
SIGN_ID="Your Certificate Name" ./make-app.sh
```

## Opening it the first time

SnipBoard isn't signed with an Apple Developer ID, so macOS blocks a copy that was downloaded or came from another Mac. If you trust it and want to allow it:

1. Drag SnipBoard to Applications and open it. macOS says it can't check the app. Close that message.
2. Open System Settings › Privacy & Security, scroll down to the message about SnipBoard, and click **Open Anyway**.
3. Confirm with your password or Touch ID. You only do this once for each version.

A copy you build yourself isn't blocked.

## Permissions

macOS asks for **Screen Recording** permission the first time you snip. Turn SnipBoard on in System Settings › Privacy & Security, then reopen it. Pasting into other apps needs **Accessibility** permission.

## Check

```bash
.build/release/SnipBoard --clipboard-selftest
```

## AI on Intel Macs

Apple Intelligence doesn't run on Intel Macs, so the Intel version has its own AI features. Set them up in Settings, under AI:

- **A model from a server:** Ollama, LM Studio, llama.cpp, vLLM or any OpenAI-compatible service, on the same Mac, on another computer or online. The text you work on is sent to that server. API keys are kept in your keychain.
- **The built-in model:** a small model that runs on the Mac itself. You choose which one to download (563 MB or 1.28 GB), or use a GGUF file you already have. It takes texts up to about a page.

<img src="../docs/images/mac-intel-ai-settings.png" width="545" alt="The AI section in Settings on an Intel Mac">

In the clipboard's AI box you can pick the model, use your saved actions (⌘1 to ⌘9) and stop an answer with Esc. The Apple chip version doesn't contain any of this code.

The built-in model needs an engine, llama.cpp, which you build once before `make-app.sh`. Save [llama.cpp b13085](https://github.com/ggml-org/llama.cpp/archive/refs/tags/b13085.tar.gz) as `ai-engine/llama.cpp-b13085.tar.gz`, then run:

```bash
./ai-engine/build-engine.sh
```

Without the engine, the app builds and works the same, only without the built-in model.

`tests/ai-test.sh` checks the AI features against a pretend server. It also explains how to try them on a Mac with an Apple chip.
