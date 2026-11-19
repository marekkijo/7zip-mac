import AppKit

/// The "CRC SHA" submenu (File menu, archive context menu), as in 7-Zip.
@MainActor
enum ChecksumMethod {
    static var methods: [String] { HashMethods.all }

    static func displayName(_ method: String) -> String { HashMethods.displayName(method) }

    /// Menu item with a "CRC SHA" submenu whose items send `calculateChecksum(_:)`
    /// through the responder chain (archive window, else the app delegate).
    static func menuItem() -> NSMenuItem {
        let sub = NSMenu(title: "CRC SHA")
        for m in methods {
            let item = NSMenuItem(title: displayName(m), action: #selector(ChecksumResponder.calculateChecksum(_:)), keyEquivalent: "")
            item.representedObject = m
            sub.addItem(item)
        }
        let top = NSMenuItem(title: "CRC SHA", action: nil, keyEquivalent: "")
        top.submenu = sub
        return top
    }
}

/// Declares the selector for the responder chain.
@objc protocol ChecksumResponder {
    func calculateChecksum(_ sender: Any?)
}
