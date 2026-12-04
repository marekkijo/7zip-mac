#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Xcode build phase (Full variant only): copies the official 7zz (with the RAR
# codec) from Vendor/ into Contents/MacOS and signs it. Get it with
# Tools/fetch_7zz.sh. The Lite variant uses Homebrew's 7zz instead.
set -e
case "${SWIFT_ACTIVE_COMPILATION_CONDITIONS}" in
    *LITE*) echo "Lite variant: not bundling 7zz"; exit 0 ;;
esac
SRC="${SRCROOT}/Vendor/7zz"
DEST="${TARGET_BUILD_DIR}/${EXECUTABLE_FOLDER_PATH}/7zz"
if [ ! -x "$SRC" ]; then
    echo "warning: Vendor/7zz is missing: this Full build has no bundled 7-Zip (RAR support). Run Tools/fetch_7zz.sh, then rebuild."
    rm -f "$DEST"
    exit 0
fi
cp -f "$SRC" "$DEST"
chmod 755 "$DEST"
# 7-Zip's license requires its license information next to the binary.
if [ ! -f "${SRCROOT}/Vendor/License.txt" ]; then
    echo "error: Vendor/License.txt is missing (7-Zip's license must ship with 7zz). Run Tools/fetch_7zz.sh."
    exit 1
fi
cp -f "${SRCROOT}/Vendor/License.txt" "${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/7-Zip License.txt"
# Notarization needs a secure timestamp; ad-hoc builds skip it (works offline).
ID="${EXPANDED_CODE_SIGN_IDENTITY:--}"
if [ "$ID" = "-" ]; then TS="--timestamp=none"; else TS="--timestamp"; fi
codesign --force --sign "$ID" --options runtime "$TS" "$DEST"
