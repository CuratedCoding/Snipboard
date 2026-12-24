#!/bin/bash
# Does installing a new version over an older one keep everything: settings, AI models, endpoints, saved keys, a
# downloaded model, the sign-in entry and clipboard history? On a private display (Xvfb :93) with a home folder made
# for the test. It tests the *installed* /usr/bin/snipboard, so run it in a test system, in three steps:
#   bash tools/upgrade-test.sh make  FOLDER     with the old version installed
#   (install the new version)
#   bash tools/upgrade-test.sh check FOLDER
#   (then reinstall it, remove or purge it and install it again)
#   bash tools/upgrade-test.sh kept  FOLDER     after each of those
# The key is a made-up one, kept in a file instead of KDE Wallet, and is never printed.
set -u
STEP=$1; T=$2; BIG="$2/home/Big drive"
BIN=/usr/bin/snipboard
export HOME=$T/home DISPLAY=:93 QT_QPA_PLATFORM=xcb LANG=C.UTF-8 SNIPBOARD_KEYS_FILE=$T/keys.json
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME
CONF=$HOME/.config/SnipBoard; MODELS=$HOME/.local/share/SnipBoard/Models
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }
model_there() { ! timeout 60 $BIN --ai-ask builtin "$1" shout <<<"hello" 2>&1 | grep -q "isn't downloaded\|can't be found"; }
index() { find "$HOME" -name index.json -path '*SnipBoard*' 2>/dev/null | head -1; }
has() { grep -qF "$1" "$(index)"; }
sums() { (cd "$T" && find home keys.json -type f ! -path '*/.cache/*' -print0 | sort -z | xargs -0 sha256sum); }
key() { xdotool key --clearmodifiers "$@"; sleep 0.6; }
Xvfb :93 -screen 0 1280x900x24 -noreset -nolisten tcp >/dev/null 2>&1 & XVFB=$!
python3 tools/fake-ai.py 18003 --engine vllm --log "$T/server.json" & FAKE=$!
APP= WM=
trap 'kill $APP $FAKE $WM $XVFB 2>/dev/null; pkill -u "$(id -u)" -x xclip 2>/dev/null; wait 2>/dev/null' EXIT
if [ "$STEP" = kept ]; then
    sums >"$T/now"
    check "$(dpkg-query -W -f '${Version}' snipboard) installed, and all $(wc -l <"$T/last") files in the home folder are as they were" "cmp -s $T/last $T/now"
    check "the built-in models are still there to use, in SnipBoard's folder and in a chosen one" "model_there qwen3-1.7b && model_there qwen3.5-0.8b"
    check "the package has no scripts that run when it's installed or removed" "! ls /var/lib/dpkg/info/snipboard.{pre,post}{inst,rm} >/dev/null 2>&1"
    sums >"$T/last"
    echo "$pass passed, $fail failed"
    exit $fail
fi
sleep 1; openbox >/dev/null 2>&1 & WM=$!
sleep 0.5

if [ "$STEP" = make ]; then
    mkdir -p "$CONF" "$MODELS" "$BIG"
    echo '{"theme": "dark", "clipboardTilesShown": 8, "snipMode": "freeform", "clipboardShortcut": "Meta+Shift+X", "askToSaveScreenshots": true}' >"$CONF/settings.json"
    cat >"$CONF/ai.json" <<J
{"version": 1, "profiles": [
  {"id": "srv", "name": "My server", "endpoint": "http://127.0.0.1:18003/v1", "engine": "vllm", "model": "needs-key", "thinking": "off", "backup": true, "hasKey": true},
  {"id": "loc", "name": "Built-in", "endpoint": "", "engine": "builtin", "model": "qwen3-1.7b", "thinking": "off", "backup": true}],
 "modelFolders": {"qwen3.5-0.8b": "$BIG"},
 "actions": [{"id": "a1", "name": "Shout", "prompt": "shout"}]}
J
    echo '{"srv": "secret-key"}' >"$SNIPBOARD_KEYS_FILE"
    # Stand-ins for downloaded models, of another size than the list's (as if a later version had a newer file).
    for f in "$MODELS/Qwen3-1.7B-Q4_K_M.gguf" "$BIG/Qwen3.5-0.8B-Q4_0.gguf"; do (printf GGUF; head -c 3000000 /dev/urandom) >"$f"; done
    $BIN --background >"$T/old.log" 2>&1 & APP=$!
    sleep 3
    printf 'Copied with the old version' | xclip -selection clipboard -t UTF8_STRING; sleep 1
    convert -size 300x200 xc:orange "$T/p.png"; xclip -selection clipboard -t image/png -i "$T/p.png"; sleep 1
    printf 'Newest before the upgrade' | xclip -selection clipboard -t UTF8_STRING; sleep 1
    check "the old version recorded the copies" "has 'Copied with the old version' && has 'Newest before the upgrade' && [ \$(grep -c '\"contentHash\"' '$(index)') = 3 ]"
    $BIN --quit; sleep 2
    grep -c '"contentHash"' "$(index)" >"$T/count"
    sums >"$T/before"
    dpkg-query -W -f '${Version}\n' snipboard | tee "$T/old-version"
    echo "$pass passed, $fail failed; $(wc -l <"$T/before") files"
    exit $fail
fi
echo "$(cat "$T/old-version") -> $(dpkg-query -W -f '${Version}' snipboard)"
check "it's another version" "[ \"\$(cat $T/old-version)\" != \"\$(dpkg-query -W -f '\${Version}' snipboard)\" ]"
sums >"$T/after"
check "installing changed none of the $(wc -l <"$T/before") files in the home folder" "cmp -s $T/before $T/after"
cp "$CONF/settings.json" "$T/settings-before.json"; cp "$CONF/ai.json" "$T/ai-before.json"
$BIN --background >"$T/new.log" 2>&1 & APP=$!
sleep 3
same() { python3 - "$1" "$2" <<'P'
import json, sys
a, b = (json.load(open(f)) for f in sys.argv[1:3])
def kept(x, y):
    if isinstance(x, dict): return isinstance(y, dict) and all(k in y and kept(v, y[k]) for k, v in x.items())
    if isinstance(x, list): return isinstance(y, list) and len(x) == len(y) and all(map(kept, x, y))
    return x == y
sys.exit(0 if kept(a, b) else 1)
P
}
check "the new version starts and keeps every setting" "kill -0 $APP && same $T/settings-before.json $CONF/settings.json"
check "the AI models, endpoints and saved actions are the same" "same $T/ai-before.json $CONF/ai.json"
check "the built-in models are still there to use, in SnipBoard's folder and in a chosen one" "model_there qwen3-1.7b && model_there qwen3.5-0.8b"
check "the saved key and the downloaded models are the same" "diff <(grep -E 'keys.json|gguf' $T/before) <(sums | grep -E 'keys.json|gguf') >/dev/null"
check "the sign-in entry is still there" "grep -q '^Exec=snipboard --background' $HOME/.config/autostart/snipboard.desktop"
check "clipboard history is all there" "has 'Copied with the old version' && has 'Newest before the upgrade' && [ \$(grep -c '\"contentHash\"' '$(index)') = \$(cat $T/count) ]"
# In use: the new version opens the panel with the old shortcut setting, and asks the saved server with the saved key.
key super+shift+x
P=$(xdotool search --onlyvisible --name '^SnipBoard Clipboard$' | head -1)
check "the changed shortcut opens the clipboard" "[ -n \"$P\" ]"
if [ -n "$P" ]; then
    eval "$(xdotool getwindowgeometry --shell "$P")"
    xdotool mousemove $((X + 102)) $((Y + 31)) click 1; sleep 0.8
    xdotool type --delay 40 "make it formal"; key Return
    for i in $(seq 30); do has 'RESULT(make it formal): Newest before the upgrade' && break; sleep 0.3; done
    check "AI works straight away: the saved server answers, with the saved key and nothing to set up again" "has 'RESULT(make it formal): Newest before the upgrade' && grep -q 'Bearer secret-key' $T/server.json"
fi
$BIN --quit; sleep 2
sums >"$T/last"
echo "$pass passed, $fail failed"
[ $fail = 0 ]
