# SnipBoard

A clipboard history, snipping tool and text extractor in one app, for macOS and Linux.

- **Clipboard:** a floating panel with everything you've copied. Search it, pin items, paste several in order, or paste as plain text.
- **Snips:** capture a rectangle, window, freeform shape or the whole screen, then mark it up, crop it and share it. On the Mac, a Scrolling snip keeps capturing while a page scrolls, for pages taller than the screen.
- **Text Extractor:** drag over any text on the screen to copy it. It's read on your own computer.
- **AI (optional):** rewrite copied text, change its fonts and styles, make lists, put a picture on it, or answer questions about the text in a copied picture. On Macs with an Apple chip it uses Apple Intelligence. On Intel Macs and Linux it uses Ollama, LM Studio, any OpenAI-compatible server, or a small built-in model that runs on your computer.

![The SnipBoard window on a Mac desktop, ready to start a snip](docs/images/mac-window.webp)

## What it looks like

### Taking a snip

![Taking a snip: the screen dims, and the part you drag over stays bright](docs/images/mac-snip.png)

### Clipboard

<p>
<img src="docs/images/mac-clipboard.png" width="32%" alt="The clipboard panel with text, a picture, a link and a file">
<img src="docs/images/mac-clipboard-dark.png" width="32%" alt="The clipboard panel in dark mode">
<img src="docs/images/mac-clipboard-select.png" width="32%" alt="Picking several items, numbered in the order they will be pasted">
</p>

Light and dark, and picking several items to paste in the order you choose.

### Marking up a snip

![The editor, with a highlighted title, a red box, an arrow and a note on a chart](docs/images/mac-editor.png)

### Text Extractor

![Dragging over a paragraph on the screen to copy its text](docs/images/mac-text-extractor.png)

### AI

<p>
<img src="docs/images/mac-ai.png" width="32%" alt="The AI box on a Mac with an Apple chip">
<img src="docs/images/mac-intel-ai.png" width="32%" alt="The AI box on an Intel Mac, with a model picker and saved actions">
<img src="docs/images/linux-ai.png" width="32%" alt="The AI box on Linux, with a model picker and numbered actions">
</p>

On a Mac with an Apple chip, on an Intel Mac, and on Linux.

Apart from the first one, the pictures are drawn by the app itself, with made-up contents.

## Versions

| | Folder | Written in | Version |
|---|---|---|---|
| macOS 14 or later, Apple chip or Intel | [`mac`](mac) | Swift | 2.3.2 |
| Debian 13 with KDE Plasma (X11) | [`linux`](linux) | Rust and Qt 6 | 0.10.3 |

## Install

Download the package for your computer from [Releases](https://github.com/CuratedCoding/Snipboard/releases):

| Your computer | File |
|---|---|
| Mac with an Apple chip (M1 or later) | `SnipBoard-…-Apple-silicon.dmg` |
| Mac with an Intel processor | `SnipBoard-…-Intel.dmg` |
| Debian 13 with KDE Plasma, 64-bit Intel/AMD | `snipboard_…_amd64.deb` |

On a Mac, you can also install or update it with one command in Terminal, which picks the right file and skips the macOS block ([what it does](mac/README.md#installing-with-one-command)):

```bash
curl -fsSL https://raw.githubusercontent.com/CuratedCoding/Snipboard/main/mac/install.sh | bash
```

Otherwise, drag SnipBoard to Applications. The first time you open it, macOS blocks it until you [allow it](mac/README.md#opening-it-the-first-time). On Debian, run `sudo apt install ./snipboard_*.deb` in the folder you downloaded it to.

The Linux version hasn't been tested on other distributions, desktops or Wayland yet. Each folder's README explains how to build it.

## License

SnipBoard is free software: you can redistribute it and/or modify it under the terms of the [GNU General Public License](LICENSE), version 3 or (at your option) any later version. It comes with no warranty.

Copyright (C) 2026 CuratedCoding

## Credits

- **Text Extractor** is adapted from [Microsoft PowerToys](https://github.com/microsoft/PowerToys) (MIT License).
- The snipping tools follow the look and behaviour of the Windows Snipping Tool, and the AI box on Linux and Intel Macs is inspired by PowerToys Advanced Paste.
- The built-in AI model on Linux and Intel Macs runs on llama.cpp.
- The Linux version also builds on Qt, CXX-Qt, PaddleOCR, RapidOCR, ONNX Runtime and Tesseract.

Full notices are in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

SnipBoard is an independent project. It is not affiliated with, sponsored by or endorsed by Microsoft, Apple or the other projects named here. Their names are trademarks of their owners.
