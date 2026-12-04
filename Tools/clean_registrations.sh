#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Removes stale LaunchServices / PlugInKit registrations of this app and its
# Finder extension left by old build folders (e.g. "7-Zip Manager.app"), so
# Finder uses the current build's extension and menu icon.
#
#   Tools/clean_registrations.sh "/path/to/7-Zip.app"   # keep only this copy
set -e
KEEP="${1:?usage: clean_registrations.sh /path/to/7-Zip.app}"
KEEP="$(cd "$(dirname "$KEEP")" && pwd)/$(basename "$KEEP")"
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
EXT_ID=com.marekkijo.SevenZipManager.FinderExtension

"$LSR" -dump 2>/dev/null | sed -n -E 's/^path: *(.*\/7-Zip( Manager)?\.app) \(0x[0-9a-f]+\)$/\1/p' | sort -u | while read -r app; do
    [ "$app" = "$KEEP" ] && continue
    echo "unregister: $app"
    [ -d "$app/Contents/PlugIns/FinderExtension.appex" ] && pluginkit -r "$app/Contents/PlugIns/FinderExtension.appex" 2>/dev/null || true
    "$LSR" -u "$app" 2>/dev/null || true
done

"$LSR" -f -R "$KEEP"
pluginkit -a "$KEEP/Contents/PlugIns/FinderExtension.appex"
pluginkit -e use -i "$EXT_ID" || true
echo "registered extension copies:"
pluginkit -mDAvvv -i "$EXT_ID" | grep -E "Path ="
echo "Restart Finder to reload the menu: killall Finder"
