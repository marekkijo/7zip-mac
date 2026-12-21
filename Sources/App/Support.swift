// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// Links for supporting the app (GitHub Sponsors, Ko-fi) and the 7-Zip project,
/// and a one-time, easy to dismiss request after the app has been used for a while.
enum Support {
    static let sponsorsURL = URL(string: "https://github.com/sponsors/marekkijo?frequency=one-time")!
    static let kofiURL = URL(string: "https://ko-fi.com/marekkijo")!
    /// 7-Zip's own site, which has Igor Pavlov's donation link.
    static let sevenZipURL = URL(string: "https://www.7-zip.org/")!
    /// The app's source code, license and third-party notices.
    static let sourceURL = URL(string: "https://github.com/marekkijo/7zip-mac")!
    static let issuesURL = URL(string: "https://github.com/marekkijo/7zip-mac/issues")!
    static let privacyURL = URL(string: "https://github.com/marekkijo/7zip-mac/blob/main/PRIVACY.md")!

    /// After this many opened archives the request is shown once.
    static let promptAfterArchives = 50

    private enum Key {
        static let openedCount = "SupportOpenedArchiveCount"
        static let promptShown = "SupportPromptShown"
    }

    /// Call when an archive window opens.
    static func archiveOpened() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: Key.promptShown) else { return }
        let count = d.integer(forKey: Key.openedCount) + 1
        d.set(count, forKey: Key.openedCount)
        guard count >= promptAfterArchives else { return }
        d.set(true, forKey: Key.promptShown)
        // Let the archive window appear first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated { showPrompt() } }
    }

    @MainActor private static var promptWindow: NSWindow?

    /// A small, normal window (not modal): it can be closed or ignored.
    @MainActor static func showPrompt() {
        if let promptWindow { promptWindow.makeKeyAndOrderFront(nil); return }
        let hosting = NSHostingController(rootView: SupportPromptView { promptWindow?.close() })
        let w = NSWindow(contentViewController: hosting)
        w.title = String(localized: "Support 7-Zip")
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        promptWindow = w
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated { promptWindow = nil }
        }
    }

    /// Lines for the About panel, with clickable links.
    static func aboutCredits(font: NSFont, color: NSColor) -> NSAttributedString {
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        let s = NSMutableAttributedString(
            string: String(localized: "Unofficial macOS front-end using the 7-Zip engine by Igor Pavlov.") + "\n\n",
            attributes: base)
        func link(_ title: String, _ url: URL) {
            s.append(NSAttributedString(string: title, attributes: base.merging([.link: url]) { $1 }))
        }
        // GPL "Appropriate Legal Notices": license, no warranty, where the source is.
        s.append(NSAttributedString(
            string: String(localized: "Free software under the GNU General Public License, version 3 or later. It comes with ABSOLUTELY NO WARRANTY.") + "\n",
            attributes: base))
        s.append(NSAttributedString(string: String(localized: "Source code and licenses:") + " ", attributes: base))
        link("GitHub", sourceURL)
        s.append(NSAttributedString(string: "\n", attributes: base))
        link(String(localized: "Privacy Policy"), privacyURL)
        s.append(NSAttributedString(string: "\n\n", attributes: base))
        s.append(NSAttributedString(string: String(localized: "Support this app:") + " ", attributes: base))
        link("GitHub Sponsors", sponsorsURL)
        s.append(NSAttributedString(string: " · ", attributes: base))
        link("Ko-fi", kofiURL)
        s.append(NSAttributedString(string: "\n" + String(localized: "Support 7-Zip:") + " ", attributes: base))
        link("7-zip.org", sevenZipURL)
        s.addAttribute(.paragraphStyle, value: center, range: NSRange(location: 0, length: s.length))
        return s
    }

    static func openSponsors(_ sender: Any?) { NSWorkspace.shared.open(sponsorsURL) }
    static func openKofi(_ sender: Any?) { NSWorkspace.shared.open(kofiURL) }
    static func openPrivacy(_ sender: Any?) { NSWorkspace.shared.open(privacyURL) }
}

/// Menu target for the support links (Help menu).
final class SupportLinks: NSObject {
    static let shared = SupportLinks()
    @objc func openSponsors(_ sender: Any?) { Support.openSponsors(sender) }
    @objc func openKofi(_ sender: Any?) { Support.openKofi(sender) }
    @objc func openPrivacy(_ sender: Any?) { Support.openPrivacy(sender) }
}
