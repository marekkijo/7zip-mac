// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import SevenZipKit

/// RAR in the Lite variant: it ships no RAR code and reads RAR archives with a
/// tool the user installed (the official 7zz from 7-zip.org, or unar).
enum RarHelp {
    static let downloadURL = URL(string: "https://www.7-zip.org/download.html")!
    static let brewCommand = "brew install unar"

    /// True for a RAR archive that no installed tool can read.
    static func needsTool(for url: URL) -> Bool {
        guard SevenZipEngine.openType(for: url) == nil || SevenZipEngine.openType(for: url)?.lowercased().hasPrefix("rar") == true,
              RarSupport.isRarArchive(url) else { return false }
        return !RarSupport.isAvailable
    }

    /// Stores whether RAR can be read (the Finder menu reads it) — at launch,
    /// when the app becomes active and when the engine setting changes.
    static func refreshAvailability() {
        DispatchQueue.global(qos: .utility).async {
            let available = RarSupport.isAvailable
            DispatchQueue.main.async {
                let d = UserDefaults.standard
                if d.object(forKey: FinderMenuSettings.rarToolKey) == nil || d.bool(forKey: FinderMenuSettings.rarToolKey) != available {
                    d.set(available, forKey: FinderMenuSettings.rarToolKey)
                }
            }
        }
    }

    @MainActor static func showMissingAlert(for url: URL?, window: NSWindow?) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(localized: "RAR needs an extra tool")
        var info = ""
        if let url { info = String(localized: "“\(url.lastPathComponent)” is a RAR archive.") + " " }
        info += String(localized: "This version of 7-Zip does not include the RAR decoder. It uses one that you install:")
        info += "\n\n• " + String(localized: "The official 7-Zip for macOS (7zz) from 7-zip.org: unpack it into /Applications/7-Zip, /usr/local/bin or ~/bin, or choose it in Settings › General.")
        info += "\n\n• " + String(localized: "unar, the command line tool of The Unarchiver: run “brew install unar” in Terminal.")
        info += "\n\n" + String(localized: "Then open the archive again.")
        alert.informativeText = info
        alert.addButton(withTitle: String(localized: "Open Settings"))
        alert.addButton(withTitle: String(localized: "Go to 7-zip.org"))
        alert.addButton(withTitle: String(localized: "Copy “brew install unar”"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let handle: (NSApplication.ModalResponse) -> Void = { r in
            switch r {
            case .alertFirstButtonReturn: AppDelegate.shared?.showSettings(tab: .permissions)
            case .alertSecondButtonReturn: NSWorkspace.shared.open(downloadURL)
            case .alertThirdButtonReturn: copyBrewCommand()
            default: break
            }
        }
        if let window, window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(alert.runModal())
        }
    }

    static func copyBrewCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(brewCommand, forType: .string)
    }
}

/// RAR support status, with how to get it (Settings › Permissions).
struct RarSupportRows: View {
    @State private var status: RarSupport.Status?

    var body: some View {
        Group {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: icon).foregroundStyle(color)
                Text("RAR archives")
                Spacer()
                Text(statusText).foregroundStyle(.secondary)
            }
            if let path {
                Text(verbatim: path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .lineLimit(1).truncationMode(.middle)
            }
            if status == .missing {
                Text("This version of 7-Zip does not include the RAR decoder. Install the official 7-Zip for macOS (7zz) from 7-zip.org — unpack it into /Applications/7-Zip, /usr/local/bin or ~/bin, or choose it in Settings › General — or run “brew install unar” in Terminal.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if case .tool(.unar)? = status {
                Text("RAR archives are read with unar: open, extract and test. For RAR the official 7-Zip for macOS gives the same results as on Windows.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !isBuiltIn {
                HStack {
                    Button("Go to 7-zip.org") { NSWorkspace.shared.open(RarHelp.downloadURL) }
                    Button("Copy “brew install unar”") { RarHelp.copyBrewCommand() }
                    Spacer()
                    Button("Check Again") { refresh() }
                }
            }
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        status = RarSupport.status()
        RarHelp.refreshAvailability()
    }

    private var isBuiltIn: Bool { if case .builtIn? = status { return true } else { return false } }

    private var icon: String {
        switch status {
        case .missing?: return "exclamationmark.circle.fill"
        case nil: return "circle"
        default: return "checkmark.circle.fill"
        }
    }

    private var color: Color {
        switch status {
        case .missing?: return .orange
        case nil: return .secondary
        default: return .green
        }
    }

    private var statusText: String {
        switch status {
        case .builtIn?: return String(localized: "Supported by 7zz")
        case .tool(.sevenZip)?: return String(localized: "Official 7-Zip (7zz)")
        case .tool(.unar)?: return String(localized: "unar (read only)")
        case .missing?: return String(localized: "Needs an extra tool")
        case nil: return ""
        }
    }

    private var path: String? {
        switch status {
        case .builtIn(let p)?: return p
        case .tool(let t)?: return t.path
        default: return nil
        }
    }
}
