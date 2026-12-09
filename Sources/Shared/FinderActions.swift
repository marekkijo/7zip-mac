// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Commands offered in the Finder context menu, in Windows 7-Zip's order. The
/// Finder Sync extension never runs 7zz itself: it hands the command to the
/// main app via a URL.
enum FinderAction: String, CaseIterable, Identifiable {
    case open
    case openAs
    case extractFiles
    case extractHere
    case extractToFolder
    case test
    case addToArchive
    case emailArchive
    case addTo7z
    case email7z
    case addToZip
    case emailZip
    case checksumCRC32
    case checksumCRC64
    case checksumXXH64
    case checksumMD5
    case checksumSHA1
    case checksumSHA256
    case checksumSHA384
    case checksumSHA512
    case checksumSHA3_256
    case checksumBLAKE2sp
    case checksumAll
    case checksumFile
    case checksumFileSHA1
    case checksumFileSHA512
    case checksumFileMD5
    case testChecksum

    var id: String { rawValue }

    /// Shown only when at least one selected item looks like an archive.
    var needsArchive: Bool {
        [.open, .extractFiles, .extractHere, .extractToFolder, .test].contains(self)
    }

    /// Items of the "CRC SHA" submenu.
    var isChecksum: Bool { rawValue.hasPrefix("checksum") || self == .testChecksum }

    /// Menu title; `name` is the archive/file base name used in "Extract to" / "Add to".
    func title(name: String?, multiple: Bool) -> String {
        switch self {
        case .open: return String(localized: "Open archive", bundle: MenuLanguage.bundle)
        case .openAs: return String(localized: "Open as archive", bundle: MenuLanguage.bundle)
        case .extractFiles: return String(localized: "Extract files…", bundle: MenuLanguage.bundle)
        case .extractHere: return String(localized: "Extract Here", bundle: MenuLanguage.bundle)
        case .extractToFolder:
            return multiple ? String(localized: "Extract each archive to separate folder", bundle: MenuLanguage.bundle)
                            : String(localized: "Extract to \"\(name ?? "…")/\"", bundle: MenuLanguage.bundle)
        case .test: return String(localized: "Test archive", bundle: MenuLanguage.bundle)
        case .addToArchive: return String(localized: "Add to archive…", bundle: MenuLanguage.bundle)
        case .emailArchive: return String(localized: "Compress and email…", bundle: MenuLanguage.bundle)
        case .addTo7z: return String(localized: "Add to \"\(name ?? "Archive.7z")\"", bundle: MenuLanguage.bundle)
        case .addToZip: return String(localized: "Add to \"\(name ?? "Archive.zip")\"", bundle: MenuLanguage.bundle)
        case .email7z: return String(localized: "Compress to \"\(name ?? "Archive.7z")\" and email", bundle: MenuLanguage.bundle)
        case .emailZip: return String(localized: "Compress to \"\(name ?? "Archive.zip")\" and email", bundle: MenuLanguage.bundle)
        case .checksumFile, .checksumFileSHA1, .checksumFileSHA512, .checksumFileMD5:
            return "\(HashMethods.displayName(checksumFileMethod ?? "")) -> \(name ?? "*").\(checksumFileExtension ?? "")"
        case .testChecksum: return String(localized: "Test archive : Checksum", bundle: MenuLanguage.bundle)
        case .checksumAll: return "*"
        default: return HashMethods.displayName(hashMethod ?? "")
        }
    }

    /// Label used in Settings.
    var settingsTitle: String {
        switch self {
        case .openAs: return String(localized: "Open as archive ›")
        case .extractToFolder: return String(localized: "Extract to \"name/\"")
        case .addTo7z: return String(localized: "Add to \"name.7z\"")
        case .addToZip: return String(localized: "Add to \"name.zip\"")
        case .email7z: return String(localized: "Compress to \"name.7z\" and email")
        case .emailZip: return String(localized: "Compress to \"name.zip\" and email")
        case .checksumAll: return String(localized: "CRC SHA › * (all)")
        case .checksumFile, .checksumFileSHA1, .checksumFileSHA512, .checksumFileMD5:
            return "CRC SHA › \(HashMethods.displayName(checksumFileMethod ?? "")) -> name.\(checksumFileExtension ?? "")"
        default:
            return isChecksum ? "CRC SHA › \(title(name: nil, multiple: false))" : title(name: nil, multiple: false)
        }
    }

    /// "SHA-256 -> name.sha256" and its siblings: the file's extension (7zz picks
    /// the hash method from it).
    var checksumFileExtension: String? {
        switch self {
        case .checksumFile: return "sha256"
        case .checksumFileSHA1: return "sha1"
        case .checksumFileSHA512: return "sha512"
        case .checksumFileMD5: return "md5"
        default: return nil
        }
    }

    var checksumFileMethod: String? {
        switch self {
        case .checksumFile: return "SHA256"
        case .checksumFileSHA1: return "SHA1"
        case .checksumFileSHA512: return "SHA512"
        case .checksumFileMD5: return "MD5"
        default: return nil
        }
    }

    /// 7zz -scrc method name for checksum actions.
    var hashMethod: String? {
        switch self {
        case .checksumCRC32: return "CRC32"
        case .checksumCRC64: return "CRC64"
        case .checksumXXH64: return "XXH64"
        case .checksumMD5: return "MD5"
        case .checksumSHA1: return "SHA1"
        case .checksumSHA256: return "SHA256"
        case .checksumSHA384: return "SHA384"
        case .checksumSHA512: return "SHA512"
        case .checksumSHA3_256: return "SHA3-256"
        case .checksumBLAKE2sp: return "BLAKE2sp"
        case .checksumAll: return "*"
        default: return nil
        }
    }
}

/// Language of the Finder menu: the app's choice (Settings › Language), shared with
/// the extension through the app's defaults; "" = the system language.
enum MenuLanguage {
    static let key = "FinderMenuLanguage"
    /// Bundle the menu titles are read from (the extension's chosen .lproj, or main).
    nonisolated(unsafe) static var bundle: Bundle = .main

    /// Picks the .lproj of `code` in `base` ("" or missing = the system language).
    static func select(_ code: String?, in base: Bundle = .main) {
        guard let code, !code.isEmpty,
              let path = base.path(forResource: code, ofType: "lproj")
                ?? base.path(forResource: String(code.prefix(2)), ofType: "lproj"),
              let b = Bundle(path: path) else {
            bundle = base
            return
        }
        bundle = b
    }
}

/// Hash methods of 7-Zip's "CRC SHA" menu.
enum HashMethods {
    /// 7zz -scrc names, in Windows 7-Zip's menu order; "*" = all.
    static let all = ["CRC32", "CRC64", "XXH64", "MD5", "SHA1", "SHA256", "SHA384", "SHA512", "SHA3-256", "BLAKE2sp", "*"]

    static func displayName(_ method: String) -> String {
        switch method {
        case "CRC32": return "CRC-32"
        case "CRC64": return "CRC-64"
        case "SHA1": return "SHA-1"
        case "SHA256": return "SHA-256"
        case "SHA384": return "SHA-384"
        case "SHA512": return "SHA-512"
        default: return method
        }
    }

    /// Extensions of checksum files 7-Zip can test ("Test archive : Checksum").
    static let checksumFileExtensions: Set<String> = [
        "sha256", "sha512", "sha384", "sha224", "sha1", "sha2", "sha3", "sha", "md5", "blake2sp", "blake2s",
        "blake2b", "xxh64", "crc32", "crc64", "cksum", "sha3-256", "sha3-384", "sha3-512", "sha3-224",
    ]
}

/// Formats offered in "Open as archive ›": `*` = any handler, `#` = parser (finds
/// embedded archives), `#:e` = parser with all signatures, then forced types.
enum OpenAsTypes {
    static var all: [String] {
        #if LITE
        return ["*", "#", "#:e", "7z", "zip", "tar", "gzip", "bzip2", "xz", "cab", "iso", "udf", "wim", "dmg", "hfs", "apfs", "xar", "squashfs"]
        #else
        return ["*", "#", "#:e", "7z", "zip", "rar", "tar", "gzip", "bzip2", "xz", "cab", "iso", "udf", "wim", "dmg", "hfs", "apfs", "xar", "squashfs"]
        #endif
    }
}

/// Color of the 7-Zip icon in the Finder menu. Finder ignores template images
/// from Finder Sync extensions, so the extension tints the icon itself.
enum MenuIconColor: String, CaseIterable, Identifiable {
    case auto, black, white
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: "Auto"
        case .black: "Black"
        case .white: "White"
        }
    }
}

/// Settings shared between the app (read/write) and the Finder extension (read-only,
/// via a sandbox shared-preference exception for the app's defaults domain).
enum FinderMenuSettings {
    static let appDomain = "com.marekkijo.SevenZipManager"
    static let cascadedKey = "FinderMenuCascaded"
    static let iconsKey = "FinderMenuIcons"
    static let iconColorKey = "FinderMenuIconColor"
    static let hiddenKey = "FinderMenuHiddenItems"
    static let tokenKey = "FinderMenuToken"
    static let urlScheme = "sevenzipmanager"

    static let defaultHidden: Set<FinderAction> = [
        .openAs, .checksumFileSHA1, .checksumFileSHA512, .checksumFileMD5, .checksumCRC64, .checksumXXH64, .checksumMD5, .checksumSHA384, .checksumSHA512, .checksumSHA3_256,
        .checksumBLAKE2sp, .checksumAll,
    ]

    /// Set by the app when a RAR tool the user installed was found (Lite: the
    /// Finder menu then offers its items for .rar files too).
    static let rarToolKey = "RarToolAvailable"

    static var archiveExtensions: Set<String> {
        #if LITE
        let d = Bundle.main.bundleIdentifier == appDomain ? .standard : (UserDefaults(suiteName: appDomain) ?? .standard)
        if d.bool(forKey: rarToolKey) { return ArchiveFormats.extensions.union(ArchiveFormats.rarExtensions) }
        #endif
        return ArchiveFormats.extensions
    }

    static func isArchive(_ url: URL) -> Bool {
        archiveExtensions.contains(url.pathExtension.lowercased())
    }

    static func isChecksumFile(_ url: URL) -> Bool {
        HashMethods.checksumFileExtensions.contains(url.pathExtension.lowercased())
    }

    static func cascaded(_ d: UserDefaults) -> Bool {
        d.object(forKey: cascadedKey) as? Bool ?? true
    }

    static func icons(_ d: UserDefaults) -> Bool {
        d.object(forKey: iconsKey) as? Bool ?? true
    }

    static func iconColor(_ d: UserDefaults) -> MenuIconColor {
        d.string(forKey: iconColorKey).flatMap(MenuIconColor.init(rawValue:)) ?? .auto
    }

    static func hidden(_ d: UserDefaults) -> Set<FinderAction> {
        guard let raw = d.stringArray(forKey: hiddenKey) else { return defaultHidden }
        var set = Set(raw.compactMap(FinderAction.init(rawValue:)))
        // Items added in later versions start with their default visibility.
        let known = Set(d.stringArray(forKey: hiddenKey + "Known") ?? FinderAction.legacyItems)
        set.formUnion(defaultHidden.filter { !known.contains($0.rawValue) })
        return set
    }

    static func setHidden(_ hidden: Set<FinderAction>, _ d: UserDefaults) {
        d.set(hidden.map(\.rawValue), forKey: hiddenKey)
        d.set(FinderAction.allCases.map(\.rawValue), forKey: hiddenKey + "Known")
    }

    /// "photos.tar.gz" -> "photos", "a.7z.001" -> "a", "a.part1.rar" -> "a"
    /// (the app and the Finder menu use the same name).
    static func archiveBaseName(_ url: URL) -> String {
        var name = url.lastPathComponent
        let strip = ["001", "gz", "bz2", "xz", "zst", "lzma", "z"]
        var changed = true
        while changed {
            changed = false
            let ext = (name as NSString).pathExtension.lowercased()
            if ext.isEmpty { break }
            if strip.contains(ext) {
                name = (name as NSString).deletingPathExtension
                changed = true
                continue
            }
            if name.contains(".") && ext.count <= 5 {
                name = (name as NSString).deletingPathExtension
            }
            break
        }
        // "name.part1" (multi-volume RAR) -> "name"
        let partExt = (name as NSString).pathExtension.lowercased()
        if partExt.hasPrefix("part"), Int(partExt.dropFirst(4)) != nil {
            name = (name as NSString).deletingPathExtension
        }
        return name.isEmpty ? url.lastPathComponent : name
    }

    /// Base name for "Add to …": the item's name, or the parent folder's for several items.
    static func addBaseName(_ files: [URL]) -> String {
        var base: String
        if files.count == 1 {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: files[0].path, isDirectory: &isDir)
            base = isDir.boolValue ? files[0].lastPathComponent : files[0].deletingPathExtension().lastPathComponent
        } else {
            base = files[0].deletingLastPathComponent().lastPathComponent
        }
        return base.isEmpty || base == "/" ? "Archive" : base
    }

    /// "name.7z", or "name_2.7z", "name_3.7z", … if it exists (as in Windows 7-Zip).
    static func uniqueArchiveName(base: String, ext: String, in folder: URL) -> String {
        let fm = FileManager.default
        var name = base + "." + ext
        var n = 2
        while fm.fileExists(atPath: folder.appendingPathComponent(name).path) {
            name = "\(base)_\(n).\(ext)"
            n += 1
        }
        return name
    }

    /// sevenzipmanager://run?action=…&token=…[&type=…]&path=…&path=…
    static func makeURL(action: FinderAction, paths: [URL], token: String, type: String? = nil) -> URL? {
        var c = URLComponents()
        c.scheme = urlScheme
        c.host = "run"
        c.queryItems = [URLQueryItem(name: "action", value: action.rawValue), URLQueryItem(name: "token", value: token)]
            + (type.map { [URLQueryItem(name: "type", value: $0)] } ?? [])
            + paths.map { URLQueryItem(name: "path", value: $0.path) }
        return c.url
    }

    static func parse(_ url: URL) -> (action: FinderAction, token: String, paths: [URL], type: String?)? {
        guard url.scheme == urlScheme, let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = c.queryItems,
              let action = items.first(where: { $0.name == "action" })?.value.flatMap(FinderAction.init(rawValue:)) else {
            return nil
        }
        let token = items.first(where: { $0.name == "token" })?.value ?? ""
        let type = items.first(where: { $0.name == "type" })?.value.flatMap { OpenAsTypes.all.contains($0) ? $0 : nil }
        let paths = items.filter { $0.name == "path" }.compactMap(\.value).map { URL(fileURLWithPath: $0) }
        return (action, token, paths, type)
    }
}

extension FinderAction {
    /// Items that existed before hidden-item tracking (their visibility is the user's choice).
    static let legacyItems = ["open", "extractFiles", "extractHere", "extractToFolder", "test", "addToArchive",
                              "addTo7z", "addToZip", "email7z", "emailZip", "checksumCRC32", "checksumCRC64",
                              "checksumSHA1", "checksumSHA256", "checksumAll"]
}
