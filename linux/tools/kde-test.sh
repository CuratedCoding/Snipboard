#!/bin/bash
# The parts that depend on KDE, with KDE's own window manager and shortcut service on a private display (Xvfb :96):
# minimizing the Snipper Interface leaves the clipboard panel open, and Meta+V can be taken from KDE and given back.
# Never touches the user's screen, session or settings. Run from the linux folder:
#   bash tools/kde-test.sh
# Needs: kwin-x11 kglobalacceld dbus-daemon dbus-bin systemd (for busctl)
set -u
if [ -z "${SB_KDE_TEST:-}" ]; then exec env SB_KDE_TEST=1 dbus-run-session -- bash "$0" "$@"; fi
BIN=${BIN:-target/release/snipboard}
T=$(mktemp -d /tmp/snipboard-kde-test.XXXXXX)
OUT=${OUT:-$PWD/target/kde-test}; rm -rf "$OUT"; mkdir -p "$OUT"
STORE=$T/store
export HOME=$T XDG_CONFIG_HOME=$T/config XDG_CACHE_HOME=$T/cache XDG_DATA_HOME=$T/data XDG_RUNTIME_DIR=$T/run
export DISPLAY=:96 QT_QPA_PLATFORM=xcb LANG=C.UTF-8 XDG_CURRENT_DESKTOP=KDE XDG_SESSION_TYPE=x11 KDE_FULL_SESSION=true
export SNIPBOARD_OCR_MODELS=${SNIPBOARD_OCR_MODELS:-$PWD/vendor/ppocr}
mkdir -p "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_RUNTIME_DIR"; chmod 700 "$XDG_RUNTIME_DIR"
# No compositing and no effects: only the window handling matters here, and Xvfb has no graphics card.
printf '[Compositing]\nEnabled=false\n[Plugins]\noverviewEnabled=false\n' >"$XDG_CONFIG_HOME/kwinrc"
export KWIN_COMPOSE=N
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }
win() { xdotool search --onlyvisible --name "$1" 2>/dev/null | head -1; }
# On screen and not minimized.
shown() { [ -n "$(win "$1")" ]; }
panel() { win '^SnipBoard Clipboard$'; }
mainwin() { win '^SnipBoard$'; }
key() { xdotool key --clearmodifiers "$@"; sleep 0.8; }
sb() { $BIN "$@" --clipboard-store "$STORE" >/dev/null 2>&1; sleep 1.2; }
Xvfb :96 -screen 0 1280x900x24 -nolisten tcp >/dev/null 2>&1 & XVFB=$!
APP= KWIN= KGA=
trap 'kill $APP $KGA $KWIN 2>/dev/null; sleep 0.5; kill $XVFB 2>/dev/null; rm -rf "$T"; wait 2>/dev/null' EXIT
sleep 1
$(ls /usr/lib/*/libexec/kglobalacceld) >"$OUT/kglobalaccel.log" 2>&1 & KGA=$!
kwin_x11 >"$OUT/kwin.log" 2>&1 & KWIN=$!
for i in $(seq 60); do xprop -root _NET_SUPPORTING_WM_CHECK 2>/dev/null | grep -q 0x && break; sleep 0.5; done
sleep 1
check "KDE's window manager runs" "xprop -root _NET_SUPPORTING_WM_CHECK | grep -q 0x"
/usr/lib/qt6/bin/qml tools/ocr-sample.qml >/dev/null 2>&1 & OTHER=$!
sleep 1.5
printf 'A line of text' | xclip -selection clipboard
$BIN --background --clipboard-store "$STORE" >"$OUT/run.log" 2>&1 & APP=$!
sleep 3

# ---- Minimizing ----
sb
check "the Snipper Interface opens" "shown '^SnipBoard$'"
M=$(mainwin)
sb --clipboard
P=$(panel)
check "the clipboard panel opens beside it" "shown '^SnipBoard Clipboard$'"
echo "      panel: $(xprop -id "$P" WM_TRANSIENT_FOR _NET_WM_STATE | tr '\n' ' ')"
xdotool windowminimize "$M"; sleep 1
check "minimizing the Snipper Interface from the task bar leaves the panel" "shown '^SnipBoard Clipboard$' && ! shown '^SnipBoard$'"
sb; sb --clipboard
xdotool windowactivate --sync "$M"; sleep 0.15; xdotool windowminimize "$M"; sleep 1
check "minimizing it with its own button (which takes the keyboard first) leaves the panel" "shown '^SnipBoard Clipboard$' && ! shown '^SnipBoard$'"
[ -n "${MINIMIZE_ONLY:-}" ] && { echo "$pass passed, $fail failed"; exit; }

# ---- Taking Meta+V over from KDE ----
kga() { busctl --user call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel "$@" 2>&1; }
holder() { kga getGlobalShortcutsByKey i "$1"; }
KLIPPER=(plasmashell show-on-mouse-pos plasmashell "Show Clipboard Items at Mouse Position")
SPECT=(spectacle _launch Spectacle Spectacle)
METAV=268435542 METASHIFTS=301989971 OTHERKEY=402653270     # Meta+V, Meta+Shift+S, Meta+Alt+V
shot() { import -window root "$OUT/$1.png" 2>/dev/null; }
sb --quit; sleep 1; wait $APP 2>/dev/null
kga doRegister as 4 "${KLIPPER[@]}" >/dev/null; kga setShortcut asaiu 4 "${KLIPPER[@]}" 2 $METAV $OTHERKEY 6 >/dev/null
kga doRegister as 4 "${SPECT[@]}" >/dev/null; kga setShortcut asaiu 4 "${SPECT[@]}" 1 $METASHIFTS 6 >/dev/null
sleep 0.5
check "(KDE holds Meta+V and Meta+Shift+S)" "holder $METAV | grep -q show-on-mouse-pos && holder $METASHIFTS | grep -q Spectacle"
$BIN --background --clipboard-store "$STORE" >"$OUT/run2.log" 2>&1 & APP=$!
sleep 3
check "a start without its snip shortcut says so" "grep -q 'Meta+Shift+S: Another app' $OUT/run2.log"
# Settings is a page of the Snipper Interface. The clicks below were measured on a 620 × 760 page, so the window is
# given that size (it opens 560 wide and as tall as the snipping settings).
settingspage() {
  sb --settings; sleep 1
  W=$(win '^SnipBoard [0-9]'); eval "$(xdotool getwindowgeometry --shell "$W")"; echo "      settings at $X,$Y ${WIDTH}x$HEIGHT"
  xdotool windowmove "$W" 330 60; xdotool windowsize "$W" 620 760; sleep 0.8
  eval "$(xdotool getwindowgeometry --shell "$W")"
}
settingspage
shot settings-problem
click() { xdotool mousemove $((X + $1)) $((Y + $2)) click 1; sleep 0.8; }
click 505 714                       # Fix… (snipping toolbar)
shot take-spectacle
click 238 434                       # Use it
check "Use it takes Meta+Shift+S from Spectacle" "! holder $METASHIFTS | grep -q Spectacle && grep -q '\"shortcut\": \"Meta+Shift+S\"' $STORE/settings.json"
overlay() { win '^SnipBoard Snip'; }
key super+shift+s
check "Meta+Shift+S now opens the snipping toolbar" "[ -n \"\$(overlay)\" ]"
key Escape
W=$(win '^SnipBoard [0-9]'); xdotool windowactivate --sync "$W"; sleep 0.5
xdotool mousemove $((X + 200)) $((Y + 300)); for i in 1 2 3; do xdotool click 5; sleep 0.2; done; sleep 0.5
# Changing a shortcut finishes on the key press itself: the Settings window keeps the keyboard and nothing else is
# clicked. Num Lock on and keys pressed slowly one by one, as a person does.
saved() { grep -q "\"textExtractorShortcut\": \"$1\"" "$STORE/settings.json"; }
slow() { local k; for k in "$@"; do xdotool keydown "$k"; sleep 0.25; done; for k in "$@"; do xdotool keyup "$k"; sleep 0.1; done; sleep 0.8; }
insettings() { [ "$(xdotool getactivewindow)" = "$W" ]; }
xdotool key Num_Lock; sleep 0.3
click 505 584                       # Change (Text Extractor; the row above has a message)
shot change-waiting
slow Super_L Shift_L t
shot change-same
check "pressing the shortcut it already has finishes the change, with Settings still in front" "saved Meta+Shift+T && insettings && [ -z \"\$(overlay)\" ]"
click 505 579; slow Super_L Shift_L y
shot change-new
check "a new shortcut is taken at once, with Settings still in front" "saved Meta+Shift+Y && insettings"
key super+shift+y
check "and works at once" "[ -n \"\$(overlay)\" ]"
key Escape; xdotool windowactivate --sync "$W"; sleep 0.5
click 505 579; slow Super_L Shift_L t
check "back to Meta+Shift+T the same way" "saved Meta+Shift+T && insettings"
click 505 579; slow Super_L Shift_L v
shot change-used
check "one SnipBoard already uses is refused and said so" "saved Meta+Shift+T && insettings"
click 505 583; slow Super_L Shift_L t   # (the message made the row taller)
xdotool key Num_Lock; sleep 0.3
click 505 652                       # Change (clipboard history)
shot recording
key super+v
check "recording gets Meta+V although KDE holds it, and nothing changes yet" "holder $METAV | grep -q show-on-mouse-pos && [ -z \"\$(panel)\" ]"
shot take-metav
click 390 434                       # Cancel
check "Cancel leaves Meta+V with KDE" "holder $METAV | grep -q show-on-mouse-pos && grep -q '\"clipboardShortcut\": \"Meta+Shift+V\"' $STORE/settings.json"
click 505 634; key super+v; click 238 434
check "Use it takes Meta+V; KDE's other shortcut for the same thing stays" "! holder $METAV | grep -q show-on && holder $OTHERKEY | grep -q show-on-mouse-pos && grep -q '\"clipboardShortcut\": \"Meta+V\"' $STORE/settings.json"
key Escape; sleep 0.5
key super+v
check "Meta+V opens SnipBoard's clipboard" "[ -n \"\$(panel)\" ]"
key Escape
sb --quit; sleep 1; wait $APP 2>/dev/null
# KDE starts first at the next sign-in, with what it saved.
kill $KGA; sleep 2; $(ls /usr/lib/*/libexec/kglobalacceld) >>"$OUT/kglobalaccel.log" 2>&1 & KGA=$!
sleep 4
kga doRegister as 4 "${KLIPPER[@]}" >/dev/null; kga setShortcut asaiu 4 "${KLIPPER[@]}" 2 $METAV $OTHERKEY 2 >/dev/null
$BIN --background --clipboard-store "$STORE" >"$OUT/run3.log" 2>&1 & APP=$!
sleep 3
key super+v
check "it still does after KDE's shortcuts and SnipBoard start again" "[ -n \"\$(panel)\" ] && ! grep -q Another $OUT/run3.log && ! holder $METAV | grep -q show-on"
key Escape
settingspage
xdotool mousemove $((X + 200)) $((Y + 300)); for i in 1 2 3; do xdotool click 5; sleep 0.2; done; sleep 0.5
click 505 634; key super+shift+v
shot give-back
click 238 426                       # Give it back
check "going back to Meta+Shift+V can give Meta+V back to KDE" "holder $METAV | grep -q show-on-mouse-pos && holder $OTHERKEY | grep -q show-on-mouse-pos && ! grep -q 'Meta+V\"' $STORE/settings.json"
key Escape; key super+shift+v
check "and Meta+Shift+V opens the clipboard again" "[ -n \"\$(panel)\" ]"
key Escape

# ---- A second shortcut ----
opensettings() {
  settingspage
  xdotool mousemove $((X + 200)) $((Y + 300)); for i in 1 2 3; do xdotool click 5; sleep 0.2; done; sleep 0.5
}
second() { grep -q "\"$1Shortcut2\": \"$2\"" "$STORE/settings.json"; }
opensettings
shot second-none
click 107 577                       # Add another (Text Extractor)
shot second-waiting
slow Super_L Shift_L x
shot second-added
check "Add another gives Text Extractor a second shortcut and keeps the first" "second textExtractor Meta+Shift+X && saved Meta+Shift+T && insettings"
key super+shift+x
check "the second one opens Text Extractor" "[ -n \"\$(overlay)\" ]"
key Escape; key super+shift+t
check "and so does the first" "[ -n \"\$(overlay)\" ]"
key Escape; key super+shift+s; key super+shift+x
shot second-during-snip             # the snip turns into Text Extractor
key Escape; xdotool windowactivate --sync "$W"; sleep 0.5
click 107 509; slow Super_L v       # Add another (snipping toolbar): KDE has Meta+V
shot second-taken
check "one that KDE has is only reported as taken" "second snip '' && holder $METAV | grep -q show-on-mouse-pos"
click 107 544; slow Super_L Shift_L x
shot second-own
check "and so is one SnipBoard uses" "[ -z \"\$(overlay)\" ] && second snip '' && second textExtractor Meta+Shift+X"
sb --quit; sleep 1; wait $APP 2>/dev/null
$BIN --background --clipboard-store "$STORE" >"$OUT/run4.log" 2>&1 & APP=$!
sleep 3
key super+shift+x
check "it still works after SnipBoard starts again" "[ -n \"\$(overlay)\" ] && ! grep -q Another $OUT/run4.log"
key Escape
opensettings
shot second-remove
click 123 645                       # Remove
shot second-removed
key super+shift+x
check "Remove takes it away at once" "second textExtractor '' && [ -z \"\$(overlay)\" ]"
key super+shift+t
check "and the first one still works" "[ -n \"\$(overlay)\" ]"
key Escape
kill $OTHER 2>/dev/null
echo "$pass passed, $fail failed. Pictures and logs in $OUT"
[ $fail = 0 ]
