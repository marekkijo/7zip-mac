#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds one release variant of 7-Zip.app and packs it into a DMG.
#
#   Tools/release.sh <full|lite> <icon-set> [version]
#   Tools/release.sh full graphite 1.0.0
#
# Output: dist/7-Zip-<version>.dmg and dist/7-Zip-<version>-lite.dmg for the default
# Graphite set, dist/7-Zip-<version>-<icon-set>.dmg and -<icon-set>-lite.dmg for the others.
# Without [version] the version is MARKETING_VERSION from project.yml.
# The DMG has the app icon as its volume icon and a laid-out window (background
# from Tools/make_dmg_background.swift); the layout needs Finder (AppleScript).
# Release builds pass the version from the git tag.
#
# Signing and notarization are optional and driven by environment variables:
#   SIGN_IDENTITY     e.g. "Developer ID Application: Name (TEAMID)"; unset = ad-hoc
#   DEVELOPMENT_TEAM  Apple team id (with SIGN_IDENTITY)
#   NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER_ID
#                     App Store Connect API key; all set = notarize and staple
# Full needs Vendor/7zz (Tools/fetch_7zz.sh).
set -e
VARIANT="$1"; SET="$2"; VERSION="${3:-}"
[ -n "$VARIANT" ] && [ -n "$SET" ] || { sed -n 2,16p "$0"; exit 2; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

case "$VARIANT" in
    full) SCHEME=SevenZipManager;      CONFIG=Release;      SUFFIX="" ;;
    lite) SCHEME=SevenZipManager-Lite; CONFIG=Release-Lite; SUFFIX="-lite" ;;
    *) echo "variant must be full or lite"; exit 2 ;;
esac
if [ "$VARIANT" = full ] && [ ! -x Vendor/7zz ]; then
    echo "error: Vendor/7zz missing; run Tools/fetch_7zz.sh first"; exit 1
fi

DERIVED="build/release/7-Zip-${SET}${SUFFIX}"
APPVERSION="${VERSION:-$(sed -n 's/^ *MARKETING_VERSION: *"\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' project.yml | head -1)}"
NAME="7-Zip-${APPVERSION}-${SET}${SUFFIX}"
[ "$SET" = graphite ] && NAME="7-Zip-${APPVERSION}${SUFFIX}"
DIST="dist"
mkdir -p "$DIST"

# App icon matching the document icon set: the bundle icon and the Dock icon selected by default.
case "$SET" in
    graphite|accent) ICON_STYLE=graphite ;;
    light|accent-light) ICON_STYLE=light ;;
    dark|accent-dark) ICON_STYLE=dark ;;
    classic) ICON_STYLE=classic ;;
    accent-silver) ICON_STYLE=glass ;;
    accent-midnight) ICON_STYLE=blue ;;
    *) echo "unknown icon set: $SET"; exit 2 ;;
esac
ICON_NAME="BundleIcon-$ICON_STYLE"
[ "$ICON_STYLE" = graphite ] && ICON_NAME=AppIcon

set -- -project SevenZipManager.xcodeproj -scheme "$SCHEME" -configuration "$CONFIG" \
    -derivedDataPath "$DERIVED" DOC_ICON_SET="$SET" APP_ICON_STYLE="$ICON_STYLE" APP_ICON_NAME="$ICON_NAME"
[ -n "$VERSION" ] && set -- "$@" MARKETING_VERSION="$VERSION"
if [ -n "$SIGN_IDENTITY" ]; then
    set -- "$@" CODE_SIGN_IDENTITY="$SIGN_IDENTITY" DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
        CODE_SIGN_STYLE=Manual OTHER_CODE_SIGN_FLAGS="--timestamp" \
        CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO
fi
xcodebuild "$@" clean build

APP="$DERIVED/Build/Products/$CONFIG/7-Zip.app"
codesign --verify --deep --strict "$APP"
# Notarization rejects executables with the debugging entitlement.
if [ -n "$SIGN_IDENTITY" ]; then
    for BIN in "$APP" "$APP/Contents/PlugIns/FinderExtension.appex" "$APP/Contents/PlugIns/DockTilePlugin.docktileplugin"; do
        if codesign -d --entitlements - "$BIN" 2>/dev/null | grep -q get-task-allow; then
            echo "error: $BIN has the get-task-allow entitlement"; exit 1
        fi
    done
fi
ICNS="$APP/Contents/Resources/$ICON_NAME.icns"

# DMG: the app plus a link to /Applications to drag it onto, in a laid-out window.
STAGE="$(mktemp -d)"
WORK="$(mktemp -d)"
MOUNT=""
cleanup() {
    [ -n "$MOUNT" ] && hdiutil detach "$MOUNT" -force >/dev/null 2>&1 || true
    rm -rf "$STAGE" "$WORK"
}
trap cleanup EXIT
ditto "$APP" "$STAGE/7-Zip.app"
ln -s /Applications "$STAGE/Applications"
mkdir "$STAGE/.background"
swift Tools/make_dmg_background.swift "$WORK/bg.png" 1
swift Tools/make_dmg_background.swift "$WORK/bg@2x.png" 2
tiffutil -cathidpicheck "$WORK/bg.png" "$WORK/bg@2x.png" -out "$STAGE/.background/background.tiff"

VOLNAME="7-Zip"
# Room for Finder's .DS_Store.
SIZE=$(( $(du -sm "$STAGE" | cut -f1) + 20 ))
hdiutil create -volname "$VOLNAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -size "${SIZE}m" -ov "$WORK/rw.dmg"
MOUNT="$(hdiutil attach "$WORK/rw.dmg" -readwrite -noverify -noautoopen | awk -F'\t' '/\/Volumes\//{print $NF}')"
SetFile -a V "$MOUNT/.background"
# Window: 660 x 400 pt, icons 128 pt, app left, Applications right (as drawn on the background).
if ! osascript <<APPLESCRIPT
tell application "Finder"
    -- By path: another volume named 7-Zip may be mounted.
    tell folder (POSIX file "$MOUNT" as alias)
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 120, 860, 548}
        set opts to the icon view options of container window
        set arrangement of opts to not arranged
        set icon size of opts to 128
        set text size of opts to 13
        set background picture of opts to file ".background:background.tiff"
        set position of item "7-Zip.app" of container window to {165, 175}
        set position of item "Applications" of container window to {495, 175}
        update without registering applications
        delay 1
        close
    end tell
end tell
APPLESCRIPT
then
    echo "warning: Finder layout failed (Automation permission for Finder?); the DMG window is not laid out"
fi
# Volume icon, added after the layout (Finder removes it while laying out).
cp "$ICNS" "$MOUNT/.VolumeIcon.icns"
SetFile -a V "$MOUNT/.VolumeIcon.icns"
SetFile -a C "$MOUNT"
sync
hdiutil detach "$MOUNT" >/dev/null
MOUNT=""
DMG="$DIST/${NAME}.dmg"
rm -f "$DMG"
hdiutil convert "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG"

if [ -n "$SIGN_IDENTITY" ]; then
    codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"
fi
if [ -n "$NOTARY_KEY_PATH" ] && [ -n "$NOTARY_KEY_ID" ] && [ -n "$NOTARY_ISSUER_ID" ]; then
    set -- --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID"
    OUT="$(xcrun notarytool submit "$DMG" "$@" --wait --output-format json)"
    echo "$OUT"
    ID="$(echo "$OUT" | /usr/bin/plutil -extract id raw -o - -)"
    STATUS="$(echo "$OUT" | /usr/bin/plutil -extract status raw -o - -)"
    if [ "$STATUS" != "Accepted" ]; then
        xcrun notarytool log "$ID" "$@"
        echo "error: notarization $STATUS"; exit 1
    fi
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature -v "$DMG"
fi
# File icon in Finder (an extended attribute, outside the signed and stapled data).
xcrun swift Tools/set_file_icon.swift "$ICNS" "$DMG" \
    || echo "warning: could not set the DMG file icon"
echo "Built $DMG"
