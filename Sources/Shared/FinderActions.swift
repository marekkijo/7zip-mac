import Foundation

/// Commands offered in the Finder context menu. The Finder Sync extension never
/// runs 7zz itself: it hands the command to the main app via a URL.
enum FinderAction: String, CaseIterable, Identifiable {
    case open
    case extractFiles
    case extractHere
    case extractToFolder
    case test
    case addToArchive
    case addTo7z
    case addToZip
    case email7z
    case emailZip
    case checksumCRC32
    case checksumCRC64
    case checksumSHA1
    case checksumSHA256
    case checksumAll

    var id: String { rawValue }

    /// Shown only when at least one selected item looks like an archive.
    var needsArchive: Bool {
        [.open, .extractFiles, .extractHere, .extractToFolder, .test].contains(self)
    }

    var isChecksum: Bool { rawValue.hasPrefix("checksum") }

    /// Menu title; `name` is the archive/file base name used in "Extract to" / "Add to".
    func title(name: String?, multiple: Bool) -> String {
        switch self {
        case .open: return String(localized: "Open archive")
        case .extractFiles: return String(localized: "Extract files…")
        case .extractHere: return String(localized: "Extract Here")
        case .extractToFolder:
            return multiple ? String(localized: "Extract each archive to separate folder")
                            : String(localized: "Extract to \"\(name ?? "…")/\"")
        case .test: return String(localized: "Test archive")
        case .addToArchive: return String(localized: "Add to archive…")
        case .addTo7z: return String(localized: "Add to \"\(name ?? "Archive").7z\"")
        case .addToZip: return String(localized: "Add to \"\(name ?? "Archive").zip\"")
        case .email7z: return String(localized: "Compress to \"\(name ?? "Archive").7z\" and email")
        case .emailZip: return String(localized: "Compress to \"\(name ?? "Archive").zip\" and email")
        case .checksumCRC32: return "CRC-32"
        case .checksumCRC64: return "CRC-64"
        case .checksumSHA1: return "SHA-1"
        case .checksumSHA256: return "SHA-256"
        case .checksumAll: return "*"
        }
    }

    /// Label used in Settings.
    var settingsTitle: String {
        switch self {
        case .extractToFolder: return String(localized: "Extract to \"name/\"")
        case .addTo7z: return String(localized: "Add to \"name.7z\"")
        case .addToZip: return String(localized: "Add to \"name.zip\"")
        case .email7z: return String(localized: "Compress to \"name.7z\" and email")
        case .emailZip: return String(localized: "Compress to \"name.zip\" and email")
        case .checksumCRC32, .checksumCRC64, .checksumSHA1, .checksumSHA256: return "CRC SHA › \(title(name: nil, multiple: false))"
        case .checksumAll: return String(localized: "CRC SHA › * (all)")
        default: return title(name: nil, multiple: false)
        }
    }

    /// 7zz -scrc method name for checksum actions.
    var hashMethod: String? {
        switch self {
        case .checksumCRC32: return "CRC32"
        case .checksumCRC64: return "CRC64"
        case .checksumSHA1: return "SHA1"
        case .checksumSHA256: return "SHA256"
        case .checksumAll: return "*"
        default: return nil
        }
    }
}

/// Settings shared between the app (read/write) and the Finder extension (read-only,
/// via a sandbox shared-preference exception for the app's defaults domain).
enum FinderMenuSettings {
    static let appDomain = "com.marekkijo.SevenZipManager"
    static let cascadedKey = "FinderMenuCascaded"
    static let hiddenKey = "FinderMenuHiddenItems"
    static let tokenKey = "FinderMenuToken"
    static let urlScheme = "sevenzipmanager"

    static let defaultHidden: Set<FinderAction> = [.checksumCRC64, .checksumAll]

    static var archiveExtensions: Set<String> { ArchiveFormats.extensions }

    static func isArchive(_ url: URL) -> Bool {
        archiveExtensions.contains(url.pathExtension.lowercased())
    }

    static func cascaded(_ d: UserDefaults) -> Bool {
        d.object(forKey: cascadedKey) as? Bool ?? true
    }

    static func hidden(_ d: UserDefaults) -> Set<FinderAction> {
        guard let raw = d.stringArray(forKey: hiddenKey) else { return defaultHidden }
        return Set(raw.compactMap(FinderAction.init(rawValue:)))
    }

    /// sevenzipmanager://run?action=…&token=…&path=…&path=…
    static func makeURL(action: FinderAction, paths: [URL], token: String) -> URL? {
        var c = URLComponents()
        c.scheme = urlScheme
        c.host = "run"
        c.queryItems = [URLQueryItem(name: "action", value: action.rawValue), URLQueryItem(name: "token", value: token)]
            + paths.map { URLQueryItem(name: "path", value: $0.path) }
        return c.url
    }

    static func parse(_ url: URL) -> (action: FinderAction, token: String, paths: [URL])? {
        guard url.scheme == urlScheme, let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = c.queryItems,
              let action = items.first(where: { $0.name == "action" })?.value.flatMap(FinderAction.init(rawValue:)) else {
            return nil
        }
        let token = items.first(where: { $0.name == "token" })?.value ?? ""
        let paths = items.filter { $0.name == "path" }.compactMap(\.value).map { URL(fileURLWithPath: $0) }
        return (action, token, paths)
    }
}
