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

## Installing with one command

Paste this into Terminal. It downloads the newest version for your Mac's chip, checks it, puts it in Applications and opens it. macOS doesn't block a copy installed this way, so you can skip the next section.

```bash
curl -fsSL https://raw.githubusercontent.com/CuratedCoding/Snipboard/main/mac/install.sh | bash
```

[The script](install.sh) is short, if you'd like to read it first. Run it again to update SnipBoard.

## Updating

Install the new version over the old one, with the command or by dragging it to Applications and choosing Replace. Your settings, clipboard history, AI servers and downloaded AI models are kept, because they're stored outside the app.

## Opening it the first time

SnipBoard isn't signed with an Apple Developer ID, so macOS blocks a copy that was downloaded or came from another Mac. If you trust it and want to allow it:

1. Drag SnipBoard to Applications and open it. macOS says it can't check the app. Close that message.
2. Open System Settings › Privacy & Security, scroll down to the message about SnipBoard, and click **Open Anyway**.
3. Confirm with your password or Touch ID. You only do this once for each version.

![A drawing of Privacy & Security in System Settings, with an arrow to the Open Anyway button](../docs/images/mac-open-anyway.svg)

The message is near the bottom of the page, under Security. It's there for about an hour after you tried to open SnipBoard. If it's gone, open SnipBoard again.

A copy you build yourself isn't blocked.

## Permissions

macOS asks for **Screen Recording** permission the first time you snip. Turn SnipBoard on in System Settings › Privacy & Security, then restart it. Pasting into other apps needs **Accessibility** permission. Settings › Permissions in SnipBoard shows what's allowed and opens the right page of System Settings.

If a permission looks on in System Settings but SnipBoard says it isn't allowed, select SnipBoard in that list, remove it with the minus (–) button, and allow it again. This can happen after updating from a version before 2.2.2.

## Check

```bash
.build/release/SnipBoard --clipboard-selftest
```

## Fonts, styles and pictures with AI

Ask the clipboard's AI box for a look, such as "make it Georgia and bold", "underline Saturday" or "turn it into a bulleted list", and the new tile gets it. "Add the last picture I copied" puts a picture on the tile, and you can pick a picture tile and ask about the text in it. Models sometimes get a request wrong, so check the tile before you paste it; your original tile is still there.

## AI on Intel Macs

Apple Intelligence doesn't run on Intel Macs, so the Intel version has its own AI features. Set them up in Settings, under AI:

- **A model from a server:** Ollama, LM Studio, llama.cpp, vLLM or any OpenAI-compatible service, on the same Mac, on another computer or online. The text you work on is sent to that server. API keys are kept in your keychain.
- **The built-in model:** a small model that runs on the Mac itself. You choose which one to download (679 MB or 1.28 GB), or use a GGUF file you already have. It takes texts up to about a page. The smaller one can look at pictures, but makes more mistakes and only does plainly worded changes to fonts and styles.
- **A picture server (optional):** makes new pictures when you ask for one. Any server with OpenAI's `images/generations` address works.

<img src="../docs/images/mac-intel-ai-settings.png" width="545" alt="The AI section in Settings on an Intel Mac">

In the clipboard's AI box you can pick the model, use your saved actions (⌘1 to ⌘9) and stop an answer with Esc. The Apple chip version doesn't contain any of this code.

The built-in model needs an engine, llama.cpp, which you build once before `make-app.sh`. Save [llama.cpp b13085](https://github.com/ggml-org/llama.cpp/archive/refs/tags/b13085.tar.gz) as `ai-engine/llama.cpp-b13085.tar.gz`, then run:

```bash
./ai-engine/build-engine.sh
```

Without the engine, the app builds and works the same, only without the built-in model.

`tests/ai-test.sh` checks the AI features against a pretend server. It also explains how to try them on a Mac with an Apple chip.
