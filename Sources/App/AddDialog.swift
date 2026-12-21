// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import AppKit
import SevenZipKit

/// "Add to Archive" dialog with 7-Zip's options.
struct AddDialog: View {
    let files: [URL]
    var onCancel: () -> Void
    var onOK: (URL, AddOptions) -> Void

    @State private var archivePath = ""
    @State private var format: ArchiveFormat = AppSettings.defaultFormatForAdd
    @State private var level = 5
    @State private var method: CompressionMethod?
    @State private var dictionary: UInt64?
    @State private var wordSize: Int?
    @State private var solid: SolidBlock?
    @State private var threads: Int?
    @State private var volumes = ""
    @State private var parameters = ""
    @State private var updateMode: UpdateMode = .addAndReplace
    @State private var pathMode: AddPathMode = .relative
    @State private var password = ""
    @State private var password2 = ""
    @State private var showPassword = false
    @State private var encryptionMethod: EncryptionMethod = .aes256
    @State private var encryptNames = false
    @State private var deleteAfter = false
    @State private var storeSymlinks = false
    @State private var storeHardLinks = false
    @State private var setArchiveTime = false
    @State private var suppressReset = false

    static let levels: [(Int, String)] = [(0, "Store"), (1, "Fastest"), (3, "Fast"), (5, "Normal"), (7, "Maximum"), (9, "Ultra")]
    static let volumePresets = ["10M", "100M", "1000M", "650M - CD", "700M - CD", "4092M - FAT", "4480M - DVD",
                                "8128M - DVD DL", "23040M - BD"]
    static let cores = ProcessInfo.processInfo.activeProcessorCount

    private var options: AddOptions { options(for: format) }

    /// The dialog's current values as options of format `f`.
    private func options(for f: ArchiveFormat) -> AddOptions {
        let format = f
        var o = AddOptions(format: format)
        o.level = level
        o.method = format.methods.isEmpty ? nil : method
        o.dictionarySize = dictionary
        o.wordSize = wordSize
        o.solidBlock = format.supportsSolid ? solid : nil
        o.threads = threads
        o.volumeSize = volumes.split(separator: " ").first.flatMap { SizeFormat.parse(String($0)) }
        o.updateMode = updateMode
        o.pathMode = pathMode
        o.password = format.supportsEncryption && !password.isEmpty ? password : nil
        o.encryptionMethod = encryptionMethod
        o.encryptFileNames = format.supportsHeaderEncryption && encryptNames
        o.deleteAfterCompression = deleteAfter
        o.storeSymlinksAsLinks = storeSymlinks
        o.storeHardLinks = format.supportsHardLinks && storeHardLinks
        o.setArchiveTimeToLatest = setArchiveTime
        o.extraParameters = parameters
        return o
    }

    private var singleFileProblem: Bool {
        guard format.isSingleFile else { return false }
        if files.count != 1 { return true }
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: files[0].path, isDirectory: &isDir)
        return isDir.boolValue
    }

    private var passwordMismatch: Bool { !showPassword && password != password2 }
    private var passwordProblem: ZipPasswordProblem? { options.zipPasswordProblem }
    /// Something typed in "Split to volumes" that is not a size (presets: "650M - CD").
    private var volumeProblem: Bool {
        guard let first = volumes.split(separator: " ").first else { return false }
        return SizeFormat.parse(String(first)) == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add to Archive").font(.title2)
            VStack(alignment: .leading, spacing: 4) {
                Text("Archive:")
                HStack {
                    TextField("Archive path", text: $archivePath).textFieldStyle(.roundedBorder)
                    Button("…") { browse() }
                }
                // In an overlay: a long path is truncated instead of widening the window.
                Color.clear.frame(height: 14).overlay(alignment: .leading) {
                    Text(files.count == 1 ? files[0].path : "\(files.count) items from \(files[0].deletingLastPathComponent().path)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }

            HStack(alignment: .top, spacing: 24) {
                leftColumn
                rightColumn
            }

            if singleFileProblem {
                Label("\(format.rawValue) can compress only one file. Use 7z, zip or tar for several files or folders.",
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    AppSettings.saveAddOptions(options)
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
                Button("OK") { submit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(archivePath.isEmpty || singleFileProblem || passwordMismatch || passwordProblem != nil || volumeProblem)
            }
        }
        .padding(20)
        .frame(minWidth: 780, alignment: .leading)
        .fixedSize()
        .onAppear {
            loadRemembered(for: format)
            archivePath = defaultArchivePath(for: format)
        }
        .onChange(of: format) { oldFormat, newFormat in
            // Each format keeps its own settings: remember the one being left.
            AppSettings.saveAddOptions(options(for: oldFormat))
            loadRemembered(for: newFormat)
            archivePath = Self.renamed(archivePath, from: oldFormat, to: newFormat,
                                       proposed: defaultArchivePath(for: oldFormat), newProposed: defaultArchivePath(for: newFormat))
        }
        .onChange(of: level) { _, _ in resetTuning() }
        .onChange(of: method) { _, _ in resetTuning() }

    }

    // MARK: Columns

    private var leftColumn: some View {
        Form {
            Picker("Archive format:", selection: $format) {
                ForEach(ArchiveFormat.allCases) { Text($0.title).tag($0) }
            }
            Picker("Compression level:", selection: $level) {
                ForEach(Self.levels, id: \.0) { Text($0.1).tag($0.0) }
            }
            .disabled(!format.supportsLevel)
            Picker("Compression method:", selection: $method) {
                if format.methods.isEmpty { Text("—").tag(CompressionMethod?.none) }
                ForEach(format.methods) { Text($0.rawValue).tag(CompressionMethod?.some($0)) }
            }
            .disabled(format.methods.count <= 1 || level == 0)
            Picker("Dictionary size:", selection: $dictionary) {
                Text(defaultLabel(method?.defaultDictionary(level: level).map(SizeFormat.human))).tag(UInt64?.none)
                ForEach(method?.dictionarySizes ?? [], id: \.self) { Text(SizeFormat.human($0)).tag(UInt64?.some($0)) }
            }
            .disabled(!(method?.hasDictionary ?? false) || level == 0 || format == .gzip)
            Picker("Word size:", selection: $wordSize) {
                Text(defaultLabel(method?.defaultWordSize(level: level).map { "\($0)" })).tag(Int?.none)
                ForEach(method?.wordSizes ?? [], id: \.self) { Text("\($0)").tag(Int?.some($0)) }
            }
            .disabled(!(method?.hasWordSize ?? false) || level == 0 || format == .bzip2)
            Picker("Solid block size:", selection: $solid) {
                Text("Default").tag(SolidBlock?.none)
                Text("Non-solid").tag(SolidBlock?.some(.off))
                ForEach(solidSizes, id: \.self) { Text(SizeFormat.human($0)).tag(SolidBlock?.some(.bytes($0))) }
                Text("Solid").tag(SolidBlock?.some(.solid))
                Text("Per file extension").tag(SolidBlock?.some(.perExtension))
            }
            .disabled(!format.supportsSolid)
            Picker("CPU threads:", selection: $threads) {
                Text("Auto (\(Self.cores))").tag(Int?.none)
                ForEach(1...(Self.cores * 2), id: \.self) { Text("\($0)").tag(Int?.some($0)) }
            }
            .disabled(!format.supportsThreads)
            LabeledContent("Memory for compressing:") { Text(memory.0).foregroundStyle(.secondary) }
            LabeledContent("Memory for decompressing:") { Text(memory.1).foregroundStyle(.secondary) }
            LabeledContent("Split to volumes, bytes:") {
                HStack(spacing: 4) {
                    TextField("e.g. 100M", text: $volumes).textFieldStyle(.roundedBorder)
                    Menu {
                        ForEach(Self.volumePresets, id: \.self) { p in Button(p) { volumes = p } }
                    } label: { Image(systemName: "chevron.down") }
                        .menuStyle(.borderlessButton)
                        .frame(width: 24)
                }
                if volumeProblem {
                    Text("Incorrect volume size.").font(.caption).foregroundStyle(.red)
                }
            }
            LabeledContent("Parameters:") {
                TextField("e.g. f=off", text: $parameters).textFieldStyle(.roundedBorder)
            }
        }
        .formStyle(.columns)
        .frame(minWidth: 400)
    }

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Label above the control: long translations never squeeze the pickers.
            VStack(alignment: .leading, spacing: 4) {
                Text("Update mode:")
                Picker("Update mode:", selection: $updateMode) {
                    ForEach(UpdateMode.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Path mode:")
                Picker("Path mode:", selection: $pathMode) {
                    ForEach(AddPathMode.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }

            GroupBox("Options") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Create SFX archive", isOn: .constant(false))
                        .disabled(true)
                        .help("Self-extracting archives cannot be created on macOS.")
                    Toggle("Store symbolic links as links", isOn: $storeSymlinks)
                    Toggle("Store hard links", isOn: $storeHardLinks)
                        .disabled(!format.supportsHardLinks)
                    Toggle("Set archive time to latest file time", isOn: $setArchiveTime)
                    Toggle("Delete files after compression", isOn: $deleteAfter)
                        .help(AppSettings.deleteAfterCompressionMode == .trash
                              ? String(localized: "The files are moved to the Trash after compression (Settings › Advanced).")
                              : String(localized: "The files are deleted permanently after compression (Settings › Advanced)."))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            GroupBox("Encryption") {
                VStack(alignment: .leading, spacing: 6) {
                    Group {
                        if showPassword {
                            TextField("Enter password", text: $password).textFieldStyle(.roundedBorder)
                        } else {
                            SecureField("Enter password", text: $password).textFieldStyle(.roundedBorder)
                            SecureField("Reenter password", text: $password2).textFieldStyle(.roundedBorder)
                        }
                    }
                    Toggle("Show password", isOn: $showPassword)
                    if passwordMismatch && !password2.isEmpty {
                        Text("Passwords do not match.").font(.caption).foregroundStyle(.red)
                    }
                    if format.supportsEncryption, let problem = passwordProblem {
                        Text(problem.message).font(.caption).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Picker("Encryption method:", selection: $encryptionMethod) {
                        ForEach(format.encryptionMethods) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Encrypt file names", isOn: $encryptNames)
                        .disabled(!format.supportsHeaderEncryption || password.isEmpty)
                }
                .disabled(!format.supportsEncryption)
                .padding(4)
            }
        }
        .frame(minWidth: 320)
    }

    // MARK: Helpers

    private var solidSizes: [UInt64] {
        let m: UInt64 = 1 << 20, g: UInt64 = 1 << 30
        return [1 * m, 2 * m, 4 * m, 8 * m, 16 * m, 32 * m, 64 * m, 128 * m, 256 * m, 512 * m,
                1 * g, 2 * g, 4 * g, 8 * g, 16 * g, 32 * g, 64 * g]
    }

    private var memory: (String, String) {
        guard let e = options.memoryEstimate() else { return ("—", "—") }
        return (SizeFormat.human(e.compress), SizeFormat.human(e.decompress))
    }

    private func defaultLabel(_ value: String?) -> String {
        value.map { "Default (\($0))" } ?? "Default"
    }

    private func resetTuning() {
        guard !suppressReset else { return }
        dictionary = nil
        wordSize = nil
    }

    private func loadRemembered(for f: ArchiveFormat) {
        suppressReset = true
        DispatchQueue.main.async { suppressReset = false }
        let o = AppSettings.lastAddOptions(for: f)
        level = o.level
        method = f.methods.contains(where: { $0 == o.method }) ? o.method : f.defaultMethod
        dictionary = o.dictionarySize
        wordSize = o.wordSize
        solid = o.solidBlock
        threads = o.threads
        volumes = o.volumeSize.map { SizeFormat.switchValue($0).uppercased() } ?? ""
        updateMode = o.updateMode
        pathMode = o.pathMode
        encryptionMethod = f.encryptionMethods.contains(o.encryptionMethod) ? o.encryptionMethod : (f.encryptionMethods.first ?? .aes256)
        encryptNames = o.encryptFileNames
        storeSymlinks = o.storeSymlinksAsLinks
        storeHardLinks = o.storeHardLinks
        setArchiveTime = o.setArchiveTimeToLatest
        parameters = o.extraParameters
        deleteAfter = false
    }

    private func defaultArchivePath(for f: ArchiveFormat) -> String {
        guard let first = files.first else { return "" }
        let parent = first.deletingLastPathComponent()
        return parent.appendingPathComponent(Self.defaultArchiveName(for: files, format: f)).path
    }

    /// "photos.7z" for a file or folder (several items: the parent folder's name).
    /// Single-file formats (gzip, bzip2, xz, zstd, lzma…) keep the full name and add
    /// their extension: "notes.txt" -> "notes.txt.gz", "foo.tar" -> "foo.tar.gz".
    static func defaultArchiveName(for files: [URL], format f: ArchiveFormat) -> String {
        guard let first = files.first else { return "Archive." + f.fileExtension }
        let base: String
        if files.count == 1 {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir)
            base = isDir.boolValue || f.isSingleFile ? first.lastPathComponent : first.deletingPathExtension().lastPathComponent
        } else {
            let parent = first.deletingLastPathComponent().lastPathComponent
            base = parent.isEmpty || parent == "/" ? "Archive" : parent
        }
        return base + "." + f.fileExtension
    }

    /// Archive path after the format changed: the proposed name follows the format
    /// ("notes.7z" -> "notes.txt.gz"); a name the user typed only gets its last
    /// extension replaced ("backup.tar.gz" -> "backup.tar.xz").
    static func renamed(_ path: String, from old: ArchiveFormat, to new: ArchiveFormat,
                        proposed: String, newProposed: String) -> String {
        guard !path.isEmpty else { return newProposed }
        if path == proposed { return newProposed }
        let url = URL(fileURLWithPath: path)
        let known = Set(ArchiveFormat.allCases.map(\.fileExtension))
        let ext = url.pathExtension.lowercased()
        let stem = ext == old.fileExtension || known.contains(ext) ? url.deletingPathExtension() : url
        return stem.path + "." + new.fileExtension
    }

    private func browse() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = URL(fileURLWithPath: archivePath).lastPathComponent
        panel.directoryURL = URL(fileURLWithPath: archivePath).deletingLastPathComponent()
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { archivePath = url.path }
    }

    private func submit() {
        // Moving to the Trash needs no confirmation; permanent deletion asks unless
        // turned off in Settings › Advanced.
        if deleteAfter && AppSettings.deleteAfterCompressionMode == .permanent && AppSettings.warnBeforePermanentDelete {
            if confirmPermanentDelete() { finish() }
        } else {
            finish()
        }
    }

    /// Warning before compression starts; "Don't ask again" turns off
    /// Settings › Advanced › Warn before deleting.
    private func confirmPermanentDelete() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Delete files permanently after compression?")
        alert.informativeText = String(localized: "The original files will be deleted permanently (not moved to the Trash) after they have been added to the archive. This cannot be undone.")
        let ok = alert.addButton(withTitle: String(localized: "Delete Permanently"))
        ok.hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = String(localized: "Don't ask again")
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return false }
        if alert.suppressionButton?.state == .on { AppSettings.warnBeforePermanentDelete = false }
        return true
    }

    private func finish() {
        let o = options
        AppSettings.saveAddOptions(o)
        let base = files.first?.deletingLastPathComponent() ?? FileManager.default.homeDirectoryForCurrentUser
        onOK(AppSettings.resolvedPath(archivePath, relativeTo: base), o)
    }
}
