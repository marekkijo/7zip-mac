// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Foundation

/// Finder keeps Quick Look thumbnails made for the old file types (e.g. text
/// thumbnails for checksum files) until a restart. When the app's Info.plist
/// (version, document types) changed since the last launch, reset that cache.
enum QuickLookCache {
    private static let key = "InfoPlistFingerprint"

    static func resetIfTypesChanged() {
        let plist = Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist) else { return }
        let fingerprint = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let d = UserDefaults.standard
        guard d.string(forKey: key) != fingerprint else { return }
        d.set(fingerprint, forKey: key)
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
            p.arguments = ["-r", "cache"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
        }
    }
}
