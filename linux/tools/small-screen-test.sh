#!/bin/sh
# Settings on a small screen (1024x768, as a remote-desktop session can give): the window must fit, title bar included.
# Runs on a private test display (Xvfb :97) with a throwaway history and config. Usage: tools/small-screen-test.sh [binary]
BIN=${1:-target/release/snipboard}
T=$(mktemp -d)
export DISPLAY=:97 QT_QPA_PLATFORM=xcb LANG=C.UTF-8 XDG_CONFIG_HOME="$T/config"
mkdir -p "$XDG_CONFIG_HOME"
Xvfb :97 -screen 0 1024x768x24 -nolisten tcp >/dev/null 2>&1 &
XVFB=$!
APP= WM=
trap 'kill $APP $WM $XVFB 2>/dev/null; rm -rf "$T"; wait 2>/dev/null' EXIT
sleep 1
openbox >/dev/null 2>&1 &
WM=$!
sleep 1
$BIN --background --clipboard-store "$T/store" >"$T/run.log" 2>&1 &
APP=$!
sleep 2
$BIN --settings --clipboard-store "$T/store" >/dev/null 2>&1
sleep 1.5
S=$(xdotool search --onlyvisible --name '^SnipBoard Settings$' 2>/dev/null | head -1)
[ -n "$S" ] || { echo "FAIL: Settings didn't open"; cat "$T/run.log"; exit 1; }
eval "$(xdotool getwindowgeometry --shell "$S")"   # the inside of the window; openbox's title bar sits above Y
echo "Settings at ${X},${Y}, ${WIDTH}x${HEIGHT} on a 1024x768 screen"
if [ "$Y" -ge 32 ] && [ $((Y + HEIGHT)) -le 768 ] && [ $((X + WIDTH)) -le 1024 ] && [ "$X" -ge 0 ]; then
    echo "PASS: Settings fits the small screen with room for its title bar"
else
    echo "FAIL: Settings doesn't fit"; exit 1
fi
