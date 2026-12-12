// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit
import SevenZipKit
import FinderSync

/// Settings tabs, shown as toolbar tabs (SettingsWindow).
enum SettingsTab: String, CaseIterable {
    case general, extraction, finderMenu, permissions, list, advanced, support

    var title: String {
        switch self {
        case .general: return String(localized: "General")
        case .extraction: return String(localized: "Extraction")
        case .finderMenu: return String(localized: "Finder Menu")
        case .permissions: return String(localized: "Permissions")
        case .list: return String(localized: "List")
        case .advanced: return String(localized: "Advanced")
        case .support: return String(localized: "Support")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .extraction: return "arrow.down.doc"
        case .finderMenu: return "contextualmenu.and.cursorarrow"
        case .permissions: return "lock.shield"
        case .list: return "list.bullet"
        case .advanced: return "slider.horizontal.3"
        case .support: return "heart"
        }
    }
}

/// One Settings tab. Its ideal height is read by SettingsPage (intrinsic size).
struct SettingsView: View {
    let tab: SettingsTab
    /// Called with the page's natural height while SwiftUI lays it out (synchronously).
    var onHeight: (CGFloat) -> Void = { _ in }

    @State private var location = AppSettings.extractLocation
    @State private var customFolder = AppSettings.customExtractFolder?.path ?? ""
    @State private var exePath = AppSettings.executablePathOverride
    @State private var detected = SevenZipLocator.locate()?.path
    @State private var version: String?
    @State private var unarPath = UserDefaults.standard.string(forKey: RarSupport.unarOverrideKey) ?? ""
    @State private var rarStatus: RarSupport.Status?
    @State private var rarVersion: String?
    @State private var cascaded = FinderMenuSettings.cascaded(.standard)
    @State private var hidden = FinderMenuSettings.hidden(.standard)
    @State private var extensionEnabled = FIFinderSyncController.isExtensionEnabled
    @State private var iconStyle = AppIconStyle.current
    @State private var quitAfterLastWindow = AppSettings.quitAfterLastWindow
    @State private var uniqueFolder = AppSettings.extractToFolderUnique
    @State private var doubleClick = AppSettings.doubleClickAction
    @State private var afterExtraction = AppSettings.archiveAfterExtraction
    @State private var deleteMode = AppSettings.deleteAfterCompressionMode
    @State private var warnDelete = AppSettings.warnBeforePermanentDelete
    @State private var autoEasy = AppSettings.autoUpdateEasy
    @State private var autoRepack = AppSettings.autoUpdateFullRepack
    @State private var junkMode = AppSettings.junkFilesMode
    @State private var junkSkipped = AppSettings.junkFilesSkipped

    @State private var icons = FinderMenuSettings.icons(.standard)
    @State private var iconColor = FinderMenuSettings.iconColor(.standard)
    @State private var eliminateRoot = AppSettings.eliminateDuplicateRoot
    @State private var quarantine = AppSettings.quarantineMode
    @State private var realIcons = AppSettings.showRealIcons
    @State private var askDrop = AppSettings.askBeforeAddingDropped
    @State private var memoryLimit = AppSettings.extractMemoryGB > 0
    @State private var memoryGB = max(1, AppSettings.extractMemoryGB)
    @State private var showChecksumItems = false

    @State private var language: String = AppLanguage.pickerValue
    @State private var askRestart = false

    var body: some View {
        Group {
            switch tab {
            case .general: general.task { await loadVersion() }
            case .extraction: extraction
            case .finderMenu: finderMenu
            case .permissions: page { PermissionsView() }
            case .list: listTab
            case .advanced: advanced
            case .support: support
            }
        }
        .frame(width: SettingsWindow.width)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
        // Pinned to the top: if the hosting view is ever taller or shorter than the
        // page, the rows stay put instead of being centered (the one-frame "jump").
        .frame(maxHeight: .infinity, alignment: .top)
        // Rows appear at once; the window then resizes in one smooth step.
        .transaction { $0.animation = nil }
        .onAppear(perform: reload)
        // Settings changed elsewhere ("Don't ask again", menus): show them at once.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in reload() }
    }

    /// Reads every value again from UserDefaults (the source of truth).
    private func reload() {
        func update<T: Equatable>(_ state: inout T, _ value: T) { if state != value { state = value } }
        update(&location, AppSettings.extractLocation)
        update(&customFolder, AppSettings.customExtractFolder?.path ?? "")
        update(&cascaded, FinderMenuSettings.cascaded(.standard))
        update(&hidden, FinderMenuSettings.hidden(.standard))
        update(&icons, FinderMenuSettings.icons(.standard))
        update(&iconColor, FinderMenuSettings.iconColor(.standard))
        update(&iconStyle, AppIconStyle.current)
        update(&uniqueFolder, AppSettings.extractToFolderUnique)
        update(&doubleClick, AppSettings.doubleClickAction)
        update(&afterExtraction, AppSettings.archiveAfterExtraction)
        update(&deleteMode, AppSettings.deleteAfterCompressionMode)
        update(&warnDelete, AppSettings.warnBeforePermanentDelete)
        update(&autoEasy, AppSettings.autoUpdateEasy)
        update(&autoRepack, AppSettings.autoUpdateFullRepack)
        update(&eliminateRoot, AppSettings.eliminateDuplicateRoot)
        update(&quarantine, AppSettings.quarantineMode)
        update(&realIcons, AppSettings.showRealIcons)
        update(&askDrop, AppSettings.askBeforeAddingDropped)
        update(&memoryLimit, AppSettings.extractMemoryGB > 0)
        if AppSettings.extractMemoryGB > 0 { update(&memoryGB, AppSettings.extractMemoryGB) }
        update(&language, AppLanguage.pickerValue)
    }

    private func page<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        Form { content() }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var general: some View {
        page {
            Section("Language") {
                Picker("Language:", selection: $language) {
                    Text("System default").tag(AppLanguage.systemTag)
                    ForEach(AppLanguage.available, id: \.self) { code in
                        Text(AppLanguage.displayName(code)).tag(code)
                    }
                }
                .onChange(of: language) { _, v in
                    AppLanguage.override = v == AppLanguage.systemTag ? nil : v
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
                            if let img = style.menuImage { Image(nsImage: img) }
                        }
                        .tag(style)
                    }
                }
                .onChange(of: iconStyle) { _, v in AppIconStyle.current = v }
                Text("Changes the icon in the Dock while the app runs. Finder keeps the icon the app was installed with.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Behavior") {
                Toggle("Quit 7-Zip when the last window is closed", isOn: $quitAfterLastWindow)
                    .onChange(of: quitAfterLastWindow) { _, v in AppSettings.quitAfterLastWindow = v }
                Text("When off, 7-Zip keeps running with no windows open until you quit it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if SevenZipLocator.bundledPath != nil {
                // Full: the bundled official 7zz, nothing to choose.
                Section {
                    LabeledContent("Version:") { Text(version ?? "").textSelection(.enabled) }
                } header: {
                    Text("7-Zip engine")
                } footer: {
                    Text("This version includes the official 7-Zip (7zz), which also reads RAR archives.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Section("7-Zip engine") {
                    LabeledContent("Detected:") {
                        Text(detected ?? String(localized: "Not found — brew install sevenzip")).textSelection(.enabled)
                    }
                    if let version { LabeledContent("Version:") { Text(version) } }
                    LabeledContent("Custom 7zz:") {
                        HStack {
                            TextField("Custom 7zz path:", text: $exePath, prompt: Text("Automatic"))
                                .labelsHidden()
                                .onSubmit(applyExe)
                                .onChange(of: exePath) { _, _ in applyExe() }
                            Button("Choose…") { chooseExe() }
                            if !exePath.isEmpty { Button("Reset") { exePath = "" } }
                        }
                    }
                }
                Section {
                    LabeledContent("Detected:") { Text(rarDetected).textSelection(.enabled) }
                    if let rarVersion { LabeledContent("Version:") { Text(rarVersion) } }
                    LabeledContent("Custom unar:") {
                        HStack {
                            TextField("Custom unar path:", text: $unarPath, prompt: Text("Automatic"))
                                .labelsHidden()
                                .onSubmit(applyUnar)
                                .onChange(of: unarPath) { _, _ in applyUnar() }
                            Button("Choose…") { chooseUnar() }
                            if !unarPath.isEmpty { Button("Reset") { unarPath = "" } }
                        }
                    }
                } header: {
                    Text("RAR archives")
                } footer: {
                    Text("This version uses Homebrew's sevenzip (7zz) for archives and unar for RAR archives.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshRar() }
            }
        }
    }

    private var support: some View {
        page {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text("7-Zip for macOS is free. If it is useful to you, you can support its development.")
                        .fixedSize(horizontal: false, vertical: true)
                    SupportCards()
                }
                .padding(.vertical, 4)
            } header: {
                Text("Support this app")
            } footer: {
                Text("Ideas or problems? Let me know on [GitHub](https://github.com/marekkijo/7zip-mac/issues).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("The original 7-Zip") {
                OriginalCredit(boxed: false)
            }
            Section {
                LabeledContent("App version:") { Text(Self.appVersion).textSelection(.enabled) }
            }
        }
    }

    /// "0.1.0 (1)", as the About panel shows it.
    static var appVersion: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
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
                Picker("After extracting a whole archive:", selection: $afterExtraction) {
                    ForEach(ArchiveAfterExtraction.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: afterExtraction) { _, v in AppSettings.archiveAfterExtraction = v }
                Text("Only when the whole archive was extracted without errors or warnings. Split and nested archives are always kept.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Opening archives") {
                Picker("Double-clicking an archive:", selection: $doubleClick) {
                    ForEach(DoubleClickAction.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: doubleClick) { _, v in AppSettings.doubleClickAction = v }
                Text("Used when 7-Zip is the archive's default app. You can still browse it with File › Open… or from the Finder menu.")
                    .font(.caption).foregroundStyle(.secondary)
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
                Picker("Copy quarantine to extracted files:", selection: $quarantine) {
                    ForEach(QuarantineMode.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: quarantine) { _, v in AppSettings.quarantineMode = v }
                Text("Files extracted from a downloaded archive get its quarantine attribute (com.apple.quarantine), so macOS checks them before they open, like Archive Utility.")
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
                Picker("Icon color:", selection: $iconColor) {
                    ForEach(MenuIconColor.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!icons)
                .onChange(of: iconColor) { _, v in UserDefaults.standard.set(v.rawValue, forKey: FinderMenuSettings.iconColorKey) }
            }
            Section("Context menu items:") {
                ForEach(FinderAction.allCases.filter { !$0.isChecksum }) { itemToggle($0) }
                DisclosureGroup("CRC SHA", isExpanded: $showChecksumItems) {
                    ForEach(FinderAction.allCases.filter(\.isChecksum)) { itemToggle($0) }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            extensionEnabled = FIFinderSyncController.isExtensionEnabled
        }
    }

    private func itemToggle(_ action: FinderAction) -> some View {
        Toggle(action.settingsTitle, isOn: Binding(
            get: { !hidden.contains(action) },
            set: { on in
                if on { hidden.remove(action) } else { hidden.insert(action) }
                FinderMenuSettings.setHidden(hidden, .standard)
            }))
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
            Section("macOS files when compressing") {
                Picker(".DS_Store and similar:", selection: $junkMode) {
                    ForEach(JunkFilesMode.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: junkMode) { _, v in AppSettings.junkFilesMode = v }
                if junkMode == .choose {
                    ForEach(MacJunk.allCases) { item in
                        Toggle(isOn: Binding(
                            get: { junkSkipped.contains(item) },
                            set: { on in
                                if on { junkSkipped.insert(item) } else { junkSkipped.remove(item) }
                                AppSettings.junkFilesSkipped = junkSkipped
                            })) {
                            Text(item.displayName).font(.body.monospaced())
                        }
                    }
                }
                Text("Files Finder and Spotlight leave in folders (.DS_Store, ._*, __MACOSX, .Spotlight-V100…). Skipped files are not added to new or updated archives.")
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

    private var listTab: some View {
        page {
            Section("List") {
                Toggle("Show real file icons", isOn: $realIcons)
                    .onChange(of: realIcons) { _, v in AppSettings.showRealIcons = v }
                Toggle("Ask before adding dropped files", isOn: $askDrop)
                    .onChange(of: askDrop) { _, v in AppSettings.askBeforeAddingDropped = v }
            }
        }
    }

    private func applyExe() {
        AppSettings.executablePathOverride = exePath.trimmingCharacters(in: .whitespaces)
        SevenZipLocator.invalidateCache()
        detected = SevenZipLocator.locate()?.path
        RarHelp.refreshAvailability()
        Task { await loadVersion() }
    }

    private func chooseExe() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.showsHiddenFiles = true
        p.treatsFilePackagesAsDirectories = true
        p.message = String(localized: "Choose the 7zz command line tool")
        if !exePath.isEmpty { p.directoryURL = URL(fileURLWithPath: exePath).deletingLastPathComponent() }
        guard p.runModal() == .OK, let url = p.url else { return }
        guard FileManager.default.isExecutableFile(atPath: url.path), SevenZipProbe.info(for: url) != nil else {
            let a = NSAlert()
            a.messageText = String(localized: "This is not a 7-Zip command line tool.")
            a.informativeText = String(localized: "Choose the 7zz file, for example from the 7-Zip for macOS download on 7-zip.org.")
            a.runModal()
            return
        }
        exePath = url.path
    }

    private func loadVersion() async {
        refreshRar()
        guard let e = try? SevenZipEngine.located() else { version = nil; return }
        version = await e.version()
    }

    private var rarDetected: String {
        switch rarStatus {
        case .builtIn?: return String(localized: "Built into 7zz")
        case .tool(let t)?: return t.path
        case .missing?: return String(localized: "Not found — brew install unar")
        case nil: return ""
        }
    }

    private func refreshRar() {
        let status = RarSupport.status()
        rarStatus = status
        switch status {
        case .tool(.unar(let u, _)): rarVersion = RarSupport.unarVersion(u)
        case .tool(.sevenZip(let u)): rarVersion = SevenZipProbe.info(for: u)?.version.map { "7-Zip " + $0 }
        default: rarVersion = nil
        }
        RarHelp.refreshAvailability()
    }

    private func applyUnar() {
        let path = unarPath.trimmingCharacters(in: .whitespaces)
        if path.isEmpty { UserDefaults.standard.removeObject(forKey: RarSupport.unarOverrideKey) }
        else { UserDefaults.standard.set(path, forKey: RarSupport.unarOverrideKey) }
        refreshRar()
    }

    private func chooseUnar() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.showsHiddenFiles = true
        p.treatsFilePackagesAsDirectories = true
        p.message = String(localized: "Choose the unar command line tool")
        if !unarPath.isEmpty { p.directoryURL = URL(fileURLWithPath: unarPath).deletingLastPathComponent() }
        guard p.runModal() == .OK, let url = p.url else { return }
        guard RarSupport.unarPair(url) != nil, RarSupport.unarVersion(url) != nil else {
            let a = NSAlert()
            a.messageText = String(localized: "This is not the unar command line tool.")
            a.informativeText = String(localized: "Choose the unar file, for example from Homebrew (brew install unar). lsar must be in the same folder.")
            a.runModal()
            return
        }
        unarPath = url.path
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

/// Settings window: one toolbar tab per page. The window fits the selected
/// page (top edge fixed), up to 600 pt; taller pages scroll. The last tab and
/// the window position are remembered.
///
/// The toolbar and page switching are done here, not by NSTabViewController:
/// in toolbar mode it resizes the window on its own (to the page view's stale
/// frame), which fought with our resize and could leave the window a few rows tall.
@MainActor
final class SettingsWindow: NSViewController, NSToolbarDelegate {
    static let maxHeight: CGFloat = 600
    static let width: CGFloat = 680
    static let tabKey = "SettingsSelectedTab"

    let pages: [SettingsPage] = SettingsTab.allCases.map { SettingsPage(tab: $0) }
    private(set) var selected: SettingsPage?

    static func make() -> NSWindow {
        let c = SettingsWindow()
        let w = NSWindow(contentViewController: c)
        w.styleMask = [.titled, .closable]
        let toolbar = NSToolbar(identifier: "SettingsToolbar")
        toolbar.delegate = c
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        w.toolbar = toolbar
        w.toolbarStyle = .preference
        w.isReleasedWhenClosed = false
        let saved = UserDefaults.standard.string(forKey: tabKey).flatMap(SettingsTab.init(rawValue:))
        c.select(saved ?? .general, animate: false)
        if !w.setFrameUsingName("Settings") { w.center() }
        w.setFrameAutosaveName("Settings")
        c.fitWindow(animate: false)
        return w
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 300))
    }

    /// Shows a page and resizes the window for it in the same pass.
    func select(_ tab: SettingsTab, animate: Bool) {
        guard let page = pages.first(where: { $0.tab == tab }), page !== selected else { return }
        selected?.view.removeFromSuperview()
        selected = page
        page.onHeightChange = { [weak self, weak page] in
            guard let self, page === self.selected else { return }
            self.fitWindow(animate: self.view.window?.isVisible == true)
        }
        page.view.frame = view.bounds
        page.view.autoresizingMask = [.width, .height]
        view.addSubview(page.view)
        page.measure()
        view.window?.title = tab.title
        view.window?.toolbar?.selectedItemIdentifier = NSToolbarItem.Identifier(tab.rawValue)
        UserDefaults.standard.set(tab.rawValue, forKey: Self.tabKey)
        fitWindow(animate: animate)
    }

    /// Resizes the window to the selected page, keeping its top edge in place.
    func fitWindow(animate: Bool) {
        guard let window = view.window, let page = selected else { return }
        let height = min(max(page.contentHeight, 100), Self.maxHeight)
        var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: Self.width, height: height))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        guard frame != window.frame else { return }
        if animate {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                window.animator().setFrame(frame, display: true)
            }
        } else {
            window.setFrame(frame, display: true)
        }
    }

    // MARK: Toolbar

    private var identifiers: [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map { NSToolbarItem.Identifier($0.rawValue) }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { identifiers }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { identifiers }
    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { identifiers }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let tab = SettingsTab(rawValue: id.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = tab.title
        item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
        item.target = self
        item.action = #selector(toolbarItemClicked(_:))
        return item
    }

    @objc private func toolbarItemClicked(_ sender: NSToolbarItem) {
        guard let tab = SettingsTab(rawValue: sender.itemIdentifier.rawValue) else { return }
        select(tab, animate: true)
    }
}

/// Top-left anchored document view, so the page stays pinned to the top of the window.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Hosting view that reports a change of the page's ideal size at once, while
/// SwiftUI updates the view, so the new frame is set before anything is drawn.
private final class SettingsHostingView: NSHostingView<SettingsView> {
    var onInvalidate: (() -> Void)?
    private var reporting = false

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        guard !reporting else { return }
        reporting = true
        defer { reporting = false }
        onInvalidate?()
    }
}

/// A Settings page in a scroll view; the scroller appears only when the page is
/// taller than the window can be.
@MainActor
final class SettingsPage: NSViewController {
    let tab: SettingsTab
    var onHeightChange: (() -> Void)?
    private let scroll = NSScrollView()
    private let document = FlippedView()
    private var hosting: SettingsHostingView!
    private(set) var contentHeight: CGFloat = 0

    init(tab: SettingsTab) {
        self.tab = tab
        super.init(nibName: nil, bundle: nil)
        title = tab.title
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        hosting = SettingsHostingView(rootView: SettingsView(tab: tab) { [weak self] h in self?.apply(height: h) })
        hosting.sizingOptions = [.intrinsicContentSize]
        document.addSubview(hosting)
        scroll.documentView = document
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.frame = NSRect(x: 0, y: 0, width: SettingsWindow.width, height: 300)
        view = scroll
        measure()
    }

    /// Reads the page's ideal height and, if it changed, resizes the page and the window.
    func measure() {
        guard let hosting else { return }
        var h = hosting.intrinsicContentSize.height
        if h <= 0 || h == NSView.noIntrinsicMetric { h = hosting.fittingSize.height }
        apply(height: h)
    }

    /// Resizes the page and the window to a new natural height, at once (no async hop).
    func apply(height: CGFloat) {
        let h = ceil(height)
        guard h > 0, abs(h - contentHeight) > 0.5 else { return }
        contentHeight = h
        let frame = NSRect(x: 0, y: 0, width: SettingsWindow.width, height: h)
        document.frame = frame
        hosting.frame = frame
        let scrolls = h > SettingsWindow.maxHeight
        scroll.hasVerticalScroller = scrolls
        if !scrolls { scroll.contentView.scroll(to: .zero) }
        scroll.reflectScrolledClipView(scroll.contentView)
        onHeightChange?()
    }
}
