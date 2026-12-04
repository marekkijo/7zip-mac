// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit
import SevenZipKit

/// Start window; also explains how to install 7zz when it is missing.
struct WelcomeView: View {
    var onOpen: () -> Void
    var onNew: () -> Void
    @State private var engineFound = SevenZipLocator.locate() != nil

    private let installCommand = "brew install sevenzip"

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("7-Zip").font(.largeTitle)
            if engineFound {
                Text("Open an archive to browse its contents, or create a new one.")
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button { onOpen() } label: { Label("Open Archive…", systemImage: "folder") }
                        .controlSize(.large)
                    Button { onNew() } label: { Label("New Archive…", systemImage: "archivebox") }
                        .controlSize(.large)
                }
                Text("Tip: drop files on the Dock icon to open archives.")
                    .font(.caption).foregroundStyle(.tertiary)
            } else {
                VStack(spacing: 10) {
                    Label("The 7-Zip engine (7zz) is not installed", systemImage: "exclamationmark.triangle")
                        .font(.headline).foregroundStyle(.orange)
                    Text("This app uses the official 7-Zip command line tool (7zz). Install it with Homebrew:")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    HStack {
                        Text(installCommand)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(installCommand, forType: .string)
                        } label: { Image(systemName: "doc.on.doc") }
                            .help("Copy")
                    }
                    Text("Don't have Homebrew? See brew.sh").font(.caption).foregroundStyle(.secondary)
                    Button("Check Again") { engineFound = SevenZipLocator.locate() != nil }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(36)
        .frame(width: 480)
    }
}
