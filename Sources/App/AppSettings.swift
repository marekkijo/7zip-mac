// SPDX-License-Identifier: GPL-3.0-or-later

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

/// What double-clicking an archive in Finder does (when 7-Zip opens it).
enum DoubleClickAction: String, CaseIterable, Identifiable {
    case browse, extractToFolder, extractHere

    var id: String { rawValue }
    var title: String {
        switch self {
        case .browse: return String(localized: "Open in the archive browser")
        case .extractToFolder: return String(localized: "Extract to “name/”")
        case .extractHere: return String(localized: "Extract Here")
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

/// Which macOS junk files are left out when compressing.
enum JunkFilesMode: String, CaseIterable, Identifiable {
    case skipAll, choose, includeAll
    var id: String { rawValue }
    var title: String {
        switch self {
        case .skipAll: return String(localized: "Skip all")
        case .choose: return String(localized: "Skip selected")
        case .includeAll: return String(localized: "Include everything")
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
        static let junkFilesMode = "MacJunkFilesMode"
        static let junkFilesSkipped = "MacJunkFilesSkipped"
        static let doubleClickAction = "ArchiveDoubleClickAction"
    }

    /// What double-clicking an archive in Finder does.
    static var doubleClickAction: DoubleClickAction {
        get { DoubleClickAction(rawValue: d.string(forKey: Key.doubleClickAction) ?? "") ?? .browse }
        set { d.set(newValue.rawValue, forKey: Key.doubleClickAction) }
    }

    /// What happens to .DS_Store and similar files when compressing.
    static var junkFilesMode: JunkFilesMode {
        get { JunkFilesMode(rawValue: d.string(forKey: Key.junkFilesMode) ?? "") ?? .includeAll }
        set { d.set(newValue.rawValue, forKey: Key.junkFilesMode) }
    }

    /// The junk files skipped in `.choose` mode (all by default).
    static var junkFilesSkipped: Set<MacJunk> {
        get {
            guard let raw = d.stringArray(forKey: Key.junkFilesSkipped) else { return Set(MacJunk.allCases) }
            return Set(raw.compactMap(MacJunk.init(rawValue:)))
        }
        set { d.set(newValue.map(\.rawValue).sorted(), forKey: Key.junkFilesSkipped) }
    }

    /// The junk files to leave out of a new or updated archive, per the settings above.
    static var excludedJunk: [MacJunk] {
        switch junkFilesMode {
        case .skipAll: return MacJunk.allCases
        case .choose: return MacJunk.allCases.filter(junkFilesSkipped.contains)
        case .includeAll: return []
        }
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
    /// Archive Utility / Keka) instead of merging into it (7-Zip's behavior).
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

    /// A path typed in a dialog: "~" expanded, relative paths taken from `base`
    /// (as Windows 7-Zip does), not from the app's working folder "/".
    static func resolvedPath(_ text: String, relativeTo base: URL, isDirectory: Bool = false) -> URL {
        let path = (text.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        if path.hasPrefix("/") { return URL(fileURLWithPath: path, isDirectory: isDirectory) }
        return base.appendingPathComponent(path, isDirectory: isDirectory).standardizedFileURL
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

    /// Files opened from archives, Quick Look copies and nested archives live
    /// in <tmp>/7-Zip/<pid>. The folder is removed when the app quits; on
    /// launch, folders of processes that no longer run are removed too.
    private static var tempBase: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("7-Zip", isDirectory: true)
    }

    static var tempRoot: URL {
        let url = tempBase.appendingPathComponent("\(getpid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func makeTempDirectory() -> URL {
        let url = tempRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Archives attached to new mail messages: kept after the app quits (the
    /// message may still be a draft); the system clears its temp folder later.
    static func makeMailDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("7-Zip Mail", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// On quit: this process's temp folder.
    static func cleanTempRoot() {
        try? FileManager.default.removeItem(at: tempBase.appendingPathComponent("\(getpid())", isDirectory: true))
    }

    /// On launch: temp folders left by runs that did not quit normally (other
    /// running copies of the app, e.g. Full and Lite, keep theirs).
    static func cleanStaleTemp() {
        let fm = FileManager.default
        for url in (try? fm.contentsOfDirectory(at: tempBase, includingPropertiesForKeys: nil)) ?? [] {
            if let pid = pid_t(url.lastPathComponent), pid == getpid() || kill(pid, 0) == 0 { continue }
            try? fm.removeItem(at: url)
        }
    }

    /// Removes settings of features dropped in favor of macOS behavior
    /// (Windows 7-Zip's Folders and Editor tabs, list options, Favorites).
    static func migrateObsoleteSettings() {
        let d = UserDefaults.standard
        if let old = d.string(forKey: "TempFolder"), !old.isEmpty {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: old, isDirectory: true).appendingPathComponent("7-Zip", isDirectory: true))
        }
        for key in ["TempFolder", "WorkingFolderMode", "WorkingFolder", "WorkingFolderRemovableOnly", "ViewerProgram",
                    "EditorProgram", "DiffProgram", "ShowParentItem", "ShowGridLines", "SingleClickOpen", "LargeIcons",
                    "DateColumnFormat", "DateColumnUTC", "ToolbarShowsText", "FolderBookmarks"] {
            d.removeObject(forKey: key)
        }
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
        o.excludedJunk = []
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
        let name = FinderMenuSettings.archiveBaseName(archive)
        switch extractLocation {
        case .besideArchiveInSubfolder: return parent.appendingPathComponent(name, isDirectory: true)
        case .besideArchive: return parent
        case .customFolder:
            return (customExtractFolder ?? parent).appendingPathComponent(name, isDirectory: true)
        }
    }
}

/// Dock icon style chosen in Settings. The bundle on disk (and so Finder) keeps the
/// icon it was built with, because rewriting the signed bundle's icon would break its
/// code signature. While the app runs it sets its Dock icon itself; when it is not
/// running the Dock draws the tile with the Dock tile plug-in (Sources/DockTilePlugin).
@MainActor
enum AppIconStyle: String, CaseIterable, Identifiable {
    case graphite, dark, light, blue, green, orange, purple, classic, glass

    static let key = "AppIconStyle"
    static let changedNotification = Notification.Name("com.marekkijo.SevenZipManager.AppIconStyleChanged")
    /// The style of the bundle's own icon (build setting APP_ICON_STYLE): each release
    /// DMG preselects the icon that matches its icon set.
    static let defaultStyle: AppIconStyle =
        (Bundle.main.object(forInfoDictionaryKey: "SZDefaultAppIconStyle") as? String).flatMap(AppIconStyle.init) ?? .graphite

    var id: String { rawValue }
    var title: String {
        switch self {
        case .dark: return String(localized: "Dark")
        case .graphite: return String(localized: "Graphite")
        case .light: return String(localized: "Light")
        case .blue: return String(localized: "Blue")
        case .green: return String(localized: "Green")
        case .orange: return String(localized: "Orange")
        case .purple: return String(localized: "Purple")
        case .classic: return String(localized: "Classic")
        case .glass: return String(localized: "Glass")
        }
    }

    static var current: AppIconStyle {
        get { AppIconStyle(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? defaultStyle }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            newValue.apply()
            // Tells the Dock tile plug-in to redraw the tile.
            DistributedNotificationCenter.default().postNotificationName(
                changedNotification, object: nil, userInfo: nil, deliverImmediately: true)
        }
    }

    var image: NSImage? { NSImage(named: "AppIcon-\(rawValue)") }

    /// 16 pt copy for menus: a menu picker ignores SwiftUI's resizable/frame
    /// and would draw the 512 pt image squeezed into the row.
    var menuImage: NSImage? {
        guard let copy = image?.copy() as? NSImage else { return nil }
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }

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

    /// Max memory for extraction in GB (0 = 7-Zip's default).
    static var extractMemoryGB: Int {
        get { ud.integer(forKey: "ExtractMemoryGB") }
        set { set(newValue, "ExtractMemoryGB"); applyEngineOptions() }
    }

    // List settings
    static var showRealIcons: Bool {
        get { bool("ShowRealFileIcons", true) }
        set { set(newValue, "ShowRealFileIcons") }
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
    /// Quit after the last window closes (default, as in Preview); off keeps the app running.
    static var quitAfterLastWindow: Bool {
        get { bool("QuitAfterLastWindow", true) }
        set { set(newValue, "QuitAfterLastWindow") }
    }
    /// Pushes engine-level options (memory limit) to SevenZipKit. Updated
    /// archives are built in the system temp folder (7-Zip's default).
    static func applyEngineOptions() {
        SevenZipEngine.extractMemoryGB = extractMemoryGB
        SevenZipEngine.workingFolder = nil
    }
}
