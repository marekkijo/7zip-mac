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
    @State private var autoEasy = AppSettings.autoUpdateEasy
    @State private var autoRepack = AppSettings.autoUpdateFullRepack

    @State private var icons = FinderMenuSettings.icons(.standard)
    @State private var eliminateRoot = AppSettings.eliminateDuplicateRoot
    @State private var quarantine = AppSettings.quarantineMode
    @State private var workMode = AppSettings.workingFolderMode
    @State private var workFolder = AppSettings.workingFolder?.path ?? ""
    @State private var workRemovable = AppSettings.workingFolderRemovableOnly
    @State private var viewer = AppSettings.viewerProgram
    @State private var editor = AppSettings.editorProgram
    @State private var diffTool = AppSettings.diffProgram
    @State private var showParent = AppSettings.showParentItem
    @State private var realIcons = AppSettings.showRealIcons
    @State private var gridLines = AppSettings.showGridLines
    @State private var singleClick = AppSettings.singleClickOpen
    @State private var askDrop = AppSettings.askBeforeAddingDropped
    @State private var memoryLimit = AppSettings.extractMemoryGB > 0
    @State private var memoryGB = max(1, AppSettings.extractMemoryGB)

    @State private var language: String = AppLanguage.override ?? ""
    @State private var askRestart = false

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            extraction.tabItem { Label("Extraction", systemImage: "arrow.down.doc") }
            finderMenu.tabItem { Label("Finder Menu", systemImage: "contextualmenu.and.cursorarrow") }
            permissions.tabItem { Label("Permissions", systemImage: "lock.shield") }
            folders.tabItem { Label("Folders", systemImage: "folder") }
            editorTab.tabItem { Label("Editor", systemImage: "pencil") }
            listTab.tabItem { Label("List", systemImage: "list.bullet") }
            advanced.tabItem { Label("Advanced", systemImage: "slider.horizontal.3") }
        }
        .frame(width: 680)
        .task { await loadVersion() }
        .onAppear {
            warnDelete = AppSettings.warnBeforePermanentDelete
            autoEasy = AppSettings.autoUpdateEasy
            autoRepack = AppSettings.autoUpdateFullRepack
            askDrop = AppSettings.askBeforeAddingDropped
        }
    }

    private func page<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        Form { content() }
            .formStyle(.grouped)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var general: some View {
        page {
            Section("Language") {
                Picker("Language:", selection: $language) {
                    Text("System default").tag("")
                    Divider()
                    ForEach(AppLanguage.available, id: \.self) { code in
                        Text(AppLanguage.displayName(code)).tag(code)
                    }
                }
                .onChange(of: language) { _, v in
                    AppLanguage.override = v.isEmpty ? nil : v
                    askRestart = true
                }
                .alert("Restart 7-Zip to change the language?", isPresented: $askRestart) {
                    Button("Restart Now") { AppLanguage.relaunch() }
                    Button("Later", role: .cancel) {}
                } message: {
                    Text("The new language is used after 7-Zip is restarted.")
                }
            }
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
            Section("Compression") {
                Picker("Default archive format:", selection: $format) {
                    ForEach(ArchiveFormat.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: format) { _, v in
                    AppSettings.defaultFormat = v
                    AppSettings.defaultFormatForAdd = v
                }
            }
            Section("7-Zip engine") {
                LabeledContent("Detected:") {
                    Text(detected ?? String(localized: "Not found — brew install sevenzip")).textSelection(.enabled)
                }
                if let version { LabeledContent("Version:") { Text(version) } }
                TextField("Custom 7zz path:", text: $exePath, prompt: Text("Automatic"))
                    .onSubmit(applyExe)
                    .onChange(of: exePath) { _, _ in applyExe() }
            }
        }
    }

    private var extraction: some View {
        page {
            Section("Extraction") {
                Picker("Default destination:", selection: $location) {
                    ForEach(DefaultExtractLocation.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: location) { _, v in AppSettings.extractLocation = v }
                if location == .customFolder {
                    folderRow("Folder:", text: $customFolder) { AppSettings.customExtractFolder = $0 }
                }
            }
            Section("Extract to “name/”") {
                Toggle("Use a new folder (“name 2”) if the folder already exists", isOn: $uniqueFolder)
                    .onChange(of: uniqueFolder) { _, v in AppSettings.extractToFolderUnique = v }
                Text("Off: like 7-Zip, files are extracted into the existing folder and you are asked before replacing files. On: like Archive Utility, a new folder is created. “Extract Here” is not affected.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Eliminate duplication of root folder", isOn: $eliminateRoot)
                    .onChange(of: eliminateRoot) { _, v in AppSettings.eliminateDuplicateRoot = v }
                Picker("Propagate quarantine (Zone.Id):", selection: $quarantine) {
                    ForEach(QuarantineMode.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: quarantine) { _, v in AppSettings.quarantineMode = v }
                Text("Files extracted from a downloaded archive get its quarantine attribute (com.apple.quarantine), so macOS checks them before they open, like Archive Utility. 7-Zip on Windows does the same with the Zone.Identifier stream.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Limit memory usage for extraction", isOn: $memoryLimit)
                    .onChange(of: memoryLimit) { _, v in AppSettings.extractMemoryGB = v ? memoryGB : 0 }
                if memoryLimit {
                    Stepper(value: $memoryGB, in: 1...256) { Text("Max RAM: \(memoryGB) GB") }
                        .onChange(of: memoryGB) { _, v in AppSettings.extractMemoryGB = v }
                }
            } header: { Text("Extraction options") }
        }
    }

    private var finderMenu: some View {
        page {
            Section("Finder context menu") {
                LabeledContent("Extension:") {
                    HStack {
                        Text(extensionEnabled ? "Enabled" : "Not enabled")
                            .foregroundStyle(extensionEnabled ? .green : .secondary)
                        Spacer()
                        Button("Manage…") { FIFinderSyncController.showExtensionManagementInterface() }
                    }
                }
                Toggle("Cascaded context menu", isOn: $cascaded)
                    .onChange(of: cascaded) { _, v in UserDefaults.standard.set(v, forKey: FinderMenuSettings.cascadedKey) }
                Toggle("Icons in context menu", isOn: $icons)
                    .onChange(of: icons) { _, v in UserDefaults.standard.set(v, forKey: FinderMenuSettings.iconsKey) }
            }
            Section("Context menu items:") {
                ForEach(FinderAction.allCases) { action in
                    Toggle(action.settingsTitle, isOn: Binding(
                        get: { !hidden.contains(action) },
                        set: { on in
                            if on { hidden.remove(action) } else { hidden.insert(action) }
                            FinderMenuSettings.setHidden(hidden, .standard)
                        }))
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            extensionEnabled = FIFinderSyncController.isExtensionEnabled
        }
    }

    private var permissions: some View {
        ScrollView {
            Form { PermissionsView() }
                .formStyle(.grouped)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(height: 560)
    }

    private var advanced: some View {
        page {
            Section("Editing files in archives") {
                Toggle("Auto-update easy-to-update archives (zip, non-solid 7z, tar, wim)", isOn: $autoEasy)
                    .onChange(of: autoEasy) { _, v in AppSettings.autoUpdateEasy = v }
                Toggle("Auto-update archives that need a full repack (solid 7z, tar.gz/xz/bz2/zst, gz, xz…)", isOn: $autoRepack)
                    .onChange(of: autoRepack) { _, v in AppSettings.autoUpdateFullRepack = v }
                Text("When a file you opened from an archive is saved, it is written back to the archive (for an archive inside an archive: all the way up) without asking. Off: you are asked each time.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Delete files after compression") {
                Picker("Original files:", selection: $deleteMode) {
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
        }
    }

    private var folders: some View {
        page {
            Section("Working folder") {
                Picker("Working folder", selection: $workMode) {
                    ForEach(WorkingFolderMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                .onChange(of: workMode) { _, v in AppSettings.workingFolderMode = v }
                if workMode == .specified {
                    folderRow("Folder:", text: $workFolder) { AppSettings.workingFolder = $0 }
                }
                Toggle("Use for removable drives only", isOn: $workRemovable)
                    .onChange(of: workRemovable) { _, v in AppSettings.workingFolderRemovableOnly = v }
                Text("Specify a location for temporary archive files. “Current” is the archive’s own folder.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Temporary files") {
                folderRow("Temp folder:", text: $tempFolder, placeholder: "System default") { AppSettings.customTempFolder = $0 }
                Text("Used when opening files from an archive, for Quick Look and for nested archives. Cleaned when the app quits (and with Tools › Delete Temporary Files).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var editorTab: some View {
        page {
            Section("Editor") {
                programRow("View:", text: $viewer, placeholder: "Quick Look") { AppSettings.viewerProgram = $0 }
                programRow("Editor:", text: $editor, placeholder: "TextEdit") { AppSettings.editorProgram = $0 }
                programRow("Diff:", text: $diffTool, placeholder: "opendiff (FileMerge)") { AppSettings.diffProgram = $0 }
                Text("An application (.app) or a command line tool, e.g. /usr/local/bin/code. View (⌘Y, F3), Edit (⌥⌘E, F4) and Diff (two selected files) use these programs.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var listTab: some View {
        page {
            Section("List") {
                Toggle("Show \"..\" item", isOn: $showParent)
                    .onChange(of: showParent) { _, v in AppSettings.showParentItem = v }
                Toggle("Show real file icons", isOn: $realIcons)
                    .onChange(of: realIcons) { _, v in AppSettings.showRealIcons = v }
                Toggle("Show grid lines", isOn: $gridLines)
                    .onChange(of: gridLines) { _, v in AppSettings.showGridLines = v }
                Toggle("Single-click to open an item", isOn: $singleClick)
                    .onChange(of: singleClick) { _, v in AppSettings.singleClickOpen = v }
                Toggle("Ask before adding dropped files", isOn: $askDrop)
                    .onChange(of: askDrop) { _, v in AppSettings.askBeforeAddingDropped = v }
                Text("Rows are always selected across the full width (Full row select), as in macOS lists.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func programRow(_ label: LocalizedStringKey, text: Binding<String>, placeholder: LocalizedStringKey,
                            apply: @escaping (String) -> Void) -> some View {
        LabeledContent(label) {
            HStack {
                TextField("", text: text, prompt: Text(placeholder))
                    .onSubmit { apply(text.wrappedValue) }
                    .onChange(of: text.wrappedValue) { _, v in apply(v) }
                Button("Choose…") {
                    let p = NSOpenPanel()
                    p.canChooseFiles = true
                    p.canChooseDirectories = false
                    p.treatsFilePackagesAsDirectories = false
                    p.directoryURL = URL(fileURLWithPath: "/Applications")
                    if p.runModal() == .OK, let url = p.url { text.wrappedValue = url.path }
                }
            }
        }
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

    private func folderRow(_ label: LocalizedStringKey, text: Binding<String>, placeholder: LocalizedStringKey = "",
                           apply: @escaping (URL?) -> Void) -> some View {
        LabeledContent(label) {
            HStack {
                Group {
                    if text.wrappedValue.isEmpty { Text(placeholder) } else { Text(verbatim: text.wrappedValue) }
                }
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
