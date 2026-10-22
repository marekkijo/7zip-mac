import SwiftUI
import AppKit
import SevenZipKit

struct SettingsView: View {
    @State private var location = AppSettings.extractLocation
    @State private var customFolder = AppSettings.customExtractFolder?.path ?? ""
    @State private var format = AppSettings.defaultFormat
    @State private var tempFolder = AppSettings.customTempFolder?.path ?? ""
    @State private var exePath = AppSettings.executablePathOverride
    @State private var detected = SevenZipLocator.locate()?.path
    @State private var version: String?

    var body: some View {
        Form {
            Section("Extraction") {
                Picker("Default destination:", selection: $location) {
                    ForEach(DefaultExtractLocation.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: location) { _, v in AppSettings.extractLocation = v }
                if location == .customFolder {
                    folderRow("Folder:", text: $customFolder) { AppSettings.customExtractFolder = $0 }
                }
            }
            Section("Compression") {
                Picker("Default archive format:", selection: $format) {
                    ForEach(ArchiveFormat.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: format) { _, v in
                    AppSettings.defaultFormat = v
                    AppSettings.defaultFormatForAdd = v
                }
            }
            Section("Temporary files") {
                folderRow("Temp folder:", text: $tempFolder, placeholder: "System default") { AppSettings.customTempFolder = $0 }
                Text("Used when opening files from an archive, for Quick Look and for nested archives. Cleaned when the app quits.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("7-Zip engine") {
                LabeledContent("Detected:") {
                    Text(detected ?? "Not found — brew install sevenzip").textSelection(.enabled)
                }
                if let version { LabeledContent("Version:") { Text(version) } }
                TextField("Custom 7zz path:", text: $exePath, prompt: Text("Automatic"))
                    .onSubmit(applyExe)
                    .onChange(of: exePath) { _, _ in applyExe() }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .task { await loadVersion() }
    }

    private func applyExe() {
        AppSettings.executablePathOverride = exePath.trimmingCharacters(in: .whitespaces)
        detected = SevenZipLocator.locate()?.path
        Task { await loadVersion() }
    }

    private func loadVersion() async {
        guard let e = try? SevenZipEngine.located() else { version = nil; return }
        version = await e.version()
    }

    private func folderRow(_ label: String, text: Binding<String>, placeholder: String = "",
                           apply: @escaping (URL?) -> Void) -> some View {
        LabeledContent(label) {
            HStack {
                Text(text.wrappedValue.isEmpty ? placeholder : text.wrappedValue)
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(text.wrappedValue.isEmpty ? .secondary : .primary)
                Spacer()
                Button("Choose…") {
                    let p = NSOpenPanel()
                    p.canChooseFiles = false
                    p.canChooseDirectories = true
                    p.canCreateDirectories = true
                    if p.runModal() == .OK, let url = p.url {
                        text.wrappedValue = url.path
                        apply(url)
                    }
                }
                if !text.wrappedValue.isEmpty {
                    Button("Reset") {
                        text.wrappedValue = ""
                        apply(nil)
                    }
                }
            }
        }
    }
}
