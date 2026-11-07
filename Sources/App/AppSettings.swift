import Foundation
import AppKit
import SevenZipKit

/// Where the Extract dialog proposes to extract by default.
enum DefaultExtractLocation: String, CaseIterable, Identifiable {
    case besideArchiveInSubfolder
    case besideArchive
    case customFolder

    var id: String { rawValue }
    var title: String {
        switch self {
        case .besideArchiveInSubfolder: return "Next to the archive, in a folder named after it"
        case .besideArchive: return "Next to the archive"
        case .customFolder: return "In a specific folder"
        }
    }
}

/// UserDefaults-backed app settings.
enum AppSettings {
    private static let d = UserDefaults.standard

    enum Key {
        static let extractLocation = "DefaultExtractLocation"
        static let customExtractFolder = "CustomExtractFolder"
        static let defaultFormat = "DefaultArchiveFormat"
        static let tempFolder = "TempFolder"
        static let executablePath = "SevenZipExecutablePath"
        static let lastAddOptionsPrefix = "LastAddOptions."
        static let lastExtractOverwrite = "LastExtractOverwriteMode"
        static let lastExtractPathMode = "LastExtractPathMode"
        static let lastExtractEliminateRoot = "LastExtractEliminateRoot"
        static let openFolderAfterExtract = "OpenFolderAfterExtract"
    }

    static var extractLocation: DefaultExtractLocation {
        get { DefaultExtractLocation(rawValue: d.string(forKey: Key.extractLocation) ?? "") ?? .besideArchiveInSubfolder }
        set { d.set(newValue.rawValue, forKey: Key.extractLocation) }
    }

    static var customExtractFolder: URL? {
        get { d.string(forKey: Key.customExtractFolder).map { URL(fileURLWithPath: $0, isDirectory: true) } }
        set { d.set(newValue?.path, forKey: Key.customExtractFolder) }
    }

    static var defaultFormat: ArchiveFormat {
        get { ArchiveFormat(rawValue: d.string(forKey: Key.defaultFormat) ?? "") ?? .sevenZip }
        set { d.set(newValue.rawValue, forKey: Key.defaultFormat) }
    }

    /// Custom folder for temporary files (double-click to open, Quick Look, drag out).
    static var customTempFolder: URL? {
        get {
            guard let p = d.string(forKey: Key.tempFolder), !p.isEmpty else { return nil }
            return URL(fileURLWithPath: p, isDirectory: true)
        }
        set { d.set(newValue?.path, forKey: Key.tempFolder) }
    }

    static var tempRoot: URL {
        let base = customTempFolder ?? FileManager.default.temporaryDirectory
        let url = base.appendingPathComponent("7-Zip", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func makeTempDirectory() -> URL {
        let url = tempRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func cleanTempRoot() {
        let fm = FileManager.default
        let base = (customTempFolder ?? fm.temporaryDirectory).appendingPathComponent("7-Zip", isDirectory: true)
        try? fm.removeItem(at: base)
    }

    static var executablePathOverride: String {
        get { d.string(forKey: Key.executablePath) ?? "" }
        set { d.set(newValue, forKey: Key.executablePath) }
    }

    // MARK: Add dialog memory

    static func lastAddOptions(for format: ArchiveFormat) -> AddOptions {
        if let data = d.data(forKey: Key.lastAddOptionsPrefix + format.rawValue),
           var o = try? JSONDecoder().decode(AddOptions.self, from: data) {
            o.password = nil
            return o
        }
        return AddOptions(format: format)
    }

    static func saveAddOptions(_ options: AddOptions) {
        var o = options
        o.password = nil
        if let data = try? JSONEncoder().encode(o) {
            d.set(data, forKey: Key.lastAddOptionsPrefix + o.format.rawValue)
        }
        defaultFormatForAdd = o.format
    }

    static var defaultFormatForAdd: ArchiveFormat {
        get { ArchiveFormat(rawValue: d.string(forKey: "LastAddFormat") ?? "") ?? defaultFormat }
        set { d.set(newValue.rawValue, forKey: "LastAddFormat") }
    }

    // MARK: Extract dialog memory

    static var lastOverwriteMode: OverwriteMode {
        get { OverwriteMode(rawValue: d.string(forKey: Key.lastExtractOverwrite) ?? "") ?? .ask }
        set { d.set(newValue.rawValue, forKey: Key.lastExtractOverwrite) }
    }

    static var lastPathMode: PathMode {
        get { PathMode(rawValue: d.string(forKey: Key.lastExtractPathMode) ?? "") ?? .fullPaths }
        set { d.set(newValue.rawValue, forKey: Key.lastExtractPathMode) }
    }

    static var eliminateDuplicateRoot: Bool {
        get { d.object(forKey: Key.lastExtractEliminateRoot) as? Bool ?? true }
        set { d.set(newValue, forKey: Key.lastExtractEliminateRoot) }
    }

    static var openFolderAfterExtract: Bool {
        get { d.bool(forKey: Key.openFolderAfterExtract) }
        set { d.set(newValue, forKey: Key.openFolderAfterExtract) }
    }

    /// Default destination proposed for extracting `archive`.
    static func defaultExtractDestination(for archive: URL) -> URL {
        let parent = archive.deletingLastPathComponent()
        let name = archiveBaseName(archive)
        switch extractLocation {
        case .besideArchiveInSubfolder: return parent.appendingPathComponent(name, isDirectory: true)
        case .besideArchive: return parent
        case .customFolder:
            return (customExtractFolder ?? parent).appendingPathComponent(name, isDirectory: true)
        }
    }

    /// "photos.tar.gz" -> "photos", "a.7z.001" -> "a".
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
}

/// Dock icon style chosen in Settings. Only the running app's Dock icon changes:
/// the bundle on disk (and so Finder) keeps the default Graphite icon, because
/// rewriting the signed bundle's icon would break its code signature.
@MainActor
enum AppIconStyle: String, CaseIterable, Identifiable {
    case dark, graphite, light

    static let key = "AppIconStyle"
    static let defaultStyle: AppIconStyle = .graphite

    var id: String { rawValue }
    var title: String {
        switch self {
        case .dark: return "Dark"
        case .graphite: return "Graphite"
        case .light: return "Light"
        }
    }

    static var current: AppIconStyle {
        get { AppIconStyle(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? defaultStyle }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            newValue.apply()
        }
    }

    var image: NSImage? { NSImage(named: "AppIcon-\(rawValue)") }

    /// Sets the Dock icon. Always set explicitly (also for the default style):
    /// resetting to nil makes the Dock fall back to its cached bundle icon, which
    /// can be a stale or system-restyled (white) image.
    func apply() {
        if let image { NSApp.applicationIconImage = image }
    }
}
