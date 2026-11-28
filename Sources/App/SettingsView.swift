import SwiftUI
import AppKit
import SevenZipKit
import FinderSync

/// Settings tabs, shown as toolbar tabs (SettingsWindow).
enum SettingsTab: String, CaseIterable {
    case general, extraction, finderMenu, permissions, list, advanced

    var title: String {
        switch self {
        case .general: return String(localized: "General")
        case .extraction: return String(localized: "Extraction")
        case .finderMenu: return String(localized: "Finder Menu")
        case .permissions: return String(localized: "Permissions")
        case .list: return String(localized: "List")
        case .advanced: return String(localized: "Advanced")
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
        }
    }
}

/// One Settings tab. Reports its natural height so the window can fit it.
struct SettingsView: View {
    let tab: SettingsTab
    var onHeight: (CGFloat) -> Void = { _ in }

    @State private var location = AppSettings.extractLocation
    @State private var customFolder = AppSettings.customExtractFolder?.path ?? ""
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
            }
        }
        .frame(width: SettingsWindow.width)
        .fixedSize(horizontal: false, vertical: true)
        // Rows appear at once; the window then resizes in one smooth step.
        .transaction { $0.animation = nil }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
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
        update(&iconStyle, AppIconStyle.current)
        update(&uniqueFolder, AppSettings.extractToFolderUnique)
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
                            if let img = style.image { Image(nsImage: img).resizable().frame(width: 16, height: 16) }
                        }
                        .tag(style)
                    }
                }
                .onChange(of: iconStyle) { _, v in AppIconStyle.current = v }
                Text("Changes the icon in the Dock while the app runs. Finder and the Finder menu keep the default Graphite icon.")
                    .font(.caption).foregroundStyle(.secondary)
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

/// Settings window: one toolbar tab per page. The window fits the selected
/// page (top-aligned), up to 600 pt; taller pages scroll. The last tab and the
/// window position are remembered.
@MainActor
final class SettingsWindow: NSTabViewController {
    static let maxHeight: CGFloat = 600
    static let width: CGFloat = 680
    static let tabKey = "SettingsSelectedTab"

    static func make() -> NSWindow {
        let tabs = SettingsWindow()
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = []
        for tab in SettingsTab.allCases {
            let page = SettingsPage(tab: tab)
            let item = NSTabViewItem(viewController: page)
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
            tabs.addTabViewItem(item)
        }
        if let saved = UserDefaults.standard.string(forKey: tabKey),
           let i = SettingsTab.allCases.firstIndex(where: { $0.rawValue == saved }) {
            tabs.selectedTabViewItemIndex = i
        }
        let w = NSWindow(contentViewController: tabs)
        w.styleMask = [.titled, .closable]
        w.toolbarStyle = .preference
        w.isReleasedWhenClosed = false
        tabs.fitWindow(animate: false)
        if !w.setFrameUsingName("Settings") { w.center() }
        w.setFrameAutosaveName("Settings")
        tabs.fitWindow(animate: false)
        return w
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        if let page = tabViewItem?.viewController as? SettingsPage {
            UserDefaults.standard.set(page.tab.rawValue, forKey: Self.tabKey)
        }
        fitWindow(animate: view.window?.isVisible == true)
    }

    /// Resizes the window to the selected page in one smooth step, keeping its top edge in place.
    func fitWindow(animate: Bool) {
        guard let window, selectedTabViewItemIndex >= 0,
              let page = tabViewItems[selectedTabViewItemIndex].viewController as? SettingsPage else { return }
        let content = NSSize(width: Self.width, height: min(page.contentHeight, Self.maxHeight))
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: content))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        guard frame != window.frame else { return }
        if animate {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.allowsImplicitAnimation = true
                window.animator().setFrame(frame, display: true)
            }
        } else {
            window.setFrame(frame, display: true)
        }
    }

    private var window: NSWindow? { view.window }
}

/// Top-left anchored document view, so the page stays pinned to the top of the window.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A Settings page in a scroll view; the scroller appears only when the page is
/// taller than the window can be.
@MainActor
final class SettingsPage: NSViewController {
    let tab: SettingsTab
    private let scroll = NSScrollView()
    private let document = FlippedView()
    private var hosting: NSHostingView<SettingsView>!
    private(set) var contentHeight: CGFloat = 300
    private var pendingHeight: CGFloat?

    init(tab: SettingsTab) {
        self.tab = tab
        super.init(nibName: nil, bundle: nil)
        title = tab.title
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        hosting = NSHostingView(rootView: SettingsView(tab: tab) { [weak self] h in self?.heightChanged(h) })
        hosting.sizingOptions = []
        contentHeight = max(100, hosting.fittingSize.height)
        hosting.autoresizingMask = [.width]
        document.addSubview(hosting)
        scroll.documentView = document
        scroll.hasVerticalScroller = contentHeight > SettingsWindow.maxHeight
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.frame = NSRect(x: 0, y: 0, width: SettingsWindow.width, height: min(contentHeight, SettingsWindow.maxHeight))
        layoutDocument()
        view = scroll
    }

    private func layoutDocument() {
        let frame = NSRect(x: 0, y: 0, width: SettingsWindow.width, height: contentHeight)
        document.frame = frame
        hosting.frame = frame
        let scrolls = contentHeight > SettingsWindow.maxHeight
        scroll.hasVerticalScroller = scrolls
        if !scrolls { scroll.contentView.scroll(to: .zero) }
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// Height reports arrive in bursts while SwiftUI lays out; apply the last one once.
    private func heightChanged(_ h: CGFloat) {
        guard h > 0 else { return }
        let first = pendingHeight == nil
        pendingHeight = h
        guard first else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let h = self.pendingHeight else { return }
            self.pendingHeight = nil
            guard abs(h - self.contentHeight) > 0.5 else { return }
            self.contentHeight = h
            self.layoutDocument()
            (self.parent as? SettingsWindow)?.fitWindow(animate: self.view.window?.isVisible == true)
        }
    }
}
