import SwiftUI
import AppKit
import SevenZipKit
import FinderSync

struct SettingsView: View {
    @State private var location = AppSettings.extractLocation
    @State private var customFolder = AppSettings.customExtractFolder?.path ?? ""
    @State private var format = AppSettings.defaultFormat
    @State private var tempFolder = AppSettings.customTempFolder?.path ?? ""
    @State private var exePath = AppSettings.executablePathOverride
    @State private var detected = SevenZipLocator.locate()?.path
    @State private var version: String?
    @State private var cascaded = FinderMenuSettings.cascaded(.standard)
    @State private var hidden = FinderMenuSettings.hidden(.standard)
    @State private var extensionEnabled = FIFinderSyncController.isExtensionEnabled
    @State private var iconStyle = AppIconStyle.current
    @State private var uniqueFolder = AppSettings.extractToFolderUnique
    @State private var deleteMode = AppSettings.deleteAfterCompressionMode
    @State private var warnDelete = AppSettings.warnBeforePermanentDelete

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("App icon:", selection: $iconStyle) {
                    ForEach(AppIconStyle.allCases) { style in
                        Label {
                            Text(style.title)
                        } icon: {
                            if let img = style.image { Image(nsImage: img).resizable().frame(width: 16, height: 16) }
                        }
                        .tag(style)
                    }
                }
                .onChange(of: iconStyle) { _, v in AppIconStyle.current = v }
                Text("Changes the icon in the Dock while the app runs. Finder and the Finder menu keep the default Graphite icon.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Extraction") {
                Picker("Default destination:", selection: $location) {
                    ForEach(DefaultExtractLocation.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: location) { _, v in AppSettings.extractLocation = v }
                if location == .customFolder {
                    folderRow("Folder:", text: $customFolder) { AppSettings.customExtractFolder = $0 }
                }
                Toggle("Extract to “name/”: use a new folder (“name 2”) if it already exists", isOn: $uniqueFolder)
                    .onChange(of: uniqueFolder) { _, v in AppSettings.extractToFolderUnique = v }
                Text("Off: like 7-Zip, files are extracted into the existing folder and you are asked before replacing files. On: like Archive Utility, a new folder is created. “Extract Here” is not affected.")
                    .font(.caption).foregroundStyle(.secondary)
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
            Section("Finder context menu") {
                LabeledContent("Extension:") {
                    HStack {
                        Text(extensionEnabled ? "Enabled" : "Not enabled")
                            .foregroundStyle(extensionEnabled ? .green : .secondary)
                        Spacer()
                        Button("Manage…") { FIFinderSyncController.showExtensionManagementInterface() }
                    }
                }
                if !extensionEnabled {
                    Text("Enable “7-Zip Finder Menu” in System Settings › General › Login Items & Extensions › File Providers / Finder.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Cascaded menu (items in a “7-Zip” submenu)", isOn: $cascaded)
                    .onChange(of: cascaded) { _, v in UserDefaults.standard.set(v, forKey: FinderMenuSettings.cascadedKey) }
                DisclosureGroup("Menu items") {
                    ForEach(FinderAction.allCases) { action in
                        Toggle(action.settingsTitle, isOn: Binding(
                            get: { !hidden.contains(action) },
                            set: { on in
                                if on { hidden.remove(action) } else { hidden.insert(action) }
                                UserDefaults.standard.set(hidden.map(\.rawValue), forKey: FinderMenuSettings.hiddenKey)
                            }))
                    }
                }
            }
            Section("Advanced") {
                Picker("Delete files after compression:", selection: $deleteMode) {
                    ForEach(DeleteMode.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: deleteMode) { _, v in AppSettings.deleteAfterCompressionMode = v }
                if deleteMode == .permanent {
                    Toggle("Warn before deleting", isOn: $warnDelete)
                        .onChange(of: warnDelete) { _, v in AppSettings.warnBeforePermanentDelete = v }
                }
                Text(deleteMode == .trash
                     ? "When “Delete files after compression” is checked in Add to Archive, the original files are moved to the Trash."
                     : "When “Delete files after compression” is checked in Add to Archive, the original files are deleted permanently.")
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
        .onAppear { warnDelete = AppSettings.warnBeforePermanentDelete }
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
