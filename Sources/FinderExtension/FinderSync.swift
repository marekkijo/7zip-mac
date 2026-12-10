// SPDX-License-Identifier: GPL-3.0-or-later

import Cocoa
import FinderSync

/// Finder context menu ("7-Zip" submenu). All work is handed to the main app
/// through the sevenzipmanager:// URL scheme; this extension never runs 7zz.
final class FinderSync: FIFinderSync {
    private let settings = UserDefaults(suiteName: FinderMenuSettings.appDomain) ?? .standard

    override init() {
        super.init()
        updateDirectoryURLs()
        // "/" only covers the startup volume: Finder Sync needs every other volume
        // (external drives, disk images, network shares) listed by its own URL.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(self, selector: #selector(volumesChanged(_:)), name: name, object: nil)
        }
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func volumesChanged(_ note: Notification) {
        updateDirectoryURLs()
    }

    private func updateDirectoryURLs() {
        var urls: Set<URL> = [URL(fileURLWithPath: "/")]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil,
                                                            options: [.skipHiddenVolumes]) ?? []
        for url in volumes { urls.insert(url.standardizedFileURL) }
        FIFinderSyncController.default().directoryURLs = urls
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems else { return nil }
        let urls = FIFinderSyncController.default().selectedItemURLs() ?? []
        guard !urls.isEmpty else { return nil }

        // Read on every menu: a language change in the app shows up without restarting Finder.
        MenuLanguage.select(settings.string(forKey: MenuLanguage.key))
        let hidden = FinderMenuSettings.hidden(settings)
        let cascaded = FinderMenuSettings.cascaded(settings)
        let icon = FinderMenuSettings.icons(settings) ? Self.menuIcon(FinderMenuSettings.iconColor(settings)) : nil
        let archives = urls.filter(FinderMenuSettings.isArchive)
        let checksumFiles = urls.filter(FinderMenuSettings.isChecksumFile)
        let multiple = urls.count > 1
        let folder = urls[0].deletingLastPathComponent()
        let addBase = FinderMenuSettings.addBaseName(urls)
        let extractName = archives.count == 1 ? FinderMenuSettings.archiveBaseName(archives[0]) : nil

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
            top.image = icon
            top.submenu = sub
            menu.addItem(top)
        } else {
            for item in main {
                item.title = "7-Zip: " + item.title
                item.image = icon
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

    /// Monochrome "7z" icon from the extension's own asset catalog.
    static let baseIcon: NSImage? = Bundle(for: FinderSync.self).image(forResource: "MenuIcon") ?? NSImage(named: "MenuIcon")

    /// Finder draws Finder Sync menu images as they are (isTemplate is ignored),
    /// so tint the icon black or white here to match the menu.
    static func menuIcon(_ color: MenuIconColor) -> NSImage? {
        guard let base = baseIcon else { return nil }
        let white: Bool
        switch color {
        case .black: white = false
        case .white: white = true
        case .auto: white = isDarkMode
        }
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            base.draw(in: rect)
            (white ? NSColor.white : NSColor.black).set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        return image
    }

    static var isDarkMode: Bool {
        if UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" { return true }
        return NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}
