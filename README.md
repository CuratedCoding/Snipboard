# SnipBoard

A clipboard history, snipping tool and text extractor in one app, for macOS and Linux.

- **Clipboard:** a floating panel with everything you've copied. Search it, pin items, paste several in order, or paste as plain text.
- **Snips:** capture a rectangle, window, freeform shape or the whole screen, then mark it up, crop it and share it.
- **Text Extractor:** drag over any text on the screen to copy it. It's read on your own computer.
- **AI (optional):** rewrite copied text. On Macs with an Apple chip it uses Apple Intelligence. On Intel Macs and Linux it uses Ollama, LM Studio, any OpenAI-compatible server, or a small built-in model that runs on your computer.

| | Folder | Written in | Version |
|---|---|---|---|
| macOS 14 or later, Apple chip or Intel | [`mac`](mac) | Swift | 2.0.0 |
| Debian 13 with KDE Plasma (X11) | [`linux`](linux) | Rust and Qt 6 | 0.9.3 |

## Install

Download the package for your computer from [Releases](https://github.com/CuratedCoding/Snipboard/releases):

| Your computer | File |
|---|---|
| Mac with an Apple chip (M1 or later) | `SnipBoard-…-Apple-silicon.dmg` |
| Mac with an Intel processor | `SnipBoard-…-Intel.dmg` |
| Debian 13 with KDE Plasma, 64-bit Intel/AMD | `snipboard_…_amd64.deb` |

On a Mac, drag SnipBoard to Applications. The first time you open it, macOS blocks it until you [allow it](mac/README.md#opening-it-the-first-time). On Debian, run `sudo apt install ./snipboard_*.deb` in the folder you downloaded it to.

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
