// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

/// Loaded by the Dock (also while 7-Zip is not running) to draw the app's tile
/// with the icon style chosen in Settings. The bundle icon on disk stays as built.
@objc(SevenZipDockTilePlugIn)
final class DockTilePlugIn: NSObject, NSDockTilePlugIn {
    private static let appID = "com.marekkijo.SevenZipManager"
    private static let styleKey = "AppIconStyle"
    static let changedNotification = Notification.Name("com.marekkijo.SevenZipManager.AppIconStyleChanged")

    private var tile: NSDockTile?
    private var observer: NSObjectProtocol?

    func setDockTile(_ dockTile: NSDockTile?) {
        tile = dockTile
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
            self.observer = nil
        }
        guard dockTile != nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Self.changedNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh() }
        refresh()
    }

    /// The .app that contains this plug-in (Contents/PlugIns/<plug-in>).
    private var appBundle: Bundle? {
        var url = Bundle(for: DockTilePlugIn.self).bundleURL
        while url.path != "/" {
            url.deleteLastPathComponent()
            if url.pathExtension == "app" { return Bundle(url: url) }
        }
        return nil
    }

    private func refresh() {
        guard let tile else { return }
        CFPreferencesAppSynchronize(Self.appID as CFString)
        let style = UserDefaults(suiteName: Self.appID)?.string(forKey: Self.styleKey)
        let app = appBundle
        let defaultStyle = app?.object(forInfoDictionaryKey: "SZDefaultAppIconStyle") as? String
        if let style, style != defaultStyle, let image = app?.image(forResource: "AppIcon-\(style)") {
            let view = NSImageView(image: image)
            view.imageScaling = .scaleProportionallyUpOrDown
            tile.contentView = view
        } else {
            tile.contentView = nil
        }
        tile.display()
    }
}
