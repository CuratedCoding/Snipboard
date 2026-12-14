#!/bin/bash
# Packages the app for installing on this Mac (name, id and version come from Info.plist):
#   dist/<Name>.app               the app (release build, icon, signed with $SIGN_ID, or ad hoc)
#                                 runs on both Apple chip and Intel Macs
#   dist/<Name>-<version>.dmg     disk image: open it and drag the app to Applications
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"
NAME="$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' Info.plist)"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' Info.plist)"

# One app for both kinds of Mac: built for Intel (x86_64) and Apple chips (arm64), then joined. This Mac's own kind
# is built last, so .build/release holds a program that runs here. ARCHS="arm64" builds for one kind only.
WORK="$(mktemp -d)"
HOST="$(uname -m)"
ARCHS="${ARCHS:-x86_64 arm64}"
SLICES=()
for A in $(printf '%s\n' $ARCHS | grep -vx "$HOST" || true) $(printf '%s\n' $ARCHS | grep -x "$HOST" || true); do
    swift build -c release --arch "$A"
    cp "$(swift build -c release --arch "$A" --show-bin-path)/$NAME" "$WORK/$NAME-$A"
    lipo "$WORK/$NAME-$A" -verify_arch "$A"
    SLICES+=("$WORK/$NAME-$A")
done
BIN="$WORK/$NAME-universal"
lipo -create "${SLICES[@]}" -output "$BIN"

# Replace binaries with a fresh file (copying over a running/signed binary in place makes
# macOS kill it on launch because its cached code signature no longer matches).
place() { cp "$1" "$2.tmp.$$" && mv -f "$2.tmp.$$" "$2"; }
place "$BIN" "./$NAME"

# Assemble a brand-new bundle every time (reusing an old one keeps its old date, and Finder then
# keeps showing a stale, blank icon), then swap it into dist/.
NEW="$WORK/$NAME.app"
mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources"
cp "$BIN" "$NEW/Contents/MacOS/$NAME"
cp Info.plist "$NEW/Contents/Info.plist"
# Every build gets its own build number (date and time), shown in Settings › About, so you can tell builds apart.
BUILD="$(date +%Y%m%d.%H%M)"
/usr/libexec/PlistBuddy -c "Set CFBundleVersion $BUILD" "$NEW/Contents/Info.plist"
printf 'APPL????' > "$NEW/Contents/PkgInfo"

# The engine for the built-in AI model, which only Intel Macs use (made by ai-engine/build-engine.sh).
ENGINE="ai-engine/x86_64"
if ! lipo "$BIN" -verify_arch x86_64; then
    :
elif [ -x "$ENGINE/llama-server" ]; then
    mkdir -p "$NEW/Contents/Helpers"
    cp "$ENGINE/llama-server" "$NEW/Contents/Helpers/llama-server"
    cp "$ENGINE/llama.cpp-LICENSE" "$NEW/Contents/Resources/llama.cpp-LICENSE"
else
    echo "note: no AI engine (see ai-engine/build-engine.sh), so on Intel Macs the built-in AI model is left out of this build"
fi

# Siri / Shortcuts metadata (App Intents): macOS only finds the app's intents and on-screen entities through
# Contents/Resources/Metadata.appintents, generated from the compiler's constant-value output by a tool that ships
# with Xcode (not the Command Line Tools). Skipped, with a note, when Xcode isn't installed.
XCODE_DEV="${XCODE_DEV:-/Applications/Xcode.app/Contents/Developer}"
if [ -x "$XCODE_DEV/Toolchains/XcodeDefault.xctoolchain/usr/bin/appintentsmetadataprocessor" ]; then
    OBJ=".build/out/Intermediates.noindex/$NAME.build/Release/$NAME-p.build/Objects-normal/$(uname -m)"
    ls "$PWD/$OBJ"/*.swiftconstvalues > "$WORK/consts.txt"
    : > "$WORK/meta.txt"; : > "$WORK/static.txt"
    DEVELOPER_DIR="$XCODE_DEV" xcrun appintentsmetadataprocessor --output "$NEW/Contents/Resources" \
        --toolchain-dir "$XCODE_DEV/Toolchains/XcodeDefault.xctoolchain" --module-name "$NAME" \
        --sdk-root "$(DEVELOPER_DIR="$XCODE_DEV" xcrun --sdk macosx --show-sdk-path)" \
        --xcode-version "$(DEVELOPER_DIR="$XCODE_DEV" xcodebuild -version | awk '/Build version/{print $3}')" \
        --platform-family macOS --deployment-target 14.0 --target-triple "$(uname -m)-apple-macos14.0" \
        --source-file-list "$PWD/$OBJ/$NAME.SwiftFileList" --swift-const-vals-list "$WORK/consts.txt" \
        --metadata-file-list "$WORK/meta.txt" --static-metadata-file-list "$WORK/static.txt" \
        --no-app-shortcuts-localization --deployment-aware-processing --force --quiet-warnings 2>&1 | grep -iv "^.*appintentsmetadataprocessor.*\(Starting\|Writing\|Metadata root\)" || true
    [ -d "$NEW/Contents/Resources/Metadata.appintents" ] || { echo "App Intents metadata was not generated" >&2; exit 1; }
else
    echo "note: Xcode not found, so Siri/Shortcuts metadata is left out of this build"
fi

# App icon, drawn by the app itself.
"$NEW/Contents/MacOS/$NAME" --make-icon "$WORK/AppIcon.iconset" >/dev/null
iconutil -c icns "$WORK/AppIcon.iconset" -o "$NEW/Contents/Resources/AppIcon.icns"

# Set SIGN_ID to a certificate in your keychain to keep macOS permissions between builds; "-" signs ad hoc.
SIGN_ID="${SIGN_ID:--}"
# The signature lets macOS remember the Screen Recording permission for this app.
codesign --force --deep --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$NEW"
codesign --verify --verbose=1 "$NEW"
touch "$NEW"

mkdir -p dist
APP="dist/$NAME.app"
if [ -d "$APP" ]; then mv "$APP" "$WORK/old-$NAME.app"; fi
mv "$NEW" "$APP"

# Disk image with a shortcut to Applications.
mkdir -p "$WORK/dmg"
cp -R "$APP" "$WORK/dmg/"
ln -s /Applications "$WORK/dmg/Applications"
hdiutil create -volname "$NAME $VERSION" -srcfolder "$WORK/dmg" -ov -format UDZO "dist/$NAME-$VERSION.dmg" >/dev/null
cp "dist/$NAME-$VERSION.dmg" "$NAME-$VERSION.dmg.tmp" && mv -f "$NAME-$VERSION.dmg.tmp" "$NAME-$VERSION.dmg"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/$NAME")) and dist/$NAME-$VERSION.dmg (copy: $NAME-$VERSION.dmg)"

# Source folder with everything needed to rebuild, plus a zip of it.
SRC="dist/$NAME-$VERSION-source"
mkdir -p "$SRC"
rsync -a --delete --exclude '.DS_Store' Package.swift Info.plist make-app.sh README.md Sources tests "$SRC/"
mkdir -p "$SRC/ai-engine" && cp ai-engine/build-engine.sh "$SRC/ai-engine/"
(cd dist && ditto -c -k --keepParent "$NAME-$VERSION-source" "$NAME-$VERSION-source.zip")
echo "Source folder: $SRC (and $SRC.zip)"
