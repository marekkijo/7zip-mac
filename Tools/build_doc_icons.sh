#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Xcode build phase: renders the per-format document icons of the chosen set
# (build setting DOC_ICON_SET, default graphite) into the app's Resources. They
# are rendered again only when Tools/make_doc_icons.swift or the icon list changed.
set -e
TOOLS="${SRCROOT}/Tools"
SET="${DOC_ICON_SET:-graphite}"
OUT="${DERIVED_FILE_DIR}/DocIcons-${SET}"
STAMP="${OUT}/.stamp"
if [ ! -f "$STAMP" ] || [ "$TOOLS/make_doc_icons.swift" -nt "$STAMP" ] || [ "$TOOLS/doc-icons.txt" -nt "$STAMP" ]; then
    rm -rf "$OUT"
    mkdir -p "$OUT"
    # Run with a clean environment: the build's SDK/arch variables confuse the interpreter.
    env -i HOME="$HOME" PATH="/usr/bin:/bin" DEVELOPER_DIR="${DEVELOPER_DIR}" \
        xcrun swift "$TOOLS/make_doc_icons.swift" "$TOOLS/doc-icons.txt" "$OUT" "$SET"
    touch "$STAMP"
fi
DEST="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"
mkdir -p "$DEST"
# Copy only icons that differ, so an unchanged build leaves the signed bundle alone.
for f in "$OUT"/*.icns; do
    cmp -s "$f" "$DEST/$(basename "$f")" || cp -f "$f" "$DEST/"
done
