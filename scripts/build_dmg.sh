#!/bin/zsh
# Builds dist/Gambora.app, signs it ad hoc and packs dist/Gambora-<version>.dmg with its checksum.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
DIST="$ROOT/dist"
APP="$DIST/Gambora.app"
VERSION="1.5.1"
BUILD="19"
NAME="Gambora-$VERSION.dmg"
DMG="$DIST/$NAME"
cd "$ROOT"

# Source paths compiled into messages must not name the machine that built them.
FLAGS=(-Xcc "-ffile-prefix-map=$ROOT=." -Xcxx "-ffile-prefix-map=$ROOT=.")
swift build -c release -j 2 --product GamboraApp "${FLAGS[@]}"
BIN="$(swift build -c release --show-bin-path "${FLAGS[@]}")"

rm -rf "$APP" "$DMG" "$DMG.sha256"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/GamboraApp" "$APP/Contents/MacOS/Gambora"
# Local symbols carry build paths and are not needed at run time.
strip -S -x "$APP/Contents/MacOS/Gambora"
cp -R "$BIN/mlx-swift_Cmlx.bundle" "$APP/Contents/Resources/"
test -s "$APP/Contents/Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
cp -R Sources/GamboraReplay/Classics "$APP/Contents/Resources/"
test "$(ls "$APP/Contents/Resources/Classics"/*.pgn | wc -l)" -eq 18
cp Resources/Gambora.icns "$APP/Contents/Resources/"
cp LICENSE NOTICE "$APP/Contents/Resources/"
cp -R LICENSES "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleDisplayName</key><string>Gambora</string>
    <key>CFBundleExecutable</key><string>Gambora</string>
    <key>CFBundleIconFile</key><string>Gambora</string>
    <key>CFBundleIdentifier</key><string>com.gambora.app</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Gambora</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.board-games</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHumanReadableCopyright</key><string>Copyright © 2026 David P. Rush. MIT License.</string>
    <key>NSLocalNetworkUsageDescription</key><string>Gambora finds and plays matches with other Macs on your local network.</string>
    <key>NSBonjourServices</key><array><string>_gambora._tcp</string><string>_gambora-probe._tcp</string></array>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key><string>com.gambora.app.invite</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>CFBundleURLSchemes</key><array><string>gambora</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist"

codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
test "$(lipo -archs "$APP/Contents/MacOS/Gambora")" = "arm64"
if grep -rlaF -e "$HOME" -e "$ROOT" "$APP"; then
    echo "The app contains a path from this Mac." >&2
    exit 1
fi

SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT
mkdir "$SCRATCH/volume"
ditto "$APP" "$SCRATCH/volume/Gambora.app"
ln -s /Applications "$SCRATCH/volume/Applications"
# Converting a finished image leaves no superseded chunks in the file.
hdiutil create -volname Gambora -srcfolder "$SCRATCH/volume" -format UDRO "$SCRATCH/plain.dmg"
hdiutil convert "$SCRATCH/plain.dmg" -format UDZO -o "$DMG"
hdiutil verify "$DMG"
(cd "$DIST" && shasum -a 256 "$NAME" | tee "$NAME.sha256")
shasum -a 256 "$APP/Contents/MacOS/Gambora"
