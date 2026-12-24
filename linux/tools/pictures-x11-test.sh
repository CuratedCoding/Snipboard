#!/bin/bash
# Settings > AI > Picture server on a private test display (Xvfb :96 with openbox), against the pretend server in
# tools/fake-ai.py. Never touches the user's screen, settings or KDE Wallet. Run from the linux folder:
#   bash tools/pictures-x11-test.sh
set -u
BIN=${BIN:-target/release/snipboard}
STORE=$(mktemp -d /tmp/snipboard-pictures-XXXX)
OUT=${OUT:-$PWD/target/pictures-x11-test}
mkdir -p "$OUT"; : >"$OUT/fake.json"
export DISPLAY=:96 QT_QPA_PLATFORM=xcb LANG=C.UTF-8 XDG_CONFIG_HOME=$STORE/config SNIPBOARD_KEYS_FILE=$STORE/keys.json
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }
shot() { timeout 10 import -window "$W" "$OUT/$1.png" 2>/dev/null; }
at() { xdotool mousemove --window "$W" "$1" "$2"; sleep 0.2; xdotool click 1; sleep 0.5; }
saved() { python3 -c 'import json,sys; p=json.load(open(sys.argv[1])).get("pictures"); sys.exit(not eval(sys.argv[2]))' "$STORE/ai.json" "$1"; }

Xvfb :96 -noreset -screen 0 1280x900x24 -nolisten tcp >/dev/null 2>&1 &
XVFB=$!
sleep 1
openbox >/dev/null 2>&1 &
WM=$!
python3 tools/fake-ai.py 18436 --engine ollama --log "$OUT/fake.json" &
FAKE=$!
trap 'kill $APP $FAKE $WM $XVFB 2>/dev/null; wait 2>/dev/null; rm -rf "$STORE"' EXIT
$BIN --background --clipboard-store "$STORE" >"$OUT/run.log" 2>&1 &
APP=$!
sleep 2
$BIN --settings --clipboard-store "$STORE" >/dev/null 2>&1; sleep 1.5
W=$(xdotool search --onlyvisible --name '^SnipBoard Settings$' 2>/dev/null | head -1)
[ -n "$W" ] || W=$(xdotool search --onlyvisible --name '^SnipBoard' 2>/dev/null | head -1)
eval "$(xdotool getwindowgeometry --shell "$W")"
echo "window $W at $X,$Y, $WIDTH x $HEIGHT"
xdotool mousemove --window "$W" 30 300; for i in $(seq ${TICKS:-22}); do xdotool click 5; sleep 0.05; done; sleep 1
shot settings
at 444 256; shot added
xdotool type --delay 30 "http://127.0.0.1:18436/v1"; xdotool key Return; sleep 0.3
xdotool type --delay 30 "flux"; xdotool key Return; sleep 0.3
xdotool type --delay 30 "test-key"; sleep 0.3; shot typed
xdotool key Return; sleep 1; shot saved
check "the address and model are saved" "saved 'p[\"endpoint\"] == \"http://127.0.0.1:18436/v1\" and p[\"model\"] == \"flux\"'"
check "the key is kept apart, never in the settings file" "grep -q test-key $STORE/keys.json && ! grep -q test-key $STORE/ai.json"
at 444 256; shot edit
at 76 "${TEST_Y:-404}"
for i in $(seq 20); do grep -q lighthouse "$OUT/fake.json" 2>/dev/null && break; sleep 0.3; done
sleep 1; shot tested
check "Test asks for a picture, with the key" "grep -q 'images/generations' $OUT/fake.json && grep -q 'Bearer test-key' $OUT/fake.json"
xdotool key Escape; sleep 0.5; at 444 256
at 150 "${TEST_Y:-404}"; sleep 0.5; shot removed
check "Remove takes away the server and its key" "saved 'p is None' && ! grep -q test-key $STORE/keys.json"
check "SnipBoard is still running" "kill -0 $APP"
echo "$pass passed, $fail failed. Pictures and logs in $OUT"
[ "$fail" = 0 ]
