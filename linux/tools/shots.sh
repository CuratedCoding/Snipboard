#!/bin/bash
# Pictures of the clipboard panel, the Settings window, the Snipper Interface, the editor, the snipping toolbar and the notification with the Mac app's sample entries, drawn with real OpenGL on a private Xvfb
# display (the offscreen platform has no shader effects, so image thumbnails would be missing).
# Run from the linux folder:  bash tools/shots.sh [out-folder]
set -u
out=${1:-target/shots}
mkdir -p "$out"
export LANG=C.UTF-8
Xvfb :98 -screen 0 1280x900x24 >/dev/null 2>&1 &
xpid=$!
trap 'kill $xpid 2>/dev/null' EXIT
sleep 1
for s in ${STATES:-clipboard clipboard-dark clipboard-select clipboard-search settings settings-clipboard settings-dark settings-text snipper snipper-modemenu snipper-delaymenu snipper-moremenu editor editor-compact editor-text capture extractor toast}; do
    DISPLAY=:98 QT_QPA_PLATFORM=xcb timeout 20 target/release/snipboard --screenshot "$out/$s.png" --state "$s" 2>&1 | grep -v '^$' | head -5
done
ls "$out"
