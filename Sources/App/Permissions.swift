// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import FinderSync
import UniformTypeIdentifiers

/// Names of System Settings panes in the language of macOS itself (not the
/// app's UI language, which can be overridden per app): instructions must match
/// what the user sees in System Settings.
enum SystemPaneNames {
    struct Names {
        var systemSettings: String
        var general: String
        var loginItemsAndExtensions: String
        var extensions: String
        var privacyAndSecurity: String
        var filesAndFolders: String
        var automation: String
    }

    static let english = Names(systemSettings: "System Settings", general: "General",
                               loginItemsAndExtensions: "Login Items & Extensions", extensions: "Extensions",
                               privacyAndSecurity: "Privacy & Security", filesAndFolders: "Files & Folders",
                               automation: "Automation")
    static let polish = Names(systemSettings: "Ustawienia systemowe", general: "Ogólne",
                              loginItemsAndExtensions: "Rzeczy i rozszerzenia otwierane podczas logowania",
                              extensions: "Rozszerzenia",
                              privacyAndSecurity: "Prywatność i ochrona", filesAndFolders: "Pliki i foldery",
                              automation: "Automatyzacja")

    /// The macOS language: read from the global domain, because a per-app
    /// language choice (Settings › Language) only changes the app's own domain.
    static var systemLanguage: String {
        let value = CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication,
                                           kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let first = (value as? [String])?.first ?? Locale.preferredLanguages.first ?? "en"
        return String(first.prefix(2))
    }

    static var current: Names {
        switch systemLanguage {
        case "pl": return polish
        default: return english
        }
    }

    static func path(_ parts: String...) -> String { parts.joined(separator: " › ") }
}

/// State of the system settings the app relies on.
@MainActor
final class PermissionsModel: ObservableObject {
    @Published var extensionEnabled = FIFinderSyncController.isExtensionEnabled
    @Published var defaultTypes: [(type: String, name: String, isDefault: Bool)] = []
    @Published var settingDefault = false
    @Published var lastError: String?

    /// Content types declared in Info.plist (CFBundleDocumentTypes).
    static var declaredTypes: [(type: String, name: String)] {
        let docs = Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? []
        return docs.compactMap { d in
            // Rank None ("Any file"): only for Open as archive, never offered as default.
            guard d["LSHandlerRank"] as? String != "None",
                  let t = (d["LSItemContentTypes"] as? [String])?.first else { return nil }
            return (t, d["CFBundleTypeName"] as? String ?? t)
        }
    }

    /// Checksum files (.sha256 …) are listed apart from the archive formats.
    @Published var checksumTypes: [(type: String, name: String, isDefault: Bool)] = []

    static func isChecksumType(_ uti: String) -> Bool { uti.hasPrefix("com.marekkijo.sevenzipmanager.checksum-") }

    var defaultCount: Int { defaultTypes.filter(\.isDefault).count }
    var isDefaultForAll: Bool { !defaultTypes.isEmpty && defaultCount == defaultTypes.count }
    var checksumDefaultCount: Int { checksumTypes.filter(\.isDefault).count }
    var isDefaultForAllChecksums: Bool { !checksumTypes.isEmpty && checksumDefaultCount == checksumTypes.count }

    func refresh() {
        extensionEnabled = FIFinderSyncController.isExtensionEnabled
        let me = Bundle.main.bundleURL.standardizedFileURL
        let all = Self.declaredTypes.map { t in
            let handler = UTType(t.type).flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
            let mine = handler?.standardizedFileURL == me
                || handler.flatMap { Bundle(url: $0)?.bundleIdentifier } == Bundle.main.bundleIdentifier
            return (type: t.type, name: t.name, isDefault: mine)
        }
        defaultTypes = all.filter { !Self.isChecksumType($0.type) }
        checksumTypes = all.filter { Self.isChecksumType($0.type) }
    }

    func openExtensionSettings() {
        FIFinderSyncController.showExtensionManagementInterface()
    }

    /// Asks macOS to make this app the default for the given types; macOS shows
    /// its own confirmation. Stops at the first refusal.
    func setDefault(for types: [String]) {
        settingDefault = true
        lastError = nil
        Task {
            for t in types {
                guard let ut = UTType(t) else { continue }
                do {
                    try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: ut)
                } catch {
                    lastError = error.localizedDescription
                    break
                }
            }
            settingDefault = false
            refresh()
        }
    }

    static func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Status of every system setting the app needs, with a button to the exact
/// System Settings pane and instructions (used in Settings and on first run).
struct PermissionsView: View {
    @StateObject private var model = PermissionsModel()
    @State private var showTypes = false
    private let names = SystemPaneNames.current

    var body: some View {
        Group {
            Section {
                row(ok: model.extensionEnabled,
                    title: "Finder context menu",
                    status: model.extensionEnabled ? "Enabled" : "Not enabled") {
                    Button("Open System Settings…") { model.openExtensionSettings() }
                }
                if !model.extensionEnabled {
                    instructions("In \(SystemPaneNames.path(names.systemSettings, names.general, names.loginItemsAndExtensions)), under “\(names.extensions)”, click the ⓘ button next to Finder (or “File Providers / Finder”) and turn on “7-Zip Finder Menu”.")
                }
            } header: { Text("Finder extension") }

            Section {
                row(ok: model.isDefaultForAll,
                    title: "Open archives with 7-Zip",
                    status: model.defaultTypes.isEmpty ? "" : "Default for \(model.defaultCount) of \(model.defaultTypes.count) formats") {
                    Button("Set as Default…") {
                        model.setDefault(for: model.defaultTypes.filter { !$0.isDefault }.map(\.type))
                    }
                    .disabled(model.settingDefault || model.isDefaultForAll)
                }
                instructions("macOS asks you to confirm each format. You can also do it in Finder: select an archive, choose File › Get Info, pick 7-Zip under “Open with” and click “Change All…”.")
                if let e = model.lastError {
                    Text(e).font(.caption).foregroundStyle(.red)
                }
                DisclosureGroup("Formats", isExpanded: $showTypes) {
                    ForEach(model.defaultTypes, id: \.type) { t in
                        HStack {
                            Image(systemName: t.isDefault ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(t.isDefault ? .green : .secondary)
                            Text(t.name)
                            Spacer()
                            if !t.isDefault {
                                Button("Make Default") { model.setDefault(for: [t.type]) }
                                    .controlSize(.small)
                                    .disabled(model.settingDefault)
                            }
                        }
                    }
                }
                Text("Checksum files").padding(.top, 4)
                // One row per extension: each one is associated on its own.
                ForEach(model.checksumTypes, id: \.type) { t in
                    HStack {
                        Image(systemName: t.isDefault ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(t.isDefault ? .green : .secondary)
                        Text(verbatim: "." + (UTType(t.type)?.preferredFilenameExtension ?? t.name))
                        Spacer()
                        if t.isDefault {
                            Text("Default").foregroundStyle(.secondary)
                        } else {
                            Button("Set as Default…") { model.setDefault(for: [t.type]) }
                                .disabled(model.settingDefault)
                        }
                    }
                }
                instructions("Double-clicking a .sha256, .sha1, .sha512 or .md5 file checks the files it lists and shows the result; nothing is extracted.")
            } header: { Text("Default app") }

            Section {
                RarSupportRows()
            } header: { Text("Formats") }

            Section {
                row(ok: nil, title: "Files and folders",
                    status: "Asked when needed") {
                    Button("Open System Settings…") { PermissionsModel.openPrivacyPane("Privacy_FilesAndFolders") }
                }
                instructions("When you use the Finder menu on files in Desktop, Documents, Downloads or on external drives, macOS asks once whether 7-Zip may access them. Click Allow. To change it later: \(SystemPaneNames.path(names.systemSettings, names.privacyAndSecurity, names.filesAndFolders)) › 7-Zip.")
                row(ok: true, title: "Mail (Compress and email)", status: "No permission needed") { EmptyView() }
                instructions("A new message is created through the macOS Share service, so no \(names.automation) permission is required. Full Disk Access and notifications are not used.")
            } header: { Text("Privacy") }
        }
        .onAppear { model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refresh()
        }
    }

    private func row<B: View>(ok: Bool?, title: LocalizedStringKey, status: LocalizedStringKey,
                              @ViewBuilder button: () -> B) -> some View {
        HStack {
            Image(systemName: ok == true ? "checkmark.circle.fill" : (ok == false ? "exclamationmark.circle.fill" : "info.circle"))
                .foregroundStyle(ok == true ? .green : (ok == false ? .orange : .secondary))
            Text(title)
            Spacer()
            Text(status).foregroundStyle(.secondary)
            button()
        }
    }

    private func instructions(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// First-run window offering the permissions and settings above.
struct OnboardingView: View {
    var onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to 7-Zip").font(.title2).bold()
                    Text("A few macOS settings let 7-Zip open archives from Finder and add its Finder menu. You can change them any time in Settings › Permissions.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
            Form { PermissionsView() }
                .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Done") { onDone() }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 600, height: 640)
    }
}

/// Per-app UI language (like 7-Zip's Tools › Options › Language).
enum AppLanguage {
    /// Languages the app has translations for, by code ("en", "pl", …).
    static var available: [String] {
        let codes = Bundle.main.localizations.filter { $0 != "Base" }
        let base = Bundle.main.developmentLocalization ?? "en"
        return ([base] + codes.filter { $0 != base }.sorted { displayName($0) < displayName($1) })
    }

    static func displayName(_ code: String) -> String {
        let native = Locale(identifier: code).localizedString(forIdentifier: code) ?? code
        let local = Locale.current.localizedString(forIdentifier: code) ?? code
        return native.localizedCaseInsensitiveCompare(local) == .orderedSame
            ? native.prefix(1).capitalized + native.dropFirst()
            : "\(native.prefix(1).capitalized + native.dropFirst()) — \(local)"
    }

    /// Picker tag of "System default".
    static let systemTag = "system"

    /// The Language picker's value: the override if the app has that
    /// translation (pl-PL → pl), else "System default".
    static var pickerValue: String {
        guard let o = override else { return systemTag }
        if available.contains(o) { return o }
        return available.first { o.hasPrefix($0 + "-") || o.hasPrefix($0 + "_") } ?? systemTag
    }

    /// nil = follow the system.
    static var override: String? {
        get {
            // Only the app's own domain: UserDefaults.standard and
            // CFPreferencesCopyAppValue fall back to the global AppleLanguages
            // (e.g. "en-US"), which is the system language, not an override.
            let domain = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }
            return (domain?["AppleLanguages"] as? [String])?.first
        }
        set {
            if let newValue {
                UserDefaults.standard.set([newValue], forKey: "AppleLanguages")
            } else {
                UserDefaults.standard.removeObject(forKey: "AppleLanguages")
            }
            syncFinderMenuLanguage()
        }
    }

    /// The Finder extension reads this key (its own language is Finder's, i.e. the system's).
    static func syncFinderMenuLanguage() {
        let value = override ?? ""
        if UserDefaults.standard.string(forKey: MenuLanguage.key) != value {
            UserDefaults.standard.set(value, forKey: MenuLanguage.key)
        }
    }

    /// Starts a new instance of the app and quits this one.
    @MainActor static func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        let url = Bundle.main.bundleURL
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }
    }
}
