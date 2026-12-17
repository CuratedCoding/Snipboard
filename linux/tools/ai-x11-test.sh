#!/bin/bash
# The clipboard's AI box on a private test display (Xvfb :97 with openbox), against the pretend Ollama in
# tools/fake-ai.py. The main model's address has nothing behind it, so the backup has to stand in.
# Never touches the user's screen, clipboard, settings or KDE Wallet. Run from the linux folder:
#   bash tools/ai-x11-test.sh
set -u
BIN=${BIN:-target/release/snipboard}
STORE=/tmp/snipboard-ai-x11
OUT=${OUT:-$PWD/target/ai-x11-test}
export DISPLAY=:97 QT_QPA_PLATFORM=xcb LANG=C.UTF-8 XDG_CONFIG_HOME=/tmp/snipboard-ai-x11-config
export SNIPBOARD_KEYS_FILE=/tmp/snipboard-ai-x11-keys.json
rm -rf "$STORE" "$OUT" "$XDG_CONFIG_HOME" "$SNIPBOARD_KEYS_FILE"; mkdir -p "$STORE" "$OUT" "$XDG_CONFIG_HOME"
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }
panel() { xdotool search --onlyvisible --name '^SnipBoard Clipboard$' 2>/dev/null | head -1; }
key() { xdotool key --clearmodifiers "$@"; sleep 0.6; }
has() { grep -q "$1" "$STORE/index.json"; }

Xvfb :97 -screen 0 1280x900x24 -nolisten tcp >/dev/null 2>&1 &
XVFB=$!
sleep 1
openbox >/dev/null 2>&1 &
WM=$!
python3 tools/fake-ai.py 18435 --engine ollama --log "$OUT/fake.json" &
FAKE=$!
APP=
trap 'kill $APP $FAKE $WM $XVFB 2>/dev/null; pkill -u "$(id -u)" -x xclip 2>/dev/null; rm -rf "$STORE" "$XDG_CONFIG_HOME" "$SNIPBOARD_KEYS_FILE"; wait 2>/dev/null' EXIT
cat >"$STORE/ai.json" <<'EOF'
{"profiles": [
  {"id": "main1", "name": "My server (switched off)", "endpoint": "http://127.0.0.1:18998/v1", "engine": "ollama", "model": "qwen3:8b", "thinking": "off", "backup": true},
  {"id": "backup1", "name": "Fake Ollama", "endpoint": "http://127.0.0.1:18435/v1", "engine": "ollama", "model": "fake-model", "thinking": "off", "backup": true}],
 "actions": [{"id": "a1", "name": "Shout", "prompt": "shout"}, {"id": "a2", "name": "Whisper", "prompt": "whisper"}]}
EOF
sleep 1
$BIN --background --clipboard-store "$STORE" >"$OUT/run.log" 2>&1 &
APP=$!
sleep 2
printf 'hello world' | xclip -selection clipboard -t UTF8_STRING; sleep 0.8
check "the copy is recorded" "has 'hello world'"

$BIN --clipboard --clipboard-store "$STORE" >/dev/null 2>&1
sleep 1.2
P=$(panel)
check "the panel opens" "[ -n \"$P\" ]"
if [ -n "$P" ]; then
    eval "$(xdotool getwindowgeometry --shell "$P")"
    xdotool windowactivate --sync "$P" 2>/dev/null; sleep 0.3
    # The AI button is the third in the top row, after Search and Text extractor (x 84..120, y 14..48).
    xdotool mousemove $((X + 102)) $((Y + 31)) click 1; sleep 0.8
    import -window "$P" "$OUT/ai-box.png" 2>/dev/null
    xdotool type --delay 40 "make it formal"; sleep 0.3
    key Return
    for i in $(seq 30); do has 'RESULT(make it formal): hello world' && break; sleep 0.3; done
    check "typing a request and Enter: the answer arrives as a new tile" "has 'RESULT(make it formal): hello world'"
    check "the main model couldn't be reached, so the backup answered (thinking off)" "grep -q '\"model\": \"fake-model\"' $OUT/fake.json && grep -q '\"think\": false' $OUT/fake.json"
    check "the clipboard itself isn't changed by the answer" "[ \"\$(xclip -selection clipboard -o)\" = 'hello world' ]"
    sleep 0.5
    import -window "$P" "$OUT/ai-result.png" 2>/dev/null
    key ctrl+1
    for i in $(seq 30); do has 'RESULT(shout): hello world' && break; sleep 0.3; done
    check "Ctrl+1 runs the first saved action on the same tile" "has 'RESULT(shout): hello world'"
    key Escape
    check "Esc closes the AI box, not the panel" "[ -n \"\$(panel)\" ]"
    key Escape
    check "a second Esc closes the panel" "[ -z \"\$(panel)\" ]"
fi
check "SnipBoard is still running" "kill -0 $APP"
echo "$pass passed, $fail failed. Pictures and logs in $OUT"
[ "$fail" = 0 ]
