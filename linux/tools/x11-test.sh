#!/bin/bash
# Real-X11 check of the clipboard engine, the clipboard panel, Settings, snips and Text Extractor, on a private test display (Xvfb :99
# with openbox).
# Never touches the user's screen or clipboard. Run from the linux folder:
#   bash tools/x11-test.sh
set -u
BIN=${BIN:-target/release/snipboard}
STORE=/tmp/snipboard-x11-test
OUT=${OUT:-$PWD/target/x11-test}
export DISPLAY=:99 QT_QPA_PLATFORM=xcb LANG=C.UTF-8
# The text reader's models, before they're installed.
export SNIPBOARD_OCR_MODELS=${SNIPBOARD_OCR_MODELS:-$PWD/vendor/ppocr}
# The login entry goes here, never into the real ~/.config.
export XDG_CONFIG_HOME=/tmp/snipboard-x11-test-config
AUTO=$XDG_CONFIG_HOME/autostart/snipboard.desktop
PICS=/tmp/snipboard-x11-test-pictures
rm -rf "$STORE" "$OUT" "$XDG_CONFIG_HOME" "$PICS"; mkdir -p "$OUT" "$XDG_CONFIG_HOME"
# Screenshots are saved under the Pictures folder from user-dirs.dirs: a private one here.
echo "XDG_PICTURES_DIR=\"$PICS\"" >"$XDG_CONFIG_HOME/user-dirs.dirs"
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }
count() { python3 -c 'import json,sys;print(len(json.load(open(sys.argv[1]))["items"]))' "$STORE/index.json" 2>/dev/null \
          || grep -c '"contentHash"' "$STORE/index.json" 2>/dev/null || echo 0; }
kinds() { grep -o '"kind": "[a-zA-Z]*"' "$STORE/index.json" | cut -d'"' -f4 | tr '\n' ' '; }
copy() { xclip -selection clipboard "$@"; sleep 0.8; }
panel() { xdotool search --onlyvisible --name '^SnipBoard Clipboard$' 2>/dev/null | head -1; }
key() { xdotool key --clearmodifiers "$@"; sleep 0.6; }
typed() { grep -o 'TEXT\[.*\]' "$OUT/target.log" | tail -1; }

Xvfb :99 -screen 0 1280x900x24 -nolisten tcp >/dev/null 2>&1 &
XVFB=$!
APP= WM= TARGET=
trap 'kill $APP $TARGET $WM $XVFB 2>/dev/null; pkill -u "$(id -u)" -x xclip 2>/dev/null; rm -rf "$XDG_CONFIG_HOME" "$PICS"; wait 2>/dev/null' EXIT
sleep 1

# ---- Stage 1: the clipboard engine ----
$BIN --background --clipboard-store "$STORE" >"$OUT/run1.log" 2>&1 &
APP=$!
sleep 3   # room for a slow first start on a busy machine
check "SnipBoard starts on X11" "kill -0 $APP 2>/dev/null"
check "--background starts without the panel" "[ -z \"\$(panel)\" ]"

printf 'Hello from Linux' | copy -t UTF8_STRING
check "plain text recorded" "[ \$(count) = 1 ] && grep -q 'Hello from Linux' $STORE/index.json"
printf 'Hello from Linux' | copy -t UTF8_STRING
check "same text again isn't duplicated" "[ \$(count) = 1 ]"
printf '<p><b>Bold</b> words</p>' | copy -t text/html
check "formatted text recorded" "[ \$(count) = 2 ] && grep -q 'Bold words' $STORE/index.json"
printf 'https://www.debian.org/' | copy -t UTF8_STRING
check "link recognised" "kinds | grep -q '^url '"
printf 'file:///home/user/Documents/Report%%202026.pdf\r\nfile:///home/user/Pictures/cat.png\r\n' | copy -t text/uri-list
check "copied files show their names" "grep -q 'Report 2026.pdf' $STORE/index.json && kinds | grep -q '^files '"
printf 'hunter2' | copy -t x-kde-passwordManagerHint
check "password-manager copy skipped" "[ \$(count) = 4 ] && ! grep -q hunter2 $STORE/index.json"

timeout 20 $BIN --screenshot "$OUT/panel-samples.png" >/dev/null 2>&1
check "panel picture saved" "[ -s $OUT/panel-samples.png ]"
copy -t image/png -i "$OUT/panel-samples.png"
check "image recorded with size and thumbnail" "kinds | grep -q '^image ' && grep -q '\"pixelWidth\"' $STORE/index.json && ls $STORE/items/*/thumb.png >/dev/null 2>&1"
check "a second SnipBoard on the same history refuses to start" "timeout 10 $BIN --background --clipboard-store $STORE 2>&1 | grep -q 'already running'"

check "the first start sets SnipBoard to start at login, hidden" "grep -q '^Exec=snipboard --background' $AUTO"

kill $APP; wait $APP 2>/dev/null; APP=
rm -f "$AUTO"
N=$(count)
$BIN --background --clipboard-store "$STORE" >"$OUT/run2.log" 2>&1 &
APP=$!
sleep 2
check "history survives a restart ($N items)" "[ \$(count) = $N ]"
check "a removed login entry isn't put back on later starts" "[ ! -e $AUTO ]"

# ---- Stage 2: the clipboard panel ----
openbox >/dev/null 2>&1 &
WM=$!
sleep 1
/usr/lib/qt6/bin/qml tools/paste-target.qml >"$OUT/target.log" 2>&1 &
TARGET=$!
sleep 2
TWIN=$(xdotool search --sync --name '^Paste target$' | head -1)
xdotool windowactivate --sync "$TWIN"; sleep 0.5

key super+shift+v
P=$(panel)
check "Meta+Shift+V opens the panel" "[ -n \"$P\" ]"
if [ -n "$P" ]; then
    eval "$(xdotool getwindowgeometry --shell "$P")"
    check "panel is 360 wide and opens beside the window that was in front" "[ \$WIDTH = 360 ] && [ \$X -ge 460 ]"
    blurred() { for w in $(xdotool search --onlyvisible --name '^SnipBoard Clipboard$' 2>/dev/null); do
                    xprop -id "$w" _KDE_NET_WM_BLUR_BEHIND_REGION | grep -q '=' && return 0; done; return 1; }
    for i in $(seq 16); do blurred && break; sleep 0.25; done
    check "panel asks KWin to blur behind it" "blurred"
fi
key Escape
check "Esc closes the panel" "[ -z \"\$(panel)\" ]"

key super+shift+v
key Return
sleep 1
check "Enter pastes the newest entry (the image) and closes the panel" "[ -z \"\$(panel)\" ] && xclip -selection clipboard -o -t TARGETS | grep -q image/png"

key super+shift+v
xdotool type --delay 80 linux; sleep 0.6
key Return
sleep 1
check "typing searches; Enter pastes the match into the window" "typed | grep -q 'Hello from Linux'"

key super+shift+v
xdotool type --delay 80 bold; sleep 0.6
key shift+Return
sleep 1
check "Shift+Enter pastes as plain text" "typed | grep -q 'Bold words' && ! xclip -selection clipboard -o -t TARGETS | grep -q text/html"

$BIN --clipboard --clipboard-store "$STORE" >/dev/null 2>&1
sleep 1
P=$(panel)
check "snipboard --clipboard opens the running one's panel" "[ -n \"$P\" ]"
if [ -n "$P" ]; then
    eval "$(xdotool getwindowgeometry --shell "$P")"
    # The newest entries now: the plain-text paste, the image, the files, the link, ... The 2nd tile's pin:
    xdotool mousemove $((X + 337)) $((Y + 88 + 72 + 6 + 92 - 20)) click 1; sleep 0.8
    check "clicking a tile's pin pins it" "grep -o '\"pinned\": [a-z]*' $STORE/index.json | head -1 | grep -q true"
    xdotool mousemove 200 200 click 1; sleep 0.8
    check "clicking outside closes the panel" "[ -z \"\$(panel)\" ]"
fi

# ---- Stage 3: Settings ----
# Settings is a page of the Snipper Interface, 560 wide while it's shown, with the version in the title bar.
VERSION=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)
settings() { xdotool search --onlyvisible --name "^SnipBoard $VERSION\$" 2>/dev/null | head -1; }
width() { xdotool getwindowgeometry --shell "$1" 2>/dev/null | sed -n 's/^WIDTH=//p'; }
$BIN --settings --clipboard-store "$STORE" >/dev/null 2>&1
sleep 1.5
S=$(settings)
check "snipboard --settings opens Settings in the running SnipBoard's Snipper Interface" "[ -n \"$S\" ] && [ \"\$(width $S)\" = 560 ] && [ -z \"\$(panel)\" ]"
if [ -n "$S" ]; then
    xdotool windowactivate --sync "$S"; sleep 0.4
    # Tab order: 6 snipping controls (switches and Open folder), the sign-in switch, "Add another" and Change for
    # each shortcut (snipping toolbar, Text Extractor, clipboard history), ...
    for i in 1 2 3 4 5 6 7; do key Tab; done
    key space
    check "the sign-in switch creates the login entry" "grep -q '^Exec=snipboard --background' $AUTO"
    for i in 1 2 3 4 5 6; do key Tab; done; key space
    key super+shift+b
    check "Change records a new clipboard shortcut and saves it" "grep -q '\"clipboardShortcut\": \"Meta+Shift+B\"' $STORE/settings.json"
    key Tab; key space
    check "the Clipboard history switch turns recording off" "grep -q '\"clipboardEnabled\": false' $STORE/settings.json"
    N=$(count)
    printf 'Copied while history is off' | copy -t UTF8_STRING
    check "with history off, copies aren't recorded" "[ \$(count) = $N ] && ! grep -q 'while history is off' $STORE/index.json"
    key space
    printf 'Copied with history back on' | copy -t UTF8_STRING
    check "turned back on, copies are recorded again" "grep -q 'history back on' $STORE/index.json"
    xdotool windowactivate --sync "$S"; sleep 0.3
    key Escape
    check "opened with no window open, Esc closes Settings' window, and SnipBoard keeps running" "[ -z \"\$(settings)\" ] && kill -0 $APP"
fi
xdotool windowactivate --sync "$TWIN"; sleep 0.4
key super+shift+b
check "the new shortcut opens the panel" "[ -n \"\$(panel)\" ]"
key Escape
key super+shift+v
check "the old shortcut doesn't any more" "[ -z \"\$(panel)\" ]"
key Escape

# ---- Stage 4: snips and the Snipper Interface ----
overlay() { xdotool search --onlyvisible --name '^SnipBoard Snip' 2>/dev/null | head -1; }
mainwin() { xdotool search --onlyvisible --name '^SnipBoard$' 2>/dev/null | head -1; }
note() { xdotool search --onlyvisible --name '^SnipBoard Notification$' 2>/dev/null | head -1; }
saved() { ls "$PICS"/Screenshots/Screenshot*.png 2>/dev/null | wc -l; }
pngsize() { python3 -c 'import struct,sys;d=open(sys.argv[1],"rb").read(24);print("%dx%d"%struct.unpack(">II",d[16:24]))' "$1" 2>/dev/null; }
clipimg() { xclip -selection clipboard -o -t image/png >"$1" 2>/dev/null; }
pix() { python3 tools/pixhash.py "$1" 2>/dev/null || echo "unreadable $1"; }
drag() { xdotool mousemove "$1" "$2" mousedown 1; sleep 0.2; xdotool mousemove $(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 )); sleep 0.1
         xdotool mousemove "$3" "$4"; sleep 0.2; xdotool mouseup 1; }
xdotool windowactivate --sync "$TWIN"; sleep 0.4
N=$(count)
key super+shift+s; sleep 0.8
check "Meta+Shift+S opens the snipping overlay" "[ -n \"\$(overlay)\" ]"
key Escape; sleep 0.5
check "Esc closes the overlay without a snip" "[ -z \"\$(overlay)\" ] && [ \$(saved) = 0 ]"
key super+shift+s; sleep 0.8
drag 100 150 300 250; sleep 1.5  # on the white test window, so a black pen line shows
check "dragging a rectangle closes the overlay" "[ -z \"\$(overlay)\" ]"
clipimg "$OUT/snip1.png"
check "the snip (200 x 100) is on the clipboard" "[ \"\$(pngsize $OUT/snip1.png)\" = 200x100 ]"
check "the snip is saved in Pictures/Screenshots" "[ \$(saved) = 1 ]"
check "the snip is in clipboard history" "[ \$(count) -gt $N ]"
T=$(note)
check "a notification says it was copied and saved" "[ -n \"$T\" ]"
if [ -n "$T" ]; then
    eval "$(xdotool getwindowgeometry --shell "$T")"
    xdotool mousemove $((X + WIDTH / 2)) $((Y + 50)) click 1; sleep 1.5
fi
M=$(mainwin)
check "clicking the notification opens the snip in the editor" "[ -n \"$M\" ] && [ -z \"\$(note)\" ]"
if [ -n "$M" ]; then
    eval "$(xdotool getwindowgeometry --shell "$M")"
    check "the editor window fits the snip (at least 660 x 388)" "[ \$WIDTH -ge 660 ] && [ \$HEIGHT -ge 388 ]"
    xdotool windowactivate --sync "$M"; sleep 0.4
    key ctrl+b
    drag $((X + WIDTH / 2 - 60)) $((Y + 46 + (HEIGHT - 46 - 48) / 2)) $((X + WIDTH / 2 + 60)) $((Y + 46 + (HEIGHT - 46 - 48) / 2 + 10))
    sleep 1.5
    clipimg "$OUT/snip-edited.png"
    check "a pen stroke is copied automatically (Automatically copy changes)" "[ \"\$(pngsize $OUT/snip-edited.png)\" = 200x100 ] && [ \"\$(pix $OUT/snip1.png)\" != \"\$(pix $OUT/snip-edited.png)\" ]"
    key ctrl+z; sleep 0.3
    key ctrl+c; sleep 1
    clipimg "$OUT/snip-undone.png"
    check "Undo then Ctrl+C copies the snip as it was" "[ \"\$(pix $OUT/snip1.png)\" = \"\$(pix $OUT/snip-undone.png)\" ]"
    key alt+F4; sleep 0.8
    check "closing the window keeps SnipBoard running" "[ -z \"\$(mainwin)\" ] && kill -0 $APP"
fi
$BIN --clipboard-store "$STORE" >/dev/null 2>&1
sleep 1.2
M=$(mainwin)
check "snipboard with no options opens the Snipper Interface" "[ -n \"$M\" ]"
if [ -n "$M" ]; then
    eval "$(xdotool getwindowgeometry --shell "$M")"
    check "it starts at 518 x 197 (got ${WIDTH} x ${HEIGHT})" "[ \$WIDTH = 518 ] && [ \$HEIGHT = 197 ]"
    xdotool windowactivate --sync "$M"; sleep 0.3
    key ctrl+n; sleep 1
    check "New (Ctrl+N) hides the window and opens the overlay" "[ -n \"\$(overlay)\" ] && [ -z \"\$(mainwin)\" ]"
    drag 100 120 340 300; sleep 1.8
    clipimg "$OUT/snip2.png"
    check "a snip from the window opens in the editor" "[ -n \"\$(mainwin)\" ] && [ \"\$(pngsize $OUT/snip2.png)\" = 240x180 ] && [ \$(saved) = 2 ]"
    xdotool windowactivate --sync "$(mainwin)"; sleep 0.3
    key alt+F4; sleep 0.6
fi
# The clipboard page (Mac: the Clipboard history button switches the window to clipboard history).
printf 'Pasted from the clipboard page' | copy -t UTF8_STRING
xdotool windowactivate --sync "$TWIN"; sleep 0.4
$BIN --clipboard-store "$STORE" >/dev/null 2>&1
sleep 1.2
M=$(mainwin)
if [ -n "$M" ]; then
    eval "$(xdotool getwindowgeometry --shell "$M")"
    # (openbox: xdotool's Y is 22 px below the top of the window's inside)
    xdotool mousemove $((X + 380)) $((Y + 2)) click 1; sleep 1
    eval "$(xdotool getwindowgeometry --shell "$M")"; echo "      window now $X,$Y ${WIDTH}x$HEIGHT"
    import -window "$M" "$OUT/clipboard-page.png" 2>/dev/null
    check "Clipboard history shows the history in the window, which grows to 560 x 640, and not the panel" "[ \$WIDTH = 560 ] && [ \$HEIGHT = 640 ] && [ -z \"\$(panel)\" ]"
    xdotool type --delay 80 page; sleep 0.8
    xdotool mousemove $((X + 300)) $((Y + 183)) click 1; sleep 1
    check "typing searches it; one click on a tile only chooses it" "! typed | grep -q 'clipboard page' && [ -n \"\$(mainwin)\" ]"
    xdotool mousemove $((X + 300)) $((Y + 183)) click --repeat 2 --delay 80 1; sleep 1.5
    check "a double-click pastes it into the app used before, and the window stays" "typed | grep -q 'Pasted from the clipboard page' && [ -n \"\$(mainwin)\" ] && [ -z \"\$(panel)\" ]"
    xdotool windowactivate --sync "$M"; sleep 0.3
    key Escape                          # closes the search (a second Esc would close the page)
    xdotool mousemove $((X + 300)) $((Y + 318)) click 3; sleep 0.8   # the third tile, a snip
    import -window "$M" "$OUT/clipboard-page-menu.png" 2>/dev/null
    xdotool mousemove $((X + 340)) $((Y + 318 + 171)) click 1; sleep 1.2   # Open in SnipBoard Editor
    eval "$(xdotool getwindowgeometry --shell "$M")"
    check "Open in SnipBoard Editor on a picture tile opens it in the editor (${WIDTH} x ${HEIGHT})" "[ \$WIDTH -ge 660 ] && [ \$HEIGHT -ge 388 ]"
    xdotool windowactivate --sync "$M"; sleep 0.3
    key alt+F4; sleep 0.6
fi
# Settings goes back to where it was opened from (Mac: SettingsReturn): from the floating clipboard, the clipboard
# comes back; from the window's own ··· menu, the X goes back to the page instead of closing the window.
$BIN --clipboard-store "$STORE" >/dev/null 2>&1
sleep 1.2
M=$(mainwin)
$BIN --clipboard --clipboard-store "$STORE" >/dev/null 2>&1
sleep 1
P=$(panel)
if [ -n "$M" ] && [ -n "$P" ]; then
    eval "$(xdotool getwindowgeometry --shell "$P")"
    xdotool mousemove $((X + 296)) $((Y + 31)) click 1; sleep 0.8          # ···
    xdotool mousemove $((X + 250)) $((Y + 151)) click 1; sleep 1.5         # Clipboard Settings
    check "the clipboard's Clipboard Settings opens Settings in the window, and the clipboard closes" "[ \"\$(width $M)\" = 560 ] && [ -z \"\$(panel)\" ]"
    xdotool windowactivate --sync "$M"; sleep 0.3
    key Escape; sleep 0.8
    check "Esc goes back to the window's start page at its own size, and the clipboard opens again" "[ \"\$(width $M)\" = 518 ] && [ -n \"\$(panel)\" ]"
    key Escape
    xdotool windowactivate --sync "$M"; sleep 0.3
    eval "$(xdotool getwindowgeometry --shell "$M")"
    xdotool mousemove $((X + 474)) $((Y + 1)) click 1; sleep 0.8           # ··· (openbox: Y is 22 px low)
    xdotool mousemove $((X + 420)) $((Y + 75)) click 1; sleep 1.5          # Settings
    check "the window's ··· menu opens Settings, with the version in the title bar" "[ \"\$(width $M)\" = 560 ] && [ \"\$(settings)\" = $M ]"
    key alt+F4; sleep 0.8
    check "the X in Settings goes back to the start page instead of closing the window, and the title is SnipBoard again" "[ -n \"\$(mainwin)\" ] && [ -z \"\$(settings)\" ] && [ \"\$(width $M)\" = 518 ]"
    key alt+F4; sleep 0.6
    check "the X on the start page closes the window" "[ -z \"\$(mainwin)\" ]"
    $BIN --settings --clipboard-store "$STORE" >/dev/null 2>&1
    sleep 1.5
    xdotool windowactivate --sync "$(settings)"; sleep 0.3
    key alt+F4; sleep 0.8
    check "opened with no window open, the X in Settings closes the window" "[ -z \"\$(settings)\" ] && [ -z \"\$(mainwin)\" ] && kill -0 $APP"
else
    check "the window and the clipboard open for the Settings checks" "false"
fi
$BIN --snip --clipboard-store "$STORE" >/dev/null 2>&1
sleep 1
check "snipboard --snip opens the overlay" "[ -n \"\$(overlay)\" ]"
xdotool mousemove 640 450 click 3; sleep 0.6
check "right-click cancels" "[ -z \"\$(overlay)\" ] && [ \$(saved) = 2 ]"

# ---- Stage 5: Text Extractor ----
/usr/lib/qt6/bin/qml tools/ocr-sample.qml >/dev/null 2>&1 &
SAMPLE=$!
sleep 2
cliptext() { xclip -selection clipboard -o -t UTF8_STRING 2>/dev/null; }
printf 'before text extractor' | copy -t UTF8_STRING
key super+shift+t; sleep 0.8
check "Meta+Shift+T opens Text Extractor" "[ -n \"\$(overlay)\" ]"
key Escape; sleep 0.5
check "Esc closes it and copies nothing" "[ -z \"\$(overlay)\" ] && [ \"\$(cliptext)\" = 'before text extractor' ]"
key super+shift+t; sleep 0.8
drag 610 110 1150 210; sleep 3
cliptext >"$OUT/ocr-area.txt"
check "dragging over text copies it and closes ($(head -c 60 "$OUT/ocr-area.txt" | tr '\n' '|'))" "[ -z \"\$(overlay)\" ] && grep -q 'Invoice 2026 for Linux' $OUT/ocr-area.txt && grep -q 'pat@example.com' $OUT/ocr-area.txt"
check "the text is in clipboard history" "grep -q 'Invoice 2026 for Linux' $STORE/index.json"
check "PP-OCR read it (the helper is running)" "pgrep -f 'snipboard --read-text' >/dev/null"
check "then the clipboard panel opens, and the Snipper Interface doesn't" "[ -n \"\$(panel)\" ] && [ -z \"\$(mainwin)\" ]"
import -window "$(panel)" "$OUT/panel-after-text.png" 2>/dev/null
eval "$(xdotool getwindowgeometry --shell "$(panel)")"
xdotool mousemove $((X + 64)) $((Y + 31)) click 1; sleep 1
check "the panel's Text extractor button opens it, with the panel out of the way" "[ -n \"\$(overlay)\" ] && [ -z \"\$(panel)\" ]"
key Escape; sleep 0.5
check "Esc then brings nothing back" "[ -z \"\$(overlay)\" ] && [ -z \"\$(panel)\" ] && [ -z \"\$(mainwin)\" ]"
$BIN --clipboard-store "$STORE" >/dev/null 2>&1; sleep 1.2
check "(the Snipper Interface is open)" "[ -n \"\$(mainwin)\" ]"
key super+shift+t; sleep 1
drag 610 160 1150 210; sleep 3
check "with the Snipper Interface open before, it stays away and the panel opens" "[ -n \"\$(panel)\" ] && [ -z \"\$(mainwin)\" ] && [ \"\$(cliptext)\" = 'Contact pat@example.com today' ]"
key Escape; sleep 0.5
xdotool windowactivate --sync "$TWIN"; sleep 0.4
key super+shift+t; sleep 0.8
xdotool mousemove 900 300 click 3; sleep 0.6   # the right-click menu (PowerToys): Automatic, English, a line, then Single line
xdotool mousemove 950 407 click 1; sleep 0.6
check "the right-click menu's Single line is saved" "grep -q '\"extractorSingleLine\": true' $STORE/settings.json"
drag 610 110 1150 210; sleep 3
check "Single line joins the lines (got '$(cliptext | head -c 70)')" "[ \"\$(cliptext)\" = 'Invoice 2026 for Linux Contact pat@example.com today' ]"
key super+shift+t; sleep 0.8
key s; sleep 0.4
check "the S key turns Single line off" "grep -q '\"extractorSingleLine\": false' $STORE/settings.json"
key t; sleep 0.4
check "the T key turns Table on" "grep -q '\"extractorTable\": true' $STORE/settings.json"
drag 610 410 1150 560; sleep 3
cliptext >"$OUT/ocr-table.txt"
check "Table separates the columns with tabs (got '$(tr '\t\n' '>|' <"$OUT/ocr-table.txt")')" "[ \"\$(cat $OUT/ocr-table.txt)\" = \"\$(printf 'Item\tQty\tPrice\nBlue pens\t4\t2.50\nPaper\t\t9.00')\" ]"
key super+shift+t; sleep 0.8
key t; sleep 0.4
key Escape; sleep 0.4
key super+shift+t; sleep 0.8
xdotool mousemove 670 235 click 1; sleep 3
check "a click copies the word under the pointer (got '$(cliptext | head -c 40)')" "[ -z \"\$(overlay)\" ] && [ \"\$(cliptext)\" = Tesseract ]"
$BIN --text-extractor --clipboard-store "$STORE" >/dev/null 2>&1
sleep 1
check "snipboard --text-extractor opens Text Extractor" "[ -n \"\$(overlay)\" ]"
printf 'before empty area' | copy -t UTF8_STRING
drag 700 270 1000 380; sleep 3
check "an area with no text keeps it open and copies nothing" "[ -n \"\$(overlay)\" ] && [ \"\$(cliptext)\" = 'before empty area' ]"
key Escape; sleep 0.5
key super+shift+s; sleep 0.8
key super+shift+t; sleep 0.4
drag 610 110 1150 210; sleep 3
check "Meta+Shift+T during a snip switches to Text Extractor" "[ -z \"\$(overlay)\" ] && grep -q 'Invoice 2026' <(cliptext) && [ \$(saved) = 2 ]"
kill $SAMPLE 2>/dev/null
/usr/lib/qt6/bin/qml tools/text-picture.qml -- "$OUT/text-picture.png" >/dev/null 2>&1
copy -t image/png -i "$OUT/text-picture.png"; sleep 4
check "a copied picture can be found by the words in it" "grep -q 'Quarterly budget meeting' $STORE/index.json"

check "the target got the pastes and nothing else" "! grep -q 'hunter2' $OUT/target.log"
echo "Kinds, newest first: $(kinds)"
echo "$pass passed, $fail failed. Pictures and logs in $OUT"
[ $fail = 0 ]
