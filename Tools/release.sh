#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds one release variant of 7-Zip.app and packs it into a DMG.
#
#   Tools/release.sh <full|lite> <icon-set> [version]
#   Tools/release.sh full graphite 1.0.0
#
# Output: dist/7-Zip-<icon-set>.dmg (Full) or dist/7-Zip-<icon-set>-lite.dmg (Lite).
# The version comes from the git tag path of the release, so file names stay the
# same across versions and README links can use releases/latest/download/<file>.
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

NAME="7-Zip-${SET}${SUFFIX}"
DERIVED="build/release/${NAME}"
DIST="dist"
mkdir -p "$DIST"

set -- -project SevenZipManager.xcodeproj -scheme "$SCHEME" -configuration "$CONFIG" \
    -derivedDataPath "$DERIVED" DOC_ICON_SET="$SET"
[ -n "$VERSION" ] && set -- "$@" MARKETING_VERSION="$VERSION"
if [ -n "$SIGN_IDENTITY" ]; then
    set -- "$@" CODE_SIGN_IDENTITY="$SIGN_IDENTITY" DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
        CODE_SIGN_STYLE=Manual OTHER_CODE_SIGN_FLAGS="--timestamp"
fi
xcodebuild "$@" clean build

APP="$DERIVED/Build/Products/$CONFIG/7-Zip.app"
codesign --verify --deep --strict "$APP"

# DMG: the app plus a link to /Applications to drag it onto.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/7-Zip.app"
ln -s /Applications "$STAGE/Applications"
DMG="$DIST/${NAME}.dmg"
rm -f "$DMG"
hdiutil create -volname "7-Zip" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"

if [ -n "$SIGN_IDENTITY" ]; then
    codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"
fi
if [ -n "$NOTARY_KEY_PATH" ] && [ -n "$NOTARY_KEY_ID" ] && [ -n "$NOTARY_ISSUER_ID" ]; then
    xcrun notarytool submit "$DMG" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" \
        --issuer "$NOTARY_ISSUER_ID" --wait
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature -v "$DMG"
fi
echo "Built $DMG"
