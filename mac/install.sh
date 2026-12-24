#!/bin/bash
# Installs the newest SnipBoard on this Mac, or updates the one that's there:
#
#   curl -fsSL https://raw.githubusercontent.com/CuratedCoding/Snipboard/main/mac/install.sh | bash
#
# It finds the newest release, downloads the disk image for this Mac's chip, checks it against the checksum GitHub
# gives for it, and puts SnipBoard in Applications. Settings, clipboard history and AI models are kept: they're stored
# outside the app. It never asks for your password.
set -euo pipefail

API="${SNIPBOARD_API:-https://api.github.com/repos/CuratedCoding/Snipboard/releases/latest}"
APPS="${SNIPBOARD_APPS:-/Applications}"       # another folder, for testing
ID="io.github.curatedcoding.snipboard"

stop() { echo "SnipBoard wasn't installed: $*" >&2; exit 1; }
WORK=""; MOUNT=""
tidy() {
    [ -n "$MOUNT" ] && hdiutil detach -quiet "$MOUNT" 2>/dev/null || true
    [ -n "$WORK" ] && rm -rf "$WORK" || true
}

# Everything is in a function that the last line calls, so a half-downloaded script does nothing.
main() {
    [ "$(uname -s)" = Darwin ] || stop "this is for Macs. For Linux, see https://github.com/CuratedCoding/Snipboard/releases"
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || stop "it needs macOS 14 or later."
    [ -w "$APPS" ] || stop "this account can't change $APPS. Use an administrator account."
    local kind=Intel
    # hw.optional.arm64 is 1 on an Apple chip, also in a Terminal that runs through Rosetta.
    if [ "$(sysctl -in hw.optional.arm64 2>/dev/null)" = 1 ]; then kind=Apple-silicon; fi

    WORK="$(mktemp -d)"; trap tidy EXIT
    echo "Looking for the newest SnipBoard..."
    curl -fsSL -o "$WORK/release.json" "$API" || stop "couldn't reach the releases page."
    local i=0 name="" url="" sum=""
    while name="$(plutil -extract "assets.$i.name" raw -o - "$WORK/release.json" 2>/dev/null)"; do
        case "$name" in SnipBoard-*-"$kind".dmg)
            url="$(plutil -extract "assets.$i.browser_download_url" raw -o - "$WORK/release.json")"
            sum="$(plutil -extract "assets.$i.digest" raw -o - "$WORK/release.json" 2>/dev/null || true)"
            break;;
        esac
        i=$((i + 1))
    done
    [ -n "$url" ] || stop "the newest release has no file for this Mac ($kind)."
    case "$sum" in sha256:*) ;; *) stop "the release has no checksum for $name.";; esac

    echo "Downloading $name..."
    curl -fL --progress-bar -o "$WORK/SnipBoard.dmg" "$url" || stop "the download failed."
    [ "sha256:$(shasum -a 256 "$WORK/SnipBoard.dmg" | cut -d' ' -f1)" = "$sum" ] || stop "the download doesn't match its checksum. Try again."

    mkdir "$WORK/image"
    hdiutil attach -quiet -nobrowse -readonly -mountpoint "$WORK/image" "$WORK/SnipBoard.dmg" || stop "the disk image didn't open."
    MOUNT="$WORK/image"
    codesign --verify --deep --strict "$MOUNT/SnipBoard.app" || stop "the app in the disk image is damaged."
    [ "$(plutil -extract CFBundleIdentifier raw -o - "$MOUNT/SnipBoard.app/Contents/Info.plist")" = "$ID" ] || stop "the disk image has a different app in it."

    # Copied beside the old one first, so a failed copy leaves the old one as it was.
    local new="$APPS/.SnipBoard-new.app" app="$APPS/SnipBoard.app"
    rm -rf "$new"
    ditto "$MOUNT/SnipBoard.app" "$new" || { rm -rf "$new"; stop "it couldn't be copied to $APPS."; }

    # The running copy from this folder, if any, has to end. (⌘Q only hides SnipBoard, so it's told directly.)
    local pid tries=0
    pid="$(pgrep -x -U "$(id -u)" -f "$app/Contents/MacOS/SnipBoard.*" || true)"
    if [ -n "$pid" ]; then
        echo "Closing SnipBoard..."
        kill $pid 2>/dev/null || true
        while kill -0 $pid 2>/dev/null && [ $tries -lt 50 ]; do sleep 0.1; tries=$((tries + 1)); done
    fi

    if [ -e "$app" ]; then mv "$app" "$WORK/old.app"; fi
    mv "$new" "$app" || { [ -e "$WORK/old.app" ] && mv "$WORK/old.app" "$app"; stop "it couldn't be put in $APPS."; }

    echo "SnipBoard $(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist") is in $APPS."
    if [ -z "${SNIPBOARD_NO_OPEN:-}" ]; then
        open "$app"
        echo "If macOS asks for Screen Recording or Accessibility, see SnipBoard's Settings > Permissions."
    fi
}

main
