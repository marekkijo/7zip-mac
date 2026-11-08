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

        let hidden = FinderMenuSettings.hidden(settings)
        let cascaded = FinderMenuSettings.cascaded(settings)
        let archives = urls.filter(FinderMenuSettings.isArchive)
        let multiple = urls.count > 1

        let addName: String = {
            if urls.count == 1 {
                var isDir: ObjCBool = false
                FileManager.default.fileExists(atPath: urls[0].path, isDirectory: &isDir)
                return isDir.boolValue ? urls[0].lastPathComponent : urls[0].deletingPathExtension().lastPathComponent
            }
            let parent = urls[0].deletingLastPathComponent().lastPathComponent
            return parent.isEmpty ? "Archive" : parent
        }()
        let extractName = archives.count == 1 ? Self.baseName(archives[0]) : nil

        var main: [NSMenuItem] = []
        var checksums: [NSMenuItem] = []
        for action in FinderAction.allCases where !hidden.contains(action) {
            if action.needsArchive && archives.isEmpty { continue }
            if action == .open && archives.count != 1 { continue }
            let name = action.needsArchive ? extractName : addName
            let item = NSMenuItem(title: action.title(name: name, multiple: archives.count > 1 || (multiple && action.needsArchive)),
                                  action: #selector(runAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = FinderAction.allCases.firstIndex(of: action) ?? 0
            if action.isChecksum { checksums.append(item) } else { main.append(item) }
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
            top.image = Self.menuIcon
            top.submenu = sub
            menu.addItem(top)
        } else {
            for item in main {
                if item.submenu == nil { item.title = "7-Zip: " + item.title }
                menu.addItem(item)
            }
        }
        return menu
    }

    @objc func runAction(_ sender: NSMenuItem) {
        let all = FinderAction.allCases
        guard sender.tag >= 0, sender.tag < all.count else { return }
        let action = all[sender.tag]
        var urls = FIFinderSyncController.default().selectedItemURLs() ?? []
        if action.needsArchive { urls = urls.filter(FinderMenuSettings.isArchive) }
        guard !urls.isEmpty else { return }
        let token = settings.string(forKey: FinderMenuSettings.tokenKey) ?? ""
        guard let url = FinderMenuSettings.makeURL(action: action, paths: urls, token: token) else { return }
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
