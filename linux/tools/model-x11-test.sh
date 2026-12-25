#!/bin/bash
# Downloading the built-in model, from Settings to a finished file, on a private test display (Xvfb :92 with openbox):
# the folder picker opens in SnipBoard's own (hidden) models folder, Choose works there, and another folder can be
# picked. Both without a desktop and as in KDE (which has a file dialog of its own; needs plasma-integration).
# The model comes from target/test-models on this computer (the two Qwen3.5 0.8B files of src/builtin.rs), never the
# internet. Never touches the user's screen, settings or models. Run from the linux folder:
#   dbus-run-session -- bash tools/model-x11-test.sh
set -u
BIN=${BIN:-target/release/snipboard}
FILES=target/test-models
OUT=${OUT:-$PWD/target/model-x11-test}
T=/tmp/snipboard-model-x11
MODEL=Qwen3.5-0.8B-Q4_0.gguf; EYES=mmproj-Qwen3.5-0.8B-Q8_0.gguf
[ -f "$FILES/$MODEL" ] && [ -f "$FILES/$EYES" ] || { echo "Skipped: put $MODEL and $EYES in $FILES first."; exit 0; }
rm -rf "$OUT"; mkdir -p "$OUT"
export DISPLAY=:92 QT_QPA_PLATFORM=xcb LANG=C.UTF-8 SNIPBOARD_MODELS_URL=http://127.0.0.1:18092
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME XDG_CURRENT_DESKTOP KDE_FULL_SESSION KDE_SESSION_VERSION
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }
win() { xdotool search --onlyvisible --name "$1" 2>/dev/null | head -1; }
shot() { timeout 10 import -window "$1" "$OUT/$2.png" 2>/dev/null; }
# A click at x,y inside a window (xdotool's Y is a title bar too low under openbox, so it goes by the window).
at() { xdotool mousemove --window "$1" "$2" "$3" click 1; sleep 1; }
Xvfb :92 -screen 0 1280x1000x24 -noreset -nolisten tcp >/dev/null 2>&1 & XVFB=$!
python3 -m http.server 18092 --bind 127.0.0.1 --directory "$FILES" >"$OUT/server.log" 2>&1 & WEB=$!
APP= WM=
trap 'kill $APP $WM $WEB $XVFB 2>/dev/null; rm -rf "$T"; wait 2>/dev/null' EXIT
sleep 1; openbox >/dev/null 2>&1 & WM=$!
start() { $BIN --background >>"$OUT/run-$desk.log" 2>&1 & APP=$!; sleep 3; }
setup() {   # Settings > AI > Built-in model > Set up
    $BIN --settings; sleep 2
    S=$(win '^SnipBoard'); xdotool mousemove --window "$S" 280 300; for i in $(seq 20); do xdotool click 5; done; sleep 1.5
    at "$S" 444 365; M=$(win '^SnipBoard Built-in Model$')
}
pressed() { at "$M" 500 280; D=$(win '^Where should Qwen3.5 0.8B be stored'); }   # Download, next to Qwen3.5 0.8B
done_in() { for i in $(seq 90); do [ -f "$1/$EYES" ] && return 0; sleep 1; done; return 1; }

for desk in none KDE; do
    rm -rf "$T"; mkdir -p "$T/run"; chmod 700 "$T/run"
    export HOME=$T XDG_RUNTIME_DIR=$T/run SNIPBOARD_KEYS_FILE=$T/keys.json
    [ $desk = KDE ] && export XDG_CURRENT_DESKTOP=KDE KDE_FULL_SESSION=true KDE_SESSION_VERSION=6
    OWN=$T/.local/share/SnipBoard/Models; CONF=$T/.config/SnipBoard/ai.json; ELSE="$T/Other models"; mkdir "$ELSE"
    start; setup; pressed
    check "$desk: Download asks where to store the model" "[ -n \"$D\" ]"
    shot "$D" "picker-$desk"
    # Nothing is typed, and nothing is picked in the (empty) list.
    eval "$(xdotool getwindowgeometry --shell "$D")"; at "$D" $((WIDTH - 50)) $((HEIGHT - 58)); shot "$M" "downloading-$desk"
    check "$desk: Choose works at once, and closes the picker" "[ -z \"\$(win '^Where should')\" ]"
    check "$desk: the model downloads into SnipBoard's own hidden folder" "done_in $OWN && cmp -s $OWN/$MODEL $FILES/$MODEL"
    sleep 1; shot "$M" "downloaded-$desk"
    $BIN --quit; sleep 2; start
    check "$desk: it's still there after a restart" "timeout 100 $BIN --ai-ask builtin qwen3.5-0.8b 'Make it shorter' <<<'This is a somewhat long sentence.' 2>/dev/null | grep -q ."
    $BIN --quit; sleep 2; rm -r "$OWN"; start; setup; pressed
    xdotool windowfocus "$D" 2>/dev/null; xdotool key Escape; sleep 0.6
    check "$desk: Esc in the picker downloads nothing" "[ -z \"\$(win '^Where should')\" ] && ! ls $OWN/* >/dev/null 2>&1"
    pressed; xdotool windowfocus "$D" 2>/dev/null; xdotool type --delay 30 "$ELSE"; sleep 0.5
    xdotool key Escape; sleep 0.4      # (closes the list of matching folders, not the picker)
    eval "$(xdotool getwindowgeometry --shell "$D")"; at "$D" $((WIDTH - 50)) $((HEIGHT - 58))
    check "$desk: another folder can be picked, and is remembered" "done_in '$ELSE' && sleep 1 && grep -q '\"qwen3.5-0.8b\": \"$ELSE\"' $CONF"
    $BIN --quit; sleep 2
    check "$desk: nothing in the log" "! grep -v 'system tray\|QThreadStorage\|solid\|D-Bus\|host portal' '$OUT/run-$desk.log' | grep -q ."
done
echo "$pass passed, $fail failed. Pictures and logs in $OUT"
[ $fail = 0 ]
