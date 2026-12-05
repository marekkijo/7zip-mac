// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit
import SevenZipKit

/// Extract dialog (7-Zip's options in a macOS form).
struct ExtractDialog: View {
    @ObservedObject var model: ArchiveViewModel
    let request: ExtractRequest
    @Environment(\.dismiss) private var dismiss

    @State private var destination: String = ""
    @State private var pathMode: PathMode = AppSettings.lastPathMode
    @State private var overwrite: OverwriteMode = AppSettings.lastOverwriteMode
    @State private var eliminateRoot: Bool = AppSettings.eliminateDuplicateRoot
    @State private var selectedOnly = true
    @State private var password = ""
    @State private var showPassword = false
    @State private var openFolder = AppSettings.openFolderAfterExtract
    @State private var recent: [String] = UserDefaults.standard.stringArray(forKey: "RecentExtractFolders") ?? []

    private var needsPassword: Bool {
        model.password == nil && (model.listing?.root.encrypted ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Extract").font(.title2)
                // In an overlay: a long path is truncated instead of widening the dialog.
                Color.clear.frame(height: 16).overlay(alignment: .leading) {
                    Text(model.extractBaseURL.path).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }

            // Labels right-aligned in one column, controls left-aligned in the other (macOS forms).
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 10) {
                GridRow {
                    Text("Extract to:").gridColumnAlignment(.trailing)
                    HStack(spacing: 6) {
                        TextField("Destination folder", text: $destination)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 340)
                        if !recent.isEmpty {
                            Menu {
                                ForEach(recent, id: \.self) { r in Button(r) { destination = r } }
                            } label: { Image(systemName: "clock") }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                                .help("Recent destinations")
                        }
                        Button("Choose…") { browse() }.fixedSize()
                    }
                }
                GridRow {
                    Text("Path mode:")
                    Picker("Path mode:", selection: $pathMode) {
                        ForEach(PathMode.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Toggle("Eliminate duplication of root folder", isOn: $eliminateRoot)
                        .disabled(pathMode != .fullPaths)
                }
                GridRow {
                    Text("Overwrite mode:")
                    Picker("Overwrite mode:", selection: $overwrite) {
                        ForEach(OverwriteMode.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if !request.selection.isEmpty {
                    GridRow {
                        Text("Files:")
                        Picker("Files:", selection: $selectedOnly) {
                            Text("Selected files (\(request.selection.count))").tag(true)
                            Text("All files").tag(false)
                        }
                        .pickerStyle(.radioGroup)
                        .labelsHidden()
                    }
                }
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Toggle("Show files in Finder when done", isOn: $openFolder)
                }
                Divider().gridCellColumns(2)
                GridRow {
                    Text("Password:")
                    VStack(alignment: .leading, spacing: 6) {
                        Group {
                            if showPassword {
                                TextField("Password", text: $password)
                            } else {
                                SecureField("Password", text: $password)
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                        Toggle("Show password", isOn: $showPassword)
                        if model.password != nil {
                            Text("Using the password entered for this archive.").font(.caption).foregroundStyle(.secondary)
                        } else if needsPassword {
                            Text("Some files are encrypted.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Extract") { run() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(destination.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 560, alignment: .leading)
        .fixedSize()
        .onAppear {
            destination = AppSettings.defaultExtractDestination(for: model.extractBaseURL).path
        }
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Choose")
        let current = URL(fileURLWithPath: (destination as NSString).expandingTildeInPath)
        panel.directoryURL = FileManager.default.fileExists(atPath: current.path) ? current : current.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url { destination = url.path }
    }

    private func run() {
        let dest = AppSettings.resolvedPath(destination, relativeTo: model.extractBaseURL.deletingLastPathComponent(),
                                            isDirectory: true)
        AppSettings.lastPathMode = pathMode
        AppSettings.lastOverwriteMode = overwrite
        AppSettings.eliminateDuplicateRoot = eliminateRoot
        AppSettings.openFolderAfterExtract = openFolder
        var r = recent.filter { $0 != dest.path }
        r.insert(dest.path, at: 0)
        UserDefaults.standard.set(Array(r.prefix(10)), forKey: "RecentExtractFolders")

        var req = request
        if !selectedOnly { req.selection = [] }
        let settings = ArchiveViewModel.ExtractSettings(destination: dest, pathMode: pathMode, overwrite: overwrite,
                                                        eliminateDuplicateRoot: eliminateRoot,
                                                        password: password.isEmpty ? nil : password,
                                                        openFolderWhenDone: openFolder)
        dismiss()
        DispatchQueue.main.async { model.extract(req, settings: settings) }
    }
}
