import AppKit

/// The "CRC SHA" submenu (File menu, archive context menu), as in 7-Zip.
@MainActor
enum ChecksumMethod {
    /// 7zz -scrc method names, in menu order; "*" = all methods.
    static let methods = ["CRC32", "CRC64", "SHA1", "SHA256", "*"]

    static func displayName(_ method: String) -> String {
        switch method {
        case "CRC32": return "CRC-32"
        case "CRC64": return "CRC-64"
        case "SHA1": return "SHA-1"
        case "SHA256": return "SHA-256"
        default: return method
        }
    }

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
