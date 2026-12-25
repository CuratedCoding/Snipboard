#!/bin/bash
# Checks how the text reader runs: with SnipBoard's own ONNX Runtime and no other, without Microsoft's usage reports,
# and with a clear message (not Tesseract's guess) when the library is missing.
#   reader-test.sh <picture with text> <words that must be read>       BIN=/usr/bin/snipboard tests the installed one
# Needs: strace. (Tesseract is still asked which languages it has; only a reading, which ends in "tsv", counts.)
set -u
cd "$(dirname "$0")/.."
BIN=${BIN:-target/release/snipboard}; PIC=$1; WORDS=$2
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HOME=$T/home XDG_RUNTIME_DIR=$T/run QT_QPA_PLATFORM=offscreen LANG=C.UTF-8
unset XDG_CONFIG_HOME XDG_CACHE_HOME ORT_DISABLE_TELEMETRY; mkdir -p "$HOME" "$XDG_RUNTIME_DIR"; chmod 700 "$XDG_RUNTIME_DIR"
if [ "$BIN" = /usr/bin/snipboard ]; then WANT=/usr/lib/snipboard/onnxruntime/libonnxruntime.so.1
else export SNIPBOARD_OCR_MODELS=$PWD/vendor/ppocr SNIPBOARD_ORT_DIR=$PWD/vendor/onnxruntime/lib; WANT=$SNIPBOARD_ORT_DIR/libonnxruntime.so.1; fi
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); echo "PASS: $1"; else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

strace -f -e trace=%file,%network,execve -o "$T/trace" "$BIN" --ocr-test "$PIC" >"$T/out" 2>"$T/err"
check "the picture is read ($(grep -o '"text".*' "$T/out" | head -c 70))" "grep -q '$WORDS' $T/out"
LIBS=$(grep -E 'open(at)?\(.*libonnxruntime[^"]*"' "$T/trace" | grep -v ENOENT | grep -oE '/[^"]*libonnxruntime[^"]*' | sort -u)
check "with SnipBoard's own ONNX Runtime, and no other ($LIBS)" "[ '$LIBS' = '$WANT' ]"
check "without Tesseract" "! grep -q 'execve(.*tesseract.*tsv' $T/trace"
check "nothing goes to the network" "! grep -E '(socket|connect)\(' $T/trace | grep -qv AF_UNIX"
check "no usage reports or device number are kept" "[ -z \"\$(find $T/home -ipath '*microsoft*' -o -name '*onnxruntime*')\" ] && ! grep -qi 'deviceid' $T/trace"
SNIPBOARD_ORT_DIR=$T/none strace -f -e trace=execve -o "$T/trace2" "$BIN" --ocr-test "$PIC" >"$T/out2" 2>"$T/err2"
check "without the library it says so ($(grep -oh "SnipBoard's text reader[^\"]*" "$T/out2" "$T/err2" | head -1))" "grep -qh \"Reinstall SnipBoard\" $T/out2 $T/err2"
check "and Tesseract doesn't read instead" "! grep -q 'execve(.*tesseract.*tsv' $T/trace2 && ! grep -q '$WORDS' $T/out2"
echo "$pass passed, $fail failed"; [ $fail = 0 ]
