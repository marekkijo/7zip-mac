// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/// What happens to an archive after all of it was extracted without errors.
enum ArchiveAfterExtraction: String, CaseIterable, Identifiable {
    case ask, keep, trash
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ask: return String(localized: "Ask whether to delete it")
        case .keep: return String(localized: "Keep the archive")
        case .trash: return String(localized: "Move the archive to the Trash")
        }
    }
}

extension AppSettings {
    static var archiveAfterExtraction: ArchiveAfterExtraction {
        get { ArchiveAfterExtraction(rawValue: UserDefaults.standard.string(forKey: "ArchiveAfterExtraction") ?? "") ?? .ask }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "ArchiveAfterExtraction") }
    }
}

@MainActor
enum DeleteAfterExtraction {
    /// After the whole archive was extracted cleanly: asks (or does what the user
    /// chose with "Don't ask again") whether to move it to the Trash. True if it was.
    static func offer(_ archive: URL, window: NSWindow?) async -> Bool {
        guard !isMultiVolume(archive) else { return false }
        switch AppSettings.archiveAfterExtraction {
        case .keep: return false
        case .trash: break
        case .ask:
            let alert = NSAlert()
            alert.messageText = String(localized: "Delete “\(archive.lastPathComponent)”?")
            alert.informativeText = String(localized: "All files were extracted. The archive will be moved to the Trash.")
            alert.addButton(withTitle: String(localized: "Delete Archive"))
            alert.addButton(withTitle: String(localized: "Keep"))
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: "Don't ask again")
            let yes = await Prompts.present(alert, window: window) == .alertFirstButtonReturn
            if alert.suppressionButton?.state == .on { AppSettings.archiveAfterExtraction = yes ? .trash : .keep }
            guard yes else { return false }
        }
        do {
            try FileManager.default.trashItem(at: archive, resultingItemURL: nil)
            return true
        } catch {
            Prompts.showError(error, title: String(localized: "Cannot move “\(archive.lastPathComponent)” to the Trash"),
                              window: window)
            return false
        }
    }

    /// A volume of a split archive (.001, .partN.rar, .r00, .z01, or a .zip/.rar with such parts):
    /// trashing one part would only break the set, so these are always kept.
    static func isMultiVolume(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent.lowercased()
        if ext.range(of: #"^(\d{3}|r\d\d|z\d\d)$"#, options: .regularExpression) != nil { return true }
        if name.range(of: #"\.part\d+\.rar$"#, options: .regularExpression) != nil { return true }
        let base = url.deletingPathExtension()
        let fm = FileManager.default
        return [ "z01", "r00", "002"].contains { fm.fileExists(atPath: base.appendingPathExtension($0).path) }
            || fm.fileExists(atPath: url.appendingPathExtension("002").path)
    }
}
