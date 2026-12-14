# The full text beside the panel when the mouse rests on a cut-off tile. Private display :95, throwaway history.
cd "$(dirname "$0")/.."
T=$(mktemp -d /tmp/sbhover.XXXX); export HOME=$T XDG_CONFIG_HOME=$T/c XDG_CACHE_HOME=$T/k XDG_DATA_HOME=$T/d XDG_RUNTIME_DIR=$T/r DISPLAY=:95 QT_QPA_PLATFORM=xcb LANG=C.UTF-8
mkdir -p $T/c $T/k $T/d $T/r; chmod 700 $T/r
O=target/hover-test; rm -rf $O; mkdir -p $O
Xvfb :95 -screen 0 1280x900x24 -nolisten tcp >/dev/null 2>&1 & V=$!
A= W=
trap 'kill $A $W 2>/dev/null; sleep 0.3; kill $V 2>/dev/null; rm -rf $T' EXIT
sleep 1; openbox >/dev/null 2>&1 & W=$!
sleep 1; target/release/snipboard --background --clipboard-store $T/s >$O/run.log 2>&1 & A=$!
sleep 3
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }
cp1() { printf "$1" | timeout 3 xclip -selection clipboard -loops 1 -quiet >/dev/null 2>&1; sleep 0.8; }
full() { xdotool search --onlyvisible --name '^SnipBoard Full Text$' 2>/dev/null | head -1; }
panel() { xdotool search --onlyvisible --name '^SnipBoard Clipboard$' 2>/dev/null | head -1; }
shot() { import -window root $O/$1.png; }
cp1 "$(python3 -c 'print(" ".join("Line %d of a very long document that goes on."%i for i in range(1,400)))')"
cp1 'One short line'
cp1 'A long paragraph that goes on and on without any line breaks so that it has to be wrapped by the tile itself, again and again, until there is no room left for the rest of it and the end of the text has to be left out of the picture entirely, whatever it says there, which nobody can see.'
cp1 'I never worry about\ndiets. The only carrots\nthat interest me are the\nnumber you get in a\ndiamond.'
xdotool mousemove 5 5
target/release/snipboard --clipboard --clipboard-store $T/s >/dev/null 2>&1; sleep 1.5
P=$(panel); eval "$(xdotool getwindowgeometry --shell $P)"; echo "panel $X,$Y ${WIDTH}x$HEIGHT"
at() { xdotool mousemove $((X + 120)) $((Y + $1)); sleep 0.05; xdotool mousemove $((X + 124)) $((Y + $1 + 1)); }
check "nothing beside the panel at first" "[ -z \"\$(full)\" ]"
at 130; sleep 0.2
check "not straight away" "[ -z \"\$(full)\" ]"
sleep 1; check "resting on the quote shows all of it" "[ -n \"\$(full)\" ]"; shot quote
check "the panel stays open and keeps the keyboard" "[ \"\$(xdotool getwindowfocus)\" = $P ]"
at 230; sleep 1.2; check "moving to the long paragraph shows that" "[ -n \"\$(full)\" ]"; shot paragraph
at 330; sleep 1.2; check "a short tile shows nothing" "[ -z \"\$(full)\" ]"
at 420; sleep 1.2; check "a very long text shows its start" "[ -n \"\$(full)\" ]"; shot long
xdotool click 3; sleep 0.8; check "a menu closes it" "[ -z \"\$(full)\" ]"; xdotool key Escape; sleep 0.3
xdotool mousemove 5 5; sleep 0.5; check "leaving the panel closes it" "[ -z \"\$(full)\" ]"
xdotool windowfocus $P; xdotool type carrots; sleep 0.8; shot search0; at 170; sleep 1.2; check "it works while searching" "[ -n \"\$(full)\" ]"; shot search
xdotool key Escape Escape Escape; sleep 0.8
check "closing the panel closes it" "[ -z \"\$(full)\" ] && [ -z \"\$(panel)\" ]"
echo "$pass passed, $fail failed"; cat $O/run.log
