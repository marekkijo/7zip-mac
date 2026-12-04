#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Downloads the official 7-Zip console build for macOS (from Igor Pavlov's
# GitHub releases, ip7z/7zip, which the 7-zip.org download page links to; it
# includes the RAR codec, unlike Homebrew's "sevenzip") into Vendor/, where
# the Full variant's build phase picks it up.
#
#   Tools/fetch_7zz.sh            # default version below
#   Tools/fetch_7zz.sh 2606       # a specific version (7-Zip 26.06)
#
# The archive's SHA-256 is printed; compare it with the one on 7-zip.org.
set -e
VERSION="${1:-2606}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAG="$(echo "$VERSION" | sed -E 's/^([0-9]{2})([0-9]{2})$/\1.\2/')"
URL="https://github.com/ip7z/7zip/releases/download/${TAG}/7z${VERSION}-mac.tar.xz"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
echo "Downloading $URL"
curl -fL --proto '=https' -o "$WORK/7z.tar.xz" "$URL"
shasum -a 256 "$WORK/7z.tar.xz"
mkdir "$WORK/x"
tar -xJf "$WORK/7z.tar.xz" -C "$WORK/x"
mkdir -p "$ROOT/Vendor"
cp -f "$WORK/x/7zz" "$ROOT/Vendor/7zz"
chmod 755 "$ROOT/Vendor/7zz"
[ -f "$WORK/x/License.txt" ] && cp -f "$WORK/x/License.txt" "$ROOT/Vendor/License.txt"
"$ROOT/Vendor/7zz" i | grep -E "[0-9A-F]+ Rar[1-5]" >/dev/null && echo "RAR codec: present" || echo "warning: no RAR codec found"
"$ROOT/Vendor/7zz" | sed -n 2p
