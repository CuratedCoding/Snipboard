#!/bin/bash
# tests/reinstall-check.sh <previous.dmg> <new.dmg>: would installing the new version over the previous one keep
# everything? macOS ties settings, the keychain (AI server keys) and permissions to the app's ID and its signing
# certificate, and the AI models are in a folder named by the program. All of that must be the same in both.
set -euo pipefail
W="$(mktemp -d)"; trap 'for n in old new; do hdiutil detach -quiet "$W/$n" 2>/dev/null || true; done; rm -rf "$W"' EXIT
bad=0
same() { if [ "$2" = "$3" ] && [ -n "$2" ]; then echo "same  $1"; else echo "DIFFERENT  $1"; echo "   before: $2"; echo "   now:    $3"; bad=1; fi; }
mkdir "$W/old" "$W/new"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$W/old" "$1"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$W/new" "$2"
id() { plutil -extract CFBundleIdentifier raw -o - "$W/$1/SnipBoard.app/Contents/Info.plist"; }
req() { codesign -d -r- "$W/$1/SnipBoard.app" 2>/dev/null; }
ver() { plutil -extract CFBundleShortVersionString raw -o - "$W/$1/SnipBoard.app/Contents/Info.plist"; }
places() { strings -a "$W/$1/SnipBoard.app/Contents/MacOS/SnipBoard" | grep -E '^(Application Support|AIModels|Models|clipboard|Clipboard)(/|$)|^io\.github\.' | sort -u | tr '\n' ' '; }
echo "$(ver old) -> $(ver new)"
codesign --verify --deep --strict "$W/new/SnipBoard.app" && echo "ok    signature"
same "app ID (settings, sign-in item)" "$(id old)" "$(id new)"
same "signing requirement (permissions, keychain)" "$(req old)" "$(req new)"
same "storage names in the program" "$(places old)" "$(places new)"
[ $bad = 0 ] && echo "Reinstalling keeps everything." || { echo "Reinstalling would lose something."; exit 1; }
