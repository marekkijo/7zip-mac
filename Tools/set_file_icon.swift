// SPDX-License-Identifier: GPL-3.0-or-later
// Gives a file a custom Finder icon: swift set_file_icon.swift <icon.icns> <file>
// The icon is kept in the file's extended attributes (resource fork), so it shows
// in Finder on this Mac; downloads from the web usually drop it.
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let icon = NSImage(contentsOfFile: args[1]) else {
    FileHandle.standardError.write(Data("usage: set_file_icon.swift <icon.icns> <file>\n".utf8))
    exit(2)
}
exit(NSWorkspace.shared.setIcon(icon, forFile: args[2], options: []) ? 0 : 1)
