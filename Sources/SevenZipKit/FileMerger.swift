// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Moves extracted items into a destination folder, merging directories and
/// resolving name conflicts according to an `OverwriteMode`.
final class FileMerger {
    private var mode: OverwriteMode
    private weak var interaction: SevenZipInteraction?
    private let fm = FileManager.default

    init(mode: OverwriteMode, interaction: SevenZipInteraction?) {
        self.mode = mode
        self.interaction = interaction
    }

    func move(_ source: URL, into folder: URL) async throws {
        let target = folder.appendingPathComponent(source.lastPathComponent)
        var isDirSrc: ObjCBool = false
        fm.fileExists(atPath: source.path, isDirectory: &isDirSrc)
        var isDirDst: ObjCBool = false
        let exists = fm.fileExists(atPath: target.path, isDirectory: &isDirDst)

        if !exists {
            try fm.moveItem(at: source, to: target)
            return
        }
        if isDirSrc.boolValue && isDirDst.boolValue {
            for child in try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
                try await move(child, into: target)
            }
            return
        }
        // Conflict on a file (or file vs folder).
        switch try await resolve(source: source, target: target) {
        case .replace:
            try fm.removeItem(at: target)
            try fm.moveItem(at: source, to: target)
        case .skip:
            break
        case .renameNew:
            try fm.moveItem(at: source, to: uniqueURL(for: target))
        case .renameExisting:
            try fm.moveItem(at: target, to: uniqueURL(for: target))
            try fm.moveItem(at: source, to: target)
        }
    }

    private enum Resolution { case replace, skip, renameNew, renameExisting }

    private func resolve(source: URL, target: URL) async throws -> Resolution {
        switch mode {
        case .overwrite: return .replace
        case .skip: return .skip
        case .renameExtracted: return .renameNew
        case .renameExisting: return .renameExisting
        case .ask:
            guard let interaction else { return .replace }
            func info(_ u: URL) -> (String?, String?) {
                let attrs = try? fm.attributesOfItem(atPath: u.path)
                let size = (attrs?[.size] as? NSNumber).map { "\($0) bytes" }
                let date = (attrs?[.modificationDate] as? Date).map(OverwriteRequest.format)
                return (size, date)
            }
            let a = info(target), b = info(source)
            let req = OverwriteRequest(existingPath: target.path, existingSize: a.0, existingModified: a.1,
                                       newPath: source.lastPathComponent, newSize: b.0, newModified: b.1)
            switch await interaction.overwriteRequested(req) {
            case .yes: return .replace
            case .no: return .skip
            case .yesToAll: mode = .overwrite; return .replace
            case .skipAll: mode = .skip; return .skip
            case .autoRenameAll: mode = .renameExtracted; return .renameNew
            case .cancel: throw SevenZipError.cancelled
            }
        }
    }

    private func uniqueURL(for url: URL) -> URL {
        let dir = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let base = ext.isEmpty ? url.lastPathComponent : String(url.lastPathComponent.dropLast(ext.count + 1))
        var i = 1
        while true {
            let name = ext.isEmpty ? "\(base)_\(i)" : "\(base)_\(i).\(ext)"
            let candidate = dir.appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            i += 1
        }
    }
}
