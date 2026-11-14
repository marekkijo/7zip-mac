import SwiftUI
import AppKit
import SevenZipKit

/// Mirrors the Windows 7-Zip "Extract" dialog.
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
        VStack(alignment: .leading, spacing: 14) {
            Text("Extract").font(.title2)
            Text(model.extractBaseURL.path).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)

            VStack(alignment: .leading, spacing: 4) {
                Text("Extract to:")
                HStack {
                    TextField("Destination folder", text: $destination)
                        .textFieldStyle(.roundedBorder)
                    if !recent.isEmpty {
                        Menu {
                            ForEach(recent, id: \.self) { r in Button(r) { destination = r } }
                        } label: { Image(systemName: "clock") }
                            .menuStyle(.borderlessButton)
                            .frame(width: 30)
                            .help("Recent destinations")
                    }
                    Button("…") { browse() }.help("Choose a folder")
                }
            }

            HStack(alignment: .top, spacing: 24) {
                Form {
                    Picker("Path mode:", selection: $pathMode) {
                        ForEach(PathMode.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Eliminate duplication of root folder", isOn: $eliminateRoot)
                        .disabled(pathMode != .fullPaths)
                    Picker("Overwrite mode:", selection: $overwrite) {
                        ForEach(OverwriteMode.allCases) { Text($0.title).tag($0) }
                    }
                    if !request.selection.isEmpty {
                        Picker("Files:", selection: $selectedOnly) {
                            Text("Selected files (\(request.selection.count))").tag(true)
                            Text("All files").tag(false)
                        }
                        .pickerStyle(.radioGroup)
                    }
                    Toggle("Show files in Finder when done", isOn: $openFolder)
                }
                .formStyle(.columns)

                GroupBox("Password") {
                    VStack(alignment: .leading) {
                        if showPassword {
                            TextField("Password", text: $password).textFieldStyle(.roundedBorder)
                        } else {
                            SecureField("Password", text: $password).textFieldStyle(.roundedBorder)
                        }
                        Toggle("Show password", isOn: $showPassword)
                        if model.password != nil {
                            Text("Using the password entered for this archive.").font(.caption).foregroundStyle(.secondary)
                        } else if needsPassword {
                            Text("Some files are encrypted.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 200)
                    .padding(4)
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
        .frame(width: 620)
        .onAppear {
            destination = AppSettings.defaultExtractDestination(for: model.extractBaseURL).path
        }
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        let current = URL(fileURLWithPath: (destination as NSString).expandingTildeInPath)
        panel.directoryURL = FileManager.default.fileExists(atPath: current.path) ? current : current.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url { destination = url.path }
    }

    private func run() {
        let dest = URL(fileURLWithPath: (destination.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath,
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
