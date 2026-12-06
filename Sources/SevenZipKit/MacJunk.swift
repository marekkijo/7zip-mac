// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Files macOS leaves in folders that are of no use inside an archive.
public enum MacJunk: String, CaseIterable, Codable, Identifiable, Sendable {
    case dsStore, appleDouble, macosx, spotlight, trashes, fseventsd, temporaryItems,
         documentRevisions, folderIcon

    public var id: String { rawValue }

    /// The name excluded at any depth. 7zz runs with -spd (no wildcards), so
    /// AppleDouble files ("._*") are found by `appleDoubleNames(in:)` instead.
    public var pattern: String {
        switch self {
        case .dsStore: return ".DS_Store"
        case .appleDouble: return "._*"
        case .macosx: return "__MACOSX"
        case .spotlight: return ".Spotlight-V100"
        case .trashes: return ".Trashes"
        case .fseventsd: return ".fseventsd"
        case .temporaryItems: return ".TemporaryItems"
        case .documentRevisions: return ".DocumentRevisions-V100"
        case .folderIcon: return "Icon\r"
        }
    }

    /// The name as shown in Settings.
    public var displayName: String { self == .folderIcon ? "Icon\\r" : pattern }

    /// 7zz switches that leave out `items` (except AppleDouble) wherever they are.
    public static func excludeSwitches(_ items: [MacJunk]) -> [String] {
        items.filter { $0 != .appleDouble }.map { "-xr!" + $0.pattern }
    }

    /// Exclude switches for the AppleDouble ("._name") files in or under `files`.
    /// FileManager's enumerator hides these files, so the folders are read with readdir.
    public static func appleDoubleSwitches(in files: [URL]) -> [String] {
        var names = Set<String>()
        func walk(_ path: String) {
            guard let d = opendir(path) else { return }
            defer { closedir(d) }
            while let ent = readdir(d) {
                let name = withUnsafeBytes(of: ent.pointee.d_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                if name == "." || name == ".." { continue }
                if name.hasPrefix("._") { names.insert(name) }
                if ent.pointee.d_type == DT_DIR { walk(path + "/" + name) }
            }
        }
        for f in files {
            if f.lastPathComponent.hasPrefix("._") { names.insert(f.lastPathComponent) }
            walk(f.path)
        }
        return names.sorted().map { "-xr!" + $0 }
    }
}
