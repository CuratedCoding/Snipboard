#!/bin/bash
# Packages the app (name, id and version come from Info.plist), separately for each kind of Mac:
#   dist/<Name>-<version>-Apple-silicon.dmg   disk images: open one and drag the app to Applications
#   dist/<Name>-<version>-Intel.dmg
#   dist/<Name>.app                           the app for this Mac (release build, icon, signed with $SIGN_ID, or ad hoc)
# ARCHS="arm64" or ARCHS="x86_64" makes only that one.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"
NAME="$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' Info.plist)"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' Info.plist)"

# This Mac's own kind is always built, last: it draws the icon and gives the Siri metadata, and .build/release then
# holds a program that runs here.
WORK="$(mktemp -d)"
HOST="$(uname -m)"
ARCHS="${ARCHS:-arm64 x86_64}"
for A in $(printf '%s\n' $ARCHS | grep -vx "$HOST" || true) "$HOST"; do
    swift build -c release --arch "$A"
    cp "$(swift build -c release --arch "$A" --show-bin-path)/$NAME" "$WORK/$NAME-$A"
    lipo "$WORK/$NAME-$A" -verify_arch "$A"
done

# Replace binaries with a fresh file (copying over a running/signed binary in place makes
# macOS kill it on launch because its cached code signature no longer matches).
place() { cp "$1" "$2.tmp.$$" && mv -f "$2.tmp.$$" "$2"; }
place "$WORK/$NAME-$HOST" "./$NAME"

# Every build gets its own build number (date and time), shown in Settings › About, so you can tell builds apart.
BUILD="$(date +%Y%m%d.%H%M)"
SHARED="$WORK/Resources"     # the same in both packages
mkdir -p "$SHARED" dist
for F in LICENSE THIRD-PARTY-NOTICES.md; do if [ -f "../$F" ]; then cp "../$F" "$SHARED/"; fi; done

# Siri / Shortcuts metadata (App Intents): macOS only finds the app's intents and on-screen entities through
# Contents/Resources/Metadata.appintents, generated from the compiler's constant-value output by a tool that ships
# with Xcode (not the Command Line Tools). Skipped, with a note, when Xcode isn't installed.
XCODE_DEV="${XCODE_DEV:-/Applications/Xcode.app/Contents/Developer}"
if [ -x "$XCODE_DEV/Toolchains/XcodeDefault.xctoolchain/usr/bin/appintentsmetadataprocessor" ]; then
    OBJ=".build/out/Intermediates.noindex/$NAME.build/Release/$NAME-p.build/Objects-normal/$(uname -m)"
    ls "$PWD/$OBJ"/*.swiftconstvalues > "$WORK/consts.txt"
    : > "$WORK/meta.txt"; : > "$WORK/static.txt"
    DEVELOPER_DIR="$XCODE_DEV" xcrun appintentsmetadataprocessor --output "$SHARED" \
        --toolchain-dir "$XCODE_DEV/Toolchains/XcodeDefault.xctoolchain" --module-name "$NAME" \
        --sdk-root "$(DEVELOPER_DIR="$XCODE_DEV" xcrun --sdk macosx --show-sdk-path)" \
        --xcode-version "$(DEVELOPER_DIR="$XCODE_DEV" xcodebuild -version | awk '/Build version/{print $3}')" \
        --platform-family macOS --deployment-target 14.0 --target-triple "$(uname -m)-apple-macos14.0" \
        --source-file-list "$PWD/$OBJ/$NAME.SwiftFileList" --swift-const-vals-list "$WORK/consts.txt" \
        --metadata-file-list "$WORK/meta.txt" --static-metadata-file-list "$WORK/static.txt" \
        --no-app-shortcuts-localization --deployment-aware-processing --force --quiet-warnings 2>&1 | grep -iv "^.*appintentsmetadataprocessor.*\(Starting\|Writing\|Metadata root\)" || true
    [ -d "$SHARED/Metadata.appintents" ] || { echo "App Intents metadata was not generated" >&2; exit 1; }
else
    echo "note: Xcode not found, so Siri/Shortcuts metadata is left out of this build"
fi

# App icon, drawn by the app itself.
"$WORK/$NAME-$HOST" --make-icon "$WORK/AppIcon.iconset" >/dev/null
iconutil -c icns "$WORK/AppIcon.iconset" -o "$SHARED/AppIcon.icns"

for A in $ARCHS; do
    # Assemble a brand-new bundle every time (reusing an old one keeps its old date, and Finder then
    # keeps showing a stale, blank icon), then swap it into dist/.
    NEW="$WORK/$A/$NAME.app"
    mkdir -p "$NEW/Contents/MacOS"
    cp "$WORK/$NAME-$A" "$NEW/Contents/MacOS/$NAME"
    cp -R "$SHARED" "$NEW/Contents/Resources"
    cp Info.plist "$NEW/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set CFBundleVersion $BUILD" "$NEW/Contents/Info.plist"
    printf 'APPL????' > "$NEW/Contents/PkgInfo"
    if [ "$A" = x86_64 ]; then
        KIND=Intel
        cp help/ai-help.html "$NEW/Contents/Resources/ai-help.html"   # "Help with AI models" in Settings
        # The engine for the built-in AI model, which only Intel Macs use (made by ai-engine/build-engine.sh).
        if [ -x ai-engine/x86_64/llama-server ]; then
            mkdir -p "$NEW/Contents/Helpers"
            cp ai-engine/x86_64/llama-server "$NEW/Contents/Helpers/llama-server"
            cp ai-engine/x86_64/llama.cpp-LICENSE "$NEW/Contents/Resources/llama.cpp-LICENSE"
        else
            echo "note: no AI engine (see ai-engine/build-engine.sh), so the built-in AI model is left out of the Intel package"
        fi
    else
        KIND=Apple-silicon
        # Only the Intel version's AI features connect to servers.
        plutil -remove NSAppTransportSecurity "$NEW/Contents/Info.plist"
        plutil -remove NSLocalNetworkUsageDescription "$NEW/Contents/Info.plist"
    fi

    # Set SIGN_ID to a certificate in your keychain to keep macOS permissions between builds; "-" signs ad hoc.
SIGN_ID="${SIGN_ID:--}"
# The signature lets macOS remember the Screen Recording permission for this app.
    codesign --force --deep --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$NEW"
    codesign --verify --verbose=1 "$NEW"
    touch "$NEW"

    # Disk image with a shortcut to Applications.
    DMG="$NAME-$VERSION-$KIND.dmg"
    mkdir -p "$WORK/dmg-$A"
    cp -R "$NEW" "$WORK/dmg-$A/"
    ln -s /Applications "$WORK/dmg-$A/Applications"
    hdiutil create -volname "$NAME $VERSION" -srcfolder "$WORK/dmg-$A" -ov -format UDZO "dist/$DMG" >/dev/null
    echo "Built dist/$DMG"
    if [ "$A" = "$HOST" ]; then
        APP="dist/$NAME.app"
        if [ -d "$APP" ]; then mv "$APP" "$WORK/old-$NAME.app"; fi
        mv "$NEW" "$APP"
        echo "Built $APP"
    fi
done

# Source folder with everything needed to rebuild, plus a zip of it.
SRC="dist/$NAME-$VERSION-source"
mkdir -p "$SRC"
rsync -a --delete --exclude '.DS_Store' Package.swift Info.plist make-app.sh README.md Sources tests help "$SRC/"
mkdir -p "$SRC/ai-engine" && cp ai-engine/build-engine.sh "$SRC/ai-engine/"
(cd dist && ditto -c -k --keepParent "$NAME-$VERSION-source" "$NAME-$VERSION-source.zip")
echo "Source folder: $SRC (and $SRC.zip)"
