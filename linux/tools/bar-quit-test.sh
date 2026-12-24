#!/bin/bash
# The capture toolbar's grip on two screens, and the tray menu's Quit, on a private display (Xvfb :94 split into two
# 1280 x 900 screens, openbox and a small system tray). Never touches the user's screen, session or settings.
# Run from the linux folder:
#   bash tools/bar-quit-test.sh
# Or with KDE's window manager: WINDOW_MANAGER=kwin_x11 KWIN_COMPOSE=N dbus-run-session -- bash tools/bar-quit-test.sh
# Needs: openbox stalonetray x11-xserver-utils xdotool xclip imagemagick
set -u
BIN=${BIN:-target/release/snipboard}
T=$(mktemp -d /tmp/snipboard-bar-test.XXXXXX)
OUT=${OUT:-$PWD/target/bar-quit-test}; rm -rf "$OUT"; mkdir -p "$OUT"
STORE=$T/store; PICS=$T/pictures
export XDG_CONFIG_HOME=$T/config DISPLAY=:94 QT_QPA_PLATFORM=xcb LANG=C.UTF-8
export SNIPBOARD_OCR_MODELS=${SNIPBOARD_OCR_MODELS:-$PWD/vendor/ppocr}
mkdir -p "$XDG_CONFIG_HOME" "$STORE"; echo "XDG_PICTURES_DIR=\"$PICS\"" >"$XDG_CONFIG_HOME/user-dirs.dirs"
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); import -window root "$OUT/fail-$fail.png" 2>/dev/null; fi; }
win() { xdotool search --onlyvisible --name "$1" 2>/dev/null | head -1; }
overlays() { xdotool search --onlyvisible --name '^SnipBoard Snip ' 2>/dev/null | wc -l; }
key() { xdotool key --clearmodifiers "$@"; sleep 0.6; }
sb() { $BIN "$@" --clipboard-store "$STORE" >/dev/null 2>&1; sleep 1.3; }
# The snipping toolbar opens on the screen with the mouse: the left one.
snip() { xdotool mousemove 200 700; sb --snip; }
read_text() { xdotool mousemove 200 700; sb --text-extractor; }
saved() { ls "$PICS"/Screenshots/Screenshot*.png 2>/dev/null | wc -l; }
drag() { xdotool mousemove "$1" "$2"; sleep 0.15; xdotool mousedown 1; sleep 0.15; xdotool mousemove $(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 )); sleep 0.1
         xdotool mousemove "$3" "$4"; sleep 0.2; xdotool mouseup 1; sleep 0.5; }
alive() { kill -0 "$APP" 2>/dev/null; }
gone() { for i in $(seq 20); do alive || return 0; sleep 0.2; done; return 1; }
start() { $BIN --background --clipboard-store "$STORE" >>"$OUT/run.log" 2>&1 & APP=$!; sleep 3; }
# Is the toolbar's left end (its light top-left area) at x, y? The screens behind it are dark green.
light() { [ "$(convert "$OUT/now.png" -crop 1x1+$1+$2 -format '%[fx:r>0.8&&g>0.8&&b>0.8?1:0]' info: 2>/dev/null)" = 1 ]; }
look() { import -window root "$OUT/now.png" 2>/dev/null; [ -n "${1:-}" ] && cp "$OUT/now.png" "$OUT/$1.png"; return 0; }
# The whole toolbar: light just inside both ends, dark just outside them.
barat() { light $(($1 + 4)) $(($2 + 24)) && light $(($1 + $3 - 5)) $(($2 + 24)) && ! light $(($1 - 12)) $(($2 + 24)) && ! light $(($1 + $3 + 12)) $(($2 + 24)); }
nobar() { ! light $(($1 + 4)) $(($2 + 24)) && ! light $(($1 + $3 - 5)) $(($2 + 24)); }

Xvfb :94 -screen 0 2560x900x24 -noreset -nolisten tcp >/dev/null 2>&1 & XVFB=$!
APP= WM= TRAY=
trap 'kill $APP $TRAY $WM $XVFB 2>/dev/null; rm -rf "$T"; wait 2>/dev/null' EXIT
sleep 1
xrandr --setmonitor sbleft 1280/338x900/238+0+0 screen >/dev/null
xrandr --setmonitor sbright 1280/338x900/238+1280+0 none >/dev/null
xsetroot -solid '#0B3D0B'
${WINDOW_MANAGER:-openbox} >/dev/null 2>&1 & WM=$!
for i in $(seq 40); do xprop -root _NET_SUPPORTING_WM_CHECK 2>/dev/null | grep -q 0x && break; sleep 0.25; done
sleep 0.5
stalonetray --geometry 1x1+1200+860 --icon-size 24 --window-type dock >"$OUT/tray.log" 2>&1 & TRAY=$!
sleep 0.7
start

# ---- The grip ----
W=345; W2=340                         # the snipping toolbar and Text Extractor's
H=$(( 640 - W / 2 - 1 )); H2=470       # its left edge at the top centre
snip
check "there are two screens, each with an overlay" "[ \$(overlays) = 2 ]"
look bar-start
check "the toolbar starts at the top centre of the first screen" "barat $H 8 $W && nobar $((H + 1280)) 8 $W"
drag $((H + 12)) 32 312 532
look bar-moved
check "dragging the grip moves the toolbar" "barat 300 508 $W && nobar $H 8 $W"
check "and doesn't start a selection" "[ \$(overlays) = 2 ] && [ \$(saved) = 0 ]"
drag 312 532 700 890
look
check "it stays whole at the bottom edge" "barat 688 852 $W"
drag 700 876 312 532
drag 500 12 700 72; sleep 1.5
S=$(ls "$PICS"/Screenshots/*.png 2>/dev/null | head -1)
check "a selection can start where the toolbar was" "[ \$(overlays) = 0 ] && [ \$(saved) = 1 ] && [ \"\$(identify -format %wx%h '$S')\" = 200x60 ]"
check "the toolbar isn't in the picture" "[ \"\$(convert '$S' -alpha off -format '%[fx:maxima<0.5?1:0]' info:)\" = 1 ]"

snip
look
check "the next capture has the toolbar back at the top centre" "barat $H 8 $W"
drag $((H + 12)) 32 2012 424
look bar-second-screen
check "the grip drags it onto the other screen" "barat 2000 400 $W && nobar $H 8 $W && [ \$(saved) = 1 ]"
drag 2012 424 900 300
look
check "and back (whole at the edge)" "barat 888 276 $W && nobar 2000 400 $W"
drag 900 300 1500 424
xdotool mousemove $((1488 + 303 + 18)) 424 click 1; sleep 0.6
check "its buttons work there (Close)" "[ \$(overlays) = 0 ]"
snip
drag $((H + 12)) 32 2012 424
key Escape
check "Esc cancels with the toolbar on the other screen" "[ \$(overlays) = 0 ] && [ \$(saved) = 1 ]"
snip
xdotool mousemove $((H + 12)) 32 click 3; sleep 0.6
check "a right-click on the grip cancels, as elsewhere" "[ \$(overlays) = 0 ]"

# Every way of snipping.
for m in window freeform; do
    sed -i "s/\"snipMode\": \"[a-z]*\"/\"snipMode\": \"$m\"/" "$STORE/settings.json"
    kill $APP; wait $APP 2>/dev/null; start; snip
    drag $((H + 12)) 32 312 532
    look "bar-$m"
    check "$m: the grip moves the toolbar, and no snip is taken" "grep -q '\"snipMode\": \"$m\"' $STORE/settings.json && barat 300 508 $W && [ \$(overlays) = 2 ] && [ \$(saved) = 1 ]"
    key Escape
done
sed -i 's/"snipMode": "[a-z]*"/"snipMode": "rectangle"/' "$STORE/settings.json"
kill $APP; wait $APP 2>/dev/null; start
snip
key ctrl+e
drag $((H + 12)) 32 312 532
look bar-markup
check "quick markup: the grip moves the toolbar and draws nothing" "barat 300 508 $W && [ \"\$(convert $OUT/now.png -crop 100x200+350+250 -format '%[fx:maxima.r<0.5?1:0]' info:)\" = 1 ]"
key ctrl+e
printf 'before the picker' | xclip -selection clipboard; sleep 0.5
xdotool mousemove $((300 + 214 + 18)) 532 click 1; sleep 0.4
drag 312 532 612 332
look bar-picker
check "color picker: the grip moves the toolbar and picks nothing" "barat 600 308 $W && [ \$(overlays) = 2 ] && [ \"\$(xclip -selection clipboard -o)\" = 'before the picker' ]"
xdotool mousemove $((600 + 256 + 18)) 332 click 1; sleep 0.6
look bar-switched
check "switching to Text extractor keeps it where it was moved" "barat 600 308 $W2"
key Escape

read_text
look extractor-start
check "Text Extractor has a toolbar on each screen" "barat $H2 8 $W2 && barat $((H2 + 1280)) 8 $W2"
drag $((H2 + 12)) 32 312 532
look extractor-moved
check "its grip moves only that toolbar, and reads nothing" "barat 300 508 $W2 && nobar $H2 8 $W2 && barat $((H2 + 1280)) 8 $W2 && [ \$(overlays) = 2 ]"
drag 312 532 2012 624
look extractor-second-screen
check "also onto the other screen" "barat 2000 600 $W2 && nobar 300 508 $W2 && barat $((H2 + 1280)) 8 $W2"
key Escape
check "Esc closes Text Extractor" "[ \$(overlays) = 0 ]"
read_text
look
check "the next time both are back at the top centre" "barat $H2 8 $W2 && barat $((H2 + 1280)) 8 $W2"
key Escape

# ---- Quit in the tray menu ----
LOW=0; [ "${WINDOW_MANAGER:-openbox}" = openbox ] && LOW=22     # under openbox, xdotool's Y is 22 px low
quitdlg() { win '^SnipBoard$'; }
# The menu's last choice is Quit SnipBoard: Up from nothing chosen goes to it.
trayquit() { xdotool mousemove 1212 872 click 3; sleep 0.8; [ -n "${1:-}" ] && import -window root "$OUT/$1.png"; xdotool key Up; sleep 0.2; xdotool key Return; sleep 1; }
trayquit tray-menu
D=$(quitdlg)
check "Quit in the tray menu asks first, and SnipBoard keeps running" "[ -n \"$D\" ] && alive"
[ -n "$D" ] && import -window "$D" "$OUT/quit-dialog.png"
key Escape
check "Esc cancels" "[ -z \"\$(quitdlg)\" ] && alive"
trayquit
key Tab; key Return
check "Cancel (Tab, Enter) cancels" "[ -z \"\$(quitdlg)\" ] && alive"
# The buttons share the width, Cancel left and Quit right.
press() { eval "$(xdotool getwindowgeometry --shell "$(quitdlg)")"; xdotool mousemove $((X + WIDTH * $1 / 4)) $((Y + HEIGHT - 20 - 16 - LOW)) click 1; sleep 0.6; }
trayquit; press 1
check "a click on Cancel, on the left, cancels" "[ -z \"\$(quitdlg)\" ] && alive"
trayquit; trayquit
check "asked twice, there's one window" "[ \$(xdotool search --onlyvisible --name '^SnipBoard$' | wc -l) = 1 ]"
key Return
check "Enter (Quit is the default) quits" "gone"
start
trayquit
press 3
check "a click on Quit, on the right, quits" "gone"
start; sb --settings
$BIN --quit --clipboard-store "$STORE" >/dev/null 2>&1; sleep 0.4
check "snipboard --quit never asks, also with Settings open" "[ -z \"\$(quitdlg)\" ] && gone"
start; trayquit
$BIN --quit --clipboard-store "$STORE" >/dev/null 2>&1
check "snipboard --quit isn't held up by the question either" "gone"
start; sb --settings; trayquit; key Return
check "the tray's Quit also quits with Settings open" "gone"
# (Qt's own QThreadStorage lines come when it quits.)
check "nothing was printed while running" "! grep -v '^QThreadStorage' $OUT/run.log"
echo "$pass passed, $fail failed. Pictures and logs in $OUT"
[ "$fail" = 0 ]
