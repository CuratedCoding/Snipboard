# SnipBoard for Linux

Built and tested on Debian 13 with KDE Plasma 6.3 on X11, on 64-bit Intel/AMD.

## Install

Download the `.deb` from [Releases](https://github.com/CuratedCoding/Snipboard/releases), then run this in the folder it's in:

```bash
sudo apt install ./snipboard_*.deb
```

## Build

You need Rust, `cargo-deb`, a C++ compiler, CMake, the Qt 6 development packages (base, declarative), ONNX Runtime's development package, and Python 3 with PyYAML. Run everything in this folder.

1. Get the text reader's models:

   ```bash
   tools/get-ocr-models.sh
   ```

2. Get llama.cpp, which runs the optional built-in AI model, and build it:

   ```bash
   mkdir -p vendor && curl -L https://github.com/ggml-org/llama.cpp/archive/refs/tags/b13085.tar.gz | tar xz -C vendor
   ```

   ```bash
   tools/build-llama.sh
   ```

3. Build the package:

   ```bash
   QMAKE=qmake6 cargo deb
   ```

Install the `.deb` from `target/debian` with `sudo apt install ./target/debian/snipboard_*.deb`.

## Shortcuts

| Keys | Opens |
|---|---|
| Windows key + Shift + V | Clipboard history |
| Windows key + Shift + S | Snipping toolbar |
| Windows key + Shift + T | Text Extractor |

You can change them, or add a second set, in Settings.

## Tests

`cargo test` runs the unit tests. The scripts in `tools` test the whole app on private virtual displays.
