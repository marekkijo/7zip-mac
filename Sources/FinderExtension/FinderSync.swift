// SPDX-License-Identifier: GPL-3.0-or-later

import Cocoa
import FinderSync

/// Finder context menu ("7-Zip" submenu). All work is handed to the main app
/// through the sevenzipmanager:// URL scheme; this extension never runs 7zz.
final class FinderSync: FIFinderSync {
    private let settings = UserDefaults(suiteName: FinderMenuSettings.appDomain) ?? .standard

    override init() {
        super.init()
        // Offer the menu everywhere (all mounted volumes are below "/").
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems else { return nil }
        let urls = FIFinderSyncController.default().selectedItemURLs() ?? []
        guard !urls.isEmpty else { return nil }

        // Read on every menu: a language change in the app shows up without restarting Finder.
        MenuLanguage.select(settings.string(forKey: MenuLanguage.key))
        let hidden = FinderMenuSettings.hidden(settings)
        let cascaded = FinderMenuSettings.cascaded(settings)
        let icons = FinderMenuSettings.icons(settings)
        let archives = urls.filter(FinderMenuSettings.isArchive)
        let checksumFiles = urls.filter(FinderMenuSettings.isChecksumFile)
        let multiple = urls.count > 1
        let folder = urls[0].deletingLastPathComponent()
        let addBase = FinderMenuSettings.addBaseName(urls)
        let extractName = archives.count == 1 ? Self.baseName(archives[0]) : nil

        var main: [NSMenuItem] = []
        var checksums: [NSMenuItem] = []
        let all = FinderAction.allCases
        for action in all where !hidden.contains(action) {
            if action.needsArchive && archives.isEmpty { continue }
            if action == .open && archives.count != 1 { continue }
            // "Open as archive ›": any one file (also ones without an archive extension).
            if action == .openAs && (urls.count != 1 || Self.isDirectory(urls[0])) { continue }
            if action == .testChecksum && checksumFiles.isEmpty { continue }
            let name: String?
            switch action {
            case .addTo7z, .email7z: name = FinderMenuSettings.uniqueArchiveName(base: addBase, ext: "7z", in: folder)
            case .addToZip, .emailZip: name = FinderMenuSettings.uniqueArchiveName(base: addBase, ext: "zip", in: folder)
            case .checksumFile, .checksumFileSHA1, .checksumFileSHA512, .checksumFileMD5:
                name = urls.count == 1 ? urls[0].lastPathComponent : addBase
            default: name = action.needsArchive ? extractName : addBase
            }
            let item = NSMenuItem(title: action.title(name: name, multiple: archives.count > 1 || (multiple && action.needsArchive)),
                                  action: #selector(runAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = all.firstIndex(of: action) ?? 0
            if action == .openAs {
                let sub = NSMenu(title: item.title)
                for (i, t) in OpenAsTypes.all.enumerated() {
                    let ti = NSMenuItem(title: t, action: #selector(runAction(_:)), keyEquivalent: "")
                    ti.target = self
                    ti.tag = Self.openAsTagBase + i
                    sub.addItem(ti)
                }
                item.action = nil
                item.submenu = sub
            }
            if action.isChecksum {
                if action.checksumFileExtension != nil || action == .testChecksum, !checksums.isEmpty,
                   !checksums.contains(where: \.isSeparatorItem) {
                    checksums.append(.separator())
                }
                checksums.append(item)
            } else {
                main.append(item)
            }
        }
        if !checksums.isEmpty {
            let sub = NSMenu(title: "CRC SHA")
            checksums.forEach(sub.addItem)
            let item = NSMenuItem(title: "CRC SHA", action: nil, keyEquivalent: "")
            item.submenu = sub
            main.append(item)
        }
        guard !main.isEmpty else { return nil }

        let menu = NSMenu(title: "")
        if cascaded {
            let sub = NSMenu(title: "7-Zip")
            main.forEach(sub.addItem)
            let top = NSMenuItem(title: "7-Zip", action: nil, keyEquivalent: "")
            if icons { top.image = Self.menuIcon }
            top.submenu = sub
            menu.addItem(top)
        } else {
            for item in main {
                item.title = "7-Zip: " + item.title
                if icons { item.image = Self.menuIcon }
                menu.addItem(item)
            }
        }
        return menu
    }

    /// Tags of the "Open as archive ›" items (index into OpenAsTypes.all).
    static let openAsTagBase = 1000

    static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    @objc func runAction(_ sender: NSMenuItem) {
        let all = FinderAction.allCases
        var type: String?
        let action: FinderAction
        if sender.tag >= Self.openAsTagBase {
            let i = sender.tag - Self.openAsTagBase
            guard i < OpenAsTypes.all.count else { return }
            action = .openAs
            type = OpenAsTypes.all[i]
        } else {
            guard sender.tag >= 0, sender.tag < all.count else { return }
            action = all[sender.tag]
        }
        var urls = FIFinderSyncController.default().selectedItemURLs() ?? []
        if action.needsArchive { urls = urls.filter(FinderMenuSettings.isArchive) }
        if action == .testChecksum { urls = urls.filter(FinderMenuSettings.isChecksumFile) }
        guard !urls.isEmpty else { return }
        let token = settings.string(forKey: FinderMenuSettings.tokenKey) ?? ""
        guard let url = FinderMenuSettings.makeURL(action: action, paths: urls, token: token, type: type) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Monochrome "7z" template icon from the extension's own asset catalog.
    static let menuIcon: NSImage? = {
        let image = Bundle(for: FinderSync.self).image(forResource: "MenuIcon") ?? NSImage(named: "MenuIcon")
        image?.isTemplate = true
        image?.size = NSSize(width: 16, height: 16)
        return image
    }()

    static func baseName(_ url: URL) -> String {
        var name = url.lastPathComponent
        for _ in 0..<2 {
            let ext = (name as NSString).pathExtension.lowercased()
            guard !ext.isEmpty, ext.count <= 5 else { break }
            name = (name as NSString).deletingPathExtension
            if !["gz", "bz2", "xz", "zst", "lzma", "z", "001"].contains(ext) { break }
        }
        return name
    }
}
