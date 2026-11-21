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
        case .besideArchiveInSubfolder: return String(localized: "Next to the archive, in a folder named after it")
        case .besideArchive: return String(localized: "Next to the archive")
        case .customFolder: return String(localized: "In a specific folder")
        }
    }
}

/// How source files are removed after "Delete files after compression".
enum DeleteMode: String, CaseIterable, Identifiable {
    case trash, permanent
    var id: String { rawValue }
    var title: String {
        switch self {
        case .trash: return String(localized: "Move to Trash")
        case .permanent: return String(localized: "Delete permanently")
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
        static let extractToFolderUnique = "ExtractToFolderUnique"
        static let deleteAfterCompressionMode = "DeleteAfterCompressionMode"
        static let warnBeforePermanentDelete = "WarnBeforePermanentDelete"
        static let autoUpdateEasy = "AutoUpdateEasyArchives"
        static let autoUpdateFullRepack = "AutoUpdateFullRepackArchives"
    }

    /// Write edited files back without asking: zip, tar, wim, non-solid 7z.
    static var autoUpdateEasy: Bool {
        get { d.bool(forKey: Key.autoUpdateEasy) }
        set { d.set(newValue, forKey: Key.autoUpdateEasy) }
    }

    /// Write edited files back without asking: archives that need a full repack
    /// (solid 7z, compressed tar, single-stream formats).
    static var autoUpdateFullRepack: Bool {
        get { d.bool(forKey: Key.autoUpdateFullRepack) }
        set { d.set(newValue, forKey: Key.autoUpdateFullRepack) }
    }

    /// Extract to "name/": when the folder exists, extract into "name 2" (like
    /// Archive Utility / Keka) instead of merging into it (7-Zip's behaviour).
    static var extractToFolderUnique: Bool {
        get { d.bool(forKey: Key.extractToFolderUnique) }
        set { d.set(newValue, forKey: Key.extractToFolderUnique) }
    }

    /// What "Delete files after compression" does with the source files.
    static var deleteAfterCompressionMode: DeleteMode {
        get { DeleteMode(rawValue: d.string(forKey: Key.deleteAfterCompressionMode) ?? "") ?? .trash }
        set { d.set(newValue.rawValue, forKey: Key.deleteAfterCompressionMode) }
    }

    /// Ask before deleting permanently (only used with `.permanent`).
    static var warnBeforePermanentDelete: Bool {
        get { d.object(forKey: Key.warnBeforePermanentDelete) as? Bool ?? true }
        set { d.set(newValue, forKey: Key.warnBeforePermanentDelete) }
    }

    /// `url`, or "name 2", "name 3", … next to it if `url` already exists.
    static func uniqueURL(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let parent = url.deletingLastPathComponent()
        let name = url.lastPathComponent
        var n = 2
        while true {
            let candidate = parent.appendingPathComponent("\(name) \(n)", isDirectory: true)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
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
        case .dark: return String(localized: "Dark")
        case .graphite: return String(localized: "Graphite")
        case .light: return String(localized: "Light")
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

// MARK: Windows 7-Zip options (Tools › Options)

/// 7-Zip's "Propagate Zone.Id stream" on macOS: copy the archive's quarantine
/// attribute (com.apple.quarantine) to the extracted files.
enum QuarantineMode: String, CaseIterable, Identifiable {
    case no, yes, office
    var id: String { rawValue }
    var title: String {
        switch self {
        case .no: return String(localized: "No")
        case .yes: return String(localized: "Yes")
        case .office: return String(localized: "For Office files")
        }
    }
}

/// Where 7-Zip builds the new archive while updating (7-Zip's -w).
enum WorkingFolderMode: String, CaseIterable, Identifiable {
    case system, current, specified
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return String(localized: "System temp folder")
        case .current: return String(localized: "Current")
        case .specified: return String(localized: "Specified:")
        }
    }
}

/// Date column format (View › Time).
enum DateColumnFormat: String, CaseIterable, Identifiable {
    case date, minutes, seconds, full
    var id: String { rawValue }
    var title: String {
        switch self {
        case .date: return String(localized: "Date")
        case .minutes: return String(localized: "Minutes")
        case .seconds: return String(localized: "Seconds")
        case .full: return String(localized: "7 digits")
        }
    }
}

extension AppSettings {
    private static var ud: UserDefaults { .standard }
    static let didChange = Notification.Name("AppSettingsDidChange")

    private static func bool(_ key: String, _ def: Bool) -> Bool { ud.object(forKey: key) as? Bool ?? def }
    private static func set(_ value: Any?, _ key: String) {
        ud.set(value, forKey: key)
        NotificationCenter.default.post(name: didChange, object: key)
    }

    static var quarantineMode: QuarantineMode {
        get { QuarantineMode(rawValue: ud.string(forKey: "QuarantineMode") ?? "") ?? .yes }
        set { set(newValue.rawValue, "QuarantineMode") }
    }

    static var workingFolderMode: WorkingFolderMode {
        get { WorkingFolderMode(rawValue: ud.string(forKey: "WorkingFolderMode") ?? "") ?? .system }
        set { set(newValue.rawValue, "WorkingFolderMode"); applyEngineOptions() }
    }

    static var workingFolder: URL? {
        get { ud.string(forKey: "WorkingFolder").map { URL(fileURLWithPath: $0, isDirectory: true) } }
        set { set(newValue?.path, "WorkingFolder"); applyEngineOptions() }
    }

    static var workingFolderRemovableOnly: Bool {
        get { bool("WorkingFolderRemovableOnly", false) }
        set { set(newValue, "WorkingFolderRemovableOnly"); applyEngineOptions() }
    }

    /// Max memory for extraction in GB (0 = 7-Zip's default).
    static var extractMemoryGB: Int {
        get { ud.integer(forKey: "ExtractMemoryGB") }
        set { set(newValue, "ExtractMemoryGB"); applyEngineOptions() }
    }

    /// Editor tab: programs for View (F3), Edit (F4) and Diff ("" = default).
    static var viewerProgram: String {
        get { ud.string(forKey: "ViewerProgram") ?? "" }
        set { set(newValue, "ViewerProgram") }
    }
    static var editorProgram: String {
        get { ud.string(forKey: "EditorProgram") ?? "" }
        set { set(newValue, "EditorProgram") }
    }
    static var diffProgram: String {
        get { ud.string(forKey: "DiffProgram") ?? "" }
        set { set(newValue, "DiffProgram") }
    }

    // List settings (7-Zip's "Settings" tab)
    static var showParentItem: Bool {
        get { bool("ShowParentItem", false) }
        set { set(newValue, "ShowParentItem") }
    }
    static var showRealIcons: Bool {
        get { bool("ShowRealFileIcons", true) }
        set { set(newValue, "ShowRealFileIcons") }
    }
    static var showGridLines: Bool {
        get { bool("ShowGridLines", false) }
        set { set(newValue, "ShowGridLines") }
    }
    static var singleClickOpen: Bool {
        get { bool("SingleClickOpen", false) }
        set { set(newValue, "SingleClickOpen") }
    }
    static var largeIcons: Bool {
        get { bool("LargeIcons", false) }
        set { set(newValue, "LargeIcons") }
    }
    /// Ask before adding files dropped onto an archive window ("Don't ask again" turns it off).
    static var askBeforeAddingDropped: Bool {
        get { bool("AskBeforeAddingDropped", true) }
        set { set(newValue, "AskBeforeAddingDropped") }
    }
    static var autoRefresh: Bool {
        get { bool("AutoRefresh", true) }
        set { set(newValue, "AutoRefresh") }
    }
    static var dateFormat: DateColumnFormat {
        get { DateColumnFormat(rawValue: ud.string(forKey: "DateColumnFormat") ?? "") ?? .minutes }
        set { set(newValue.rawValue, "DateColumnFormat") }
    }
    static var dateUTC: Bool {
        get { bool("DateColumnUTC", false) }
        set { set(newValue, "DateColumnUTC") }
    }
    static var toolbarShowsText: Bool {
        get { bool("ToolbarShowsText", true) }
        set { set(newValue, "ToolbarShowsText") }
    }

    /// Pushes engine-level options (working folder, memory limit) to SevenZipKit.
    static func applyEngineOptions() {
        SevenZipEngine.extractMemoryGB = extractMemoryGB
        let mode = workingFolderMode
        let specified = workingFolder
        let removableOnly = workingFolderRemovableOnly
        SevenZipEngine.workingFolder = { @Sendable archive in
            if removableOnly {
                let removable = (try? archive.resourceValues(forKeys: [.volumeIsRemovableKey]).volumeIsRemovable) ?? false
                if !removable { return nil }
            }
            switch mode {
            case .system: return nil
            case .current: return archive.deletingLastPathComponent()
            case .specified: return specified
            }
        }
    }
}

/// Favorites › Bookmark 0–9: an archive file, the nested archives entered in it
/// and the folder shown.
struct FolderBookmark: Codable, Equatable {
    var archivePath: String
    var nestedPaths: [String]
    var folder: String

    var title: String {
        ([(archivePath as NSString).lastPathComponent] + nestedPaths.map { ($0 as NSString).lastPathComponent }
            + (folder.isEmpty ? [] : [folder])).joined(separator: " › ")
    }

    static func load() -> [Int: FolderBookmark] {
        guard let data = UserDefaults.standard.data(forKey: "FolderBookmarks"),
              let d = try? JSONDecoder().decode([String: FolderBookmark].self, from: data) else { return [:] }
        return Dictionary(uniqueKeysWithValues: d.compactMap { k, v in Int(k).map { ($0, v) } })
    }

    static func save(_ b: FolderBookmark, slot: Int) {
        var all = load()
        all[slot] = b
        let d = Dictionary(uniqueKeysWithValues: all.map { (String($0.key), $0.value) })
        if let data = try? JSONEncoder().encode(d) { UserDefaults.standard.set(data, forKey: "FolderBookmarks") }
    }
}
