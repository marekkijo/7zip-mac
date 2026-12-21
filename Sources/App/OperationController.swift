// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI
import SevenZipKit

/// What an operation does: decides the verbs in the progress window.
enum OperationKind {
    case compressing, extracting, testing, other

    /// "Compressing" in the window title.
    var titleVerb: String {
        switch self {
        case .compressing: return String(localized: "Compressing")
        case .extracting: return String(localized: "Extracting")
        case .testing: return String(localized: "Testing")
        case .other: return ""
        }
    }

    /// "Adding" above the current file.
    var fileVerb: String {
        switch self {
        case .compressing: return String(localized: "Adding")
        case .extracting: return String(localized: "Extracting")
        case .testing: return String(localized: "Testing")
        case .other: return ""
        }
    }
}

/// Known totals of an operation (for Remaining, Speed, Processed, ratio).
struct ProgressTotals: Sendable {
    var bytes: UInt64?
    var files: Int?
    /// Packed size of the data being extracted / tested.
    var packedBytes: UInt64?
    /// Compression: the archive being written (its current size is "Compressed size").
    var outputArchive: URL?

    /// Sizes and file count of files and folders on disk.
    nonisolated static func ofFiles(_ urls: [URL], output: URL? = nil) -> ProgressTotals {
        var bytes: UInt64 = 0, files = 0
        let fm = FileManager.default
        for u in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let e = fm.enumerator(at: u, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
                while let f = e?.nextObject() as? URL {
                    let v = try? f.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    if v?.isRegularFile == true { files += 1; bytes += UInt64(v?.fileSize ?? 0) }
                }
            } else {
                files += 1
                bytes += UInt64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return ProgressTotals(bytes: bytes, files: files, outputArchive: output)
    }

    /// Totals of archive nodes (empty = whole archive).
    static func ofNodes(_ nodes: [ArchiveNode], listing: ArchiveListing?) -> ProgressTotals {
        if nodes.isEmpty, let root = listing?.root {
            return ProgressTotals(bytes: root.size, files: root.fileCount, packedBytes: root.packedSize)
        }
        return ProgressTotals(bytes: nodes.reduce(0) { $0 &+ $1.size },
                              files: nodes.reduce(0) { $0 + ($1.isDirectory ? $1.fileCount : 1) },
                              packedBytes: nodes.reduce(0) { $0 &+ $1.packedSize })
    }

    static func ofListing(_ listing: ArchiveListing?) -> ProgressTotals { ofNodes([], listing: listing) }
}

/// Observable state of a running operation, shown in the progress window.
@MainActor
final class ProgressModel: ObservableObject {
    @Published var title: String
    @Published var kind: OperationKind = .other
    @Published var path: String = ""
    @Published var percent: Int = 0
    @Published var currentFile: String = ""
    @Published var filesDone: Int?
    @Published var isPaused = false
    @Published var isBackground = false
    @Published var elapsed: TimeInterval = 0
    @Published var isIndeterminate = true
    @Published var totals = ProgressTotals()
    @Published var compressedNow: UInt64?
    /// Finished with errors: the numbered list under the bar (1 = archive path).
    @Published var errorLines: [String] = []
    @Published var errorCount = 0
    @Published var isFinished = false

    init(title: String) { self.title = title }

    /// Windows 7-Zip's title: "[Paused ]NN% [Background ]Compressing <path>".
    var windowTitle: String {
        guard kind != .other else { return title }
        var t = isPaused ? String(localized: "Paused") + " " : ""
        t += "\(isFinished ? 100 : percent)% "
        if isBackground { t += String(localized: "Background") + " " }
        return t + kind.titleVerb + " " + Self.middleTruncated(path, 60)
    }

    static func middleTruncated(_ s: String, _ max: Int) -> String {
        guard s.count > max else { return s }
        let half = (max - 1) / 2
        return String(s.prefix(half)) + "…" + String(s.suffix(max - 1 - half))
    }

    var processed: UInt64? {
        guard let total = totals.bytes, !isIndeterminate else { return nil }
        return isFinished ? total : total * UInt64(percent) / 100
    }

    var remaining: TimeInterval? {
        guard !isIndeterminate, percent > 0, percent < 100 else { return percent >= 100 ? 0 : nil }
        return elapsed * Double(100 - percent) / Double(percent)
    }

    var speed: Double? {
        guard let p = processed, elapsed > 0.5 else { return nil }
        return Double(p) / elapsed
    }

    var compressed: UInt64? {
        if let c = compressedNow { return c }
        guard let packed = totals.packedBytes, !isIndeterminate else { return nil }
        return isFinished ? packed : packed * UInt64(percent) / 100
    }

    var ratio: Int? {
        guard let c = compressed, let p = processed, p > 0 else { return nil }
        return Int((Double(c) * 100 / Double(p)).rounded())
    }
}

/// Runs an engine operation with a progress window (pause / background /
/// cancel) and answers 7-Zip prompts (password, overwrite) with native dialogs.
@MainActor
final class OperationController: NSObject, SevenZipInteraction, NSWindowDelegate {
    let model: ProgressModel
    let job: JobController
    private var panel: NSPanel?
    private weak var parentWindow: NSWindow?
    private var timer: Timer?
    private var started = Date()
    private var pausedAt: Date?
    private var pausedTotal: TimeInterval = 0
    private var showWorkItem: DispatchWorkItem?
    private var closeContinuation: CheckedContinuation<Void, Never>?
    private static var running: Set<OperationController> = []
    /// Some operation is still running (the app must not quit when its windows close).
    static var isAnyRunning: Bool { !running.isEmpty }

    /// Last password the user typed in a prompt (so callers can remember it).
    private(set) var enteredPassword: String?
    var passwordPromptMessage = String(localized: "Enter password")

    init(title: String, parent: NSWindow?) {
        self.model = ProgressModel(title: title)
        self.job = JobController()
        self.parentWindow = parent
        super.init()
        job.interaction = self
        job.onProgress = { [weak self] p in
            guard let self else { return }
            self.model.isIndeterminate = false
            self.model.percent = p.percent
            if let f = p.currentFile { self.model.currentFile = f }
            self.model.filesDone = p.filesDone
            self.updateTitle()
        }
    }

    /// Runs `body` while showing progress (after a short delay). Errors are rethrown.
    static func run<T>(title: String, parent: NSWindow?, kind: OperationKind = .other, path: String = "",
                       totals: ProgressTotals = ProgressTotals(),
                       body: @escaping (OperationController) async throws -> T) async throws -> T {
        let c = OperationController(title: title, parent: parent)
        c.model.kind = kind
        c.model.path = path
        c.model.totals = totals
        running.insert(c)
        defer {
            c.finish()
            running.remove(c)
            AppDelegate.shared?.scheduleQuitCheck()
        }
        c.scheduleShow()
        return try await body(c)
    }

    /// Sets totals once they are known (e.g. after listing the archive).
    func setTotals(_ t: ProgressTotals) { model.totals = t }

    // MARK: Window

    private func scheduleShow() {
        started = Date()
        let item = DispatchWorkItem { [weak self] in self?.showPanel() }
        showWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard !model.isFinished else { return }
        let now = Date()
        let pausedNow = pausedAt.map { now.timeIntervalSince($0) } ?? 0
        model.elapsed = now.timeIntervalSince(started) - pausedTotal - pausedNow
        if let out = model.totals.outputArchive {
            // 7-Zip writes a new archive in place, or "<name>.tmp" when updating.
            let fm = FileManager.default
            let tmp = out.path + ".tmp"
            let path = fm.fileExists(atPath: tmp) ? tmp : out.path
            model.compressedNow = (try? fm.attributesOfItem(atPath: path)[.size] as? NSNumber)?.uint64Value
        }
        updateTitle()
    }

    private func updateTitle() {
        panel?.title = model.windowTitle
        if model.isBackground {
            NSApp.dockTile.badgeLabel = "\(model.percent)%"
        }
    }

    @discardableResult
    func showPanel() -> NSWindow {
        if let panel { return panel }
        let view = OperationProgressView(model: model,
                                         onPause: { [weak self] in self?.togglePause() },
                                         onBackground: { [weak self] in self?.toggleBackground() },
                                         onCancel: { [weak self] in self?.cancelOrClose() })
        let hosting = NSHostingController(rootView: view)
        let p = NSPanel(contentViewController: hosting)
        p.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        p.title = model.windowTitle
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.delegate = self
        if let parent = parentWindow, parent.isVisible {
            let pf = parent.frame
            p.setFrameOrigin(NSPoint(x: pf.midX - 260, y: pf.midY - 120))
        } else {
            p.center()
        }
        p.makeKeyAndOrderFront(nil)
        panel = p
        return p
    }

    private func finish() {
        showWorkItem?.cancel()
        showWorkItem = nil
        timer?.invalidate()
        timer = nil
        if model.isBackground { NSApp.dockTile.badgeLabel = nil }
        panel?.delegate = nil
        panel?.close()
        panel = nil
    }

    /// Windows 7-Zip keeps the progress window open after a test with errors:
    /// "100% Testing <path>", "Errors: N", the numbered list, and a Close button.
    /// Returns when the user closes it.
    func showErrors(_ lines: [String], count: Int) async {
        timer?.invalidate()
        timer = nil
        model.isIndeterminate = false
        model.percent = 100
        model.isFinished = true
        model.errorLines = lines
        model.errorCount = count
        if model.isBackground { toggleBackground() }
        showWorkItem?.cancel()
        let p = showPanel()
        p.title = model.windowTitle
        p.setContentSize(NSSize(width: p.frame.width, height: max(p.frame.height, 460)))
        p.makeKeyAndOrderFront(nil)
        NSApp.requestUserAttention(.informationalRequest)
        await withCheckedContinuation { closeContinuation = $0 }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        cancelOrClose()
        return false
    }

    func togglePause() {
        if model.isPaused {
            job.resume()
            if let p = pausedAt { pausedTotal += Date().timeIntervalSince(p) }
            pausedAt = nil
            model.isPaused = false
        } else {
            job.pause()
            pausedAt = Date()
            model.isPaused = true
        }
        updateTitle()
    }

    /// Background: lower 7zz's priority (and show the percentage in the Dock);
    /// Foreground restores it. The window stays where it is; minimizing it is
    /// independent of the priority.
    func toggleBackground() {
        setBackground(!model.isBackground)
    }

    private func setBackground(_ on: Bool) {
        model.isBackground = on
        job.setBackground(on)
        NSApp.dockTile.badgeLabel = on ? "\(model.percent)%" : nil
        updateTitle()
    }

    func cancelOrClose() {
        if model.isFinished {
            closeContinuation?.resume()
            closeContinuation = nil
        } else {
            cancel()
        }
    }

    func cancel() {
        job.cancel()
    }

    /// Window to attach prompt sheets to.
    private func promptWindow() -> NSWindow? {
        if let panel { return panel }
        // Prompt on the archive window; don't pop up the progress panel meanwhile.
        if let parent = parentWindow, parent.isVisible {
            showWorkItem?.cancel()
            promptOpen = true
            return parent
        }
        return showPanel()
    }

    private var promptOpen = false

    private func promptClosed() {
        guard promptOpen else { return }
        promptOpen = false
        let item = DispatchWorkItem { [weak self] in self?.showPanel() }
        showWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    // MARK: SevenZipInteraction

    nonisolated func passwordRequested() async -> String? {
        await askPassword()
    }

    nonisolated func passwordRequestedForCommandLine() async -> String? {
        await askPassword(onCommandLine: true)
    }

    /// Set once the password goes to unar/lsar: the prompt then says it is visible.
    var passwordOnCommandLine = false

    func askPassword(onCommandLine: Bool = false) async -> String? {
        if onCommandLine { passwordOnCommandLine = true }
        let note = passwordOnCommandLine
            ? String(localized: "With unar the password is passed on the command line and may be visible to other processes.")
            : nil
        let pw = await Prompts.password(message: passwordPromptMessage, note: note, window: promptWindow())
        promptClosed()
        if let pw { enteredPassword = pw }
        return pw
    }

    nonisolated func overwriteRequested(_ request: OverwriteRequest) async -> OverwriteAnswer {
        await askOverwrite(request)
    }

    /// Called with every answer to the replace dialog (e.g. to reuse "… to All").
    var onOverwriteAnswer: ((OverwriteAnswer) -> Void)?

    func askOverwrite(_ request: OverwriteRequest) async -> OverwriteAnswer {
        let answer = await Prompts.overwrite(request, window: promptWindow())
        promptClosed()
        onOverwriteAnswer?(answer)
        return answer
    }
}

/// SwiftUI content of the progress window, laid out like Windows 7-Zip's.
struct OperationProgressView: View {
    @ObservedObject var model: ProgressModel
    var onPause: () -> Void
    var onBackground: () -> Void
    var onCancel: () -> Void

    private func row(_ label: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit().gridColumnAlignment(.trailing)
        }
    }

    private var fileFolder: String {
        let f = model.currentFile
        guard let slash = f.lastIndex(of: "/") else { return "" }
        return String(f[...slash])
    }

    private var fileName: String {
        let f = model.currentFile
        guard let slash = f.lastIndex(of: "/") else { return f }
        return String(f[f.index(after: slash)...])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.kind == .other {
                Text(model.title).font(.headline)
            }
            HStack(alignment: .top, spacing: 28) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    row("Elapsed time:", Self.format(model.elapsed))
                    row("Remaining time:", model.remaining.map(Self.format) ?? "")
                    row("Files:", filesText)
                    if model.isFinished && model.errorCount > 0 {
                        row("Errors:", "\(model.errorCount)")
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    row("Total size:", model.totals.bytes.map(SizeFormat.human) ?? "")
                    row("Speed:", model.speed.map { SizeFormat.human(UInt64($0)) + "/s" } ?? "")
                    row("Processed:", model.processed.map(SizeFormat.human) ?? "")
                    row("Compressed size:", model.compressed.map(SizeFormat.human) ?? "")
                    row("Compression ratio:", model.ratio.map { "\($0)%" } ?? "")
                }
            }
            .font(.callout)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.kind.fileVerb.isEmpty ? " " : model.kind.fileVerb).foregroundStyle(.secondary)
                Text(fileFolder.isEmpty ? " " : fileFolder).lineLimit(1).truncationMode(.middle)
                Text(fileName.isEmpty ? " " : fileName).lineLimit(1).truncationMode(.middle)
            }
            .font(.callout)
            if model.isIndeterminate && !model.isFinished {
                ProgressView().progressViewStyle(.linear)
            } else {
                ProgressView(value: Double(model.isFinished ? 100 : model.percent), total: 100)
            }
            if model.isFinished && !model.errorLines.isEmpty {
                List(Array(model.errorLines.enumerated()), id: \.offset) { i, line in
                    HStack(alignment: .top) {
                        Text("\(i + 1)").monospacedDigit().foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
                        Text(line).textSelection(.enabled)
                    }
                }
                .frame(minHeight: 140)
            }
            HStack {
                Spacer()
                if model.isFinished {
                    Button("Close", action: onCancel).keyboardShortcut(.defaultAction)
                } else {
                    // Fixed widths: the buttons keep their size when their titles toggle.
                    Button(action: onBackground) {
                        ZStack {
                            Text("Background").hidden()
                            Text("Foreground").hidden()
                            Text(model.isBackground ? "Foreground" : "Background")
                        }
                    }
                    Button(action: onPause) {
                        ZStack {
                            Text("Pause").hidden()
                            Text("Continue").hidden()
                            Text(model.isPaused ? "Continue" : "Pause")
                        }
                    }
                    Button("Cancel", role: .cancel, action: onCancel)
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 520, idealWidth: 520, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var filesText: String {
        switch (model.filesDone, model.totals.files) {
        case let (d?, t?): return "\(d) / \(t)"
        case let (d?, nil): return "\(d)"
        case let (nil, t?): return model.isFinished ? "\(t) / \(t)" : "0 / \(t)"
        default: return ""
        }
    }

    static func format(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return String(format: "%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }
}

/// Native prompt dialogs.
@MainActor
enum Prompts {
    #if DEBUG
    /// Self-test answers for password prompts (first one used first) and confirmations.
    static var debugPasswords: [String]?
    static var debugConfirm = false
    #endif

    static func password(message: String, note: String? = nil, window: NSWindow?) async -> String? {
        #if DEBUG
        if var answers = debugPasswords {
            let answer = answers.isEmpty ? nil : answers.removeFirst()
            debugPasswords = answers
            FileHandle.standardError.write(Data("SELFTEST prompt \"\(message)\" -> \(answer ?? "cancel")\n".utf8))
            return answer
        }
        #endif
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = String(localized: "The archive is encrypted.")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        let secure = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        let plain = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        plain.isHidden = true
        let show = NSButton(checkboxWithTitle: String(localized: "Show password"), target: nil, action: nil)
        let toggler = PasswordToggle(secure: secure, plain: plain)
        show.target = toggler
        show.action = #selector(PasswordToggle.toggle(_:))
        stack.addArrangedSubview(secure)
        stack.addArrangedSubview(plain)
        stack.addArrangedSubview(show)
        var height: CGFloat = 56
        if let note {
            let label = NSTextField(wrappingLabelWithString: note)
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
            label.preferredMaxLayoutWidth = 260
            label.widthAnchor.constraint(equalToConstant: 260).isActive = true
            stack.addArrangedSubview(label)
            height += label.fittingSize.height + stack.spacing
        }
        stack.frame = NSRect(x: 0, y: 0, width: 260, height: height)
        secure.widthAnchor.constraint(equalToConstant: 260).isActive = true
        plain.widthAnchor.constraint(equalToConstant: 260).isActive = true
        alert.accessoryView = stack
        alert.window.initialFirstResponder = secure
        let response = await present(alert, window: window)
        _ = toggler
        guard response == .alertFirstButtonReturn else { return nil }
        return plain.isHidden ? secure.stringValue : plain.stringValue
    }

    static func overwrite(_ r: OverwriteRequest, window: NSWindow?) async -> OverwriteAnswer {
        let alert = NSAlert()
        alert.messageText = String(localized: "Confirm File Replace")
        func describe(_ path: String, bytes: UInt64?, rawSize: String?, date: Date?, rawDate: String?) -> String {
            var lines = [path]
            if let bytes {
                lines.append(Self.sizeDescription(bytes))
            } else if let rawSize {
                lines.append(rawSize)
            }
            if let date {
                lines.append(String(localized: "Modified: \(Self.dateFormatter.string(from: date))"))
            } else if let rawDate {
                lines.append(String(localized: "Modified: \(rawDate)"))
            }
            return lines.joined(separator: "\n")
        }
        let existing = describe(r.existingPath, bytes: r.existingBytes, rawSize: r.existingSize,
                                date: r.existingDate, rawDate: r.existingModified)
        let new = describe(r.newPath, bytes: r.newBytes, rawSize: r.newSize, date: r.newDate, rawDate: r.newModified)
        let info = String(localized: "The destination folder already contains a file with this name.\n\nWould you like to replace the existing file\n\(existing)\n\nwith this one?\n\(new)")
        alert.informativeText = info
        let answers: [(String, OverwriteAnswer)] = [
            (String(localized: "Yes"), .yes), (String(localized: "Yes to All"), .yesToAll), (String(localized: "No"), .no),
            (String(localized: "No to All"), .skipAll), (String(localized: "Auto Rename"), .autoRenameAll),
            (String(localized: "Cancel"), .cancel),
        ]
        for (title, _) in answers { alert.addButton(withTitle: title) }
        let response = await present(alert, window: window)
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard index >= 0 && index < answers.count else { return .cancel }
        return answers[index].1
    }

    /// Localized medium date + short time in the user's time zone.
    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.timeZone = .current
        return f
    }()

    /// "1.2 MB (1,234,567 bytes)", or "512 bytes".
    static func sizeDescription(_ bytes: UInt64) -> String {
        let n = NumberFormatter.localizedString(from: NSNumber(value: bytes), number: .decimal)
        if bytes < 1024 { return bytes == 1 ? String(localized: "1 byte") : String(localized: "\(n) bytes") }
        let human = ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
        return String(localized: "\(human) (\(n) bytes)")
    }

    static func present(_ alert: NSAlert, window: NSWindow?) async -> NSApplication.ModalResponse {
        if let window, window.isVisible, window.attachedSheet == nil {
            return await withCheckedContinuation { cont in
                alert.beginSheetModal(for: window) { cont.resume(returning: $0) }
            }
        }
        return alert.runModal()
    }

    static func showError(_ error: Error, title: String = String(localized: "Error"), window: NSWindow?) {
        if let e = error as? SevenZipError, e == .cancelled { return }
        if let e = error as? SevenZipError, e == .rarToolMissing {
            RarHelp.showMissingAlert(for: nil, window: window)
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        if let window, window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    static func confirm(_ message: String, info: String = "", ok: String = String(localized: "OK"), destructive: Bool = false,
                        window: NSWindow?) async -> Bool {
        #if DEBUG
        if debugConfirm { return true }
        #endif
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        let b = alert.addButton(withTitle: ok)
        if destructive { b.hasDestructiveAction = true }
        alert.addButton(withTitle: String(localized: "Cancel"))
        return await present(alert, window: window) == .alertFirstButtonReturn
    }

    static func text(_ message: String, initial: String, ok: String = String(localized: "OK"), window: NSWindow?) async -> String? {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: ok)
        alert.addButton(withTitle: String(localized: "Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = initial
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard await present(alert, window: window) == .alertFirstButtonReturn else { return nil }
        let v = field.stringValue.trimmingCharacters(in: .whitespaces)
        return v.isEmpty ? nil : v
    }
}

final class PasswordToggle: NSObject {
    let secure: NSSecureTextField
    let plain: NSTextField
    init(secure: NSSecureTextField, plain: NSTextField) {
        self.secure = secure
        self.plain = plain
    }
    @objc func toggle(_ sender: NSButton) {
        if sender.state == .on {
            plain.stringValue = secure.stringValue
            secure.isHidden = true
            plain.isHidden = false
        } else {
            secure.stringValue = plain.stringValue
            plain.isHidden = true
            secure.isHidden = false
        }
    }
}

/// Windows 7-Zip's "Testing" dialog after a test without errors.
enum TestResultWindow {
    @MainActor static func show(_ results: [ArchiveTestResult], parent: NSWindow?) {
        func sum<T: AdditiveArithmetic>(_ f: (ArchiveTestResult) -> T?) -> T? {
            let values = results.compactMap(f)
            return values.isEmpty ? nil : values.reduce(.zero, +)
        }
        var rows: [(LocalizedStringKey, String)] = [("Archives:", "\(results.count)")]
        if let p = sum(\.packedSize) { rows.append(("Packed Size:", ByteText.describe(p))) }
        if let f = sum(\.folders) { rows.append(("Folders:", "\(f)")) }
        if let f = sum(\.files) { rows.append(("Files:", "\(f)")) }
        if let s = sum(\.size) { rows.append(("Size:", ByteText.describe(s))) }
        var w: NSWindow!
        let view = VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                    GridRow {
                        Text(r.0).foregroundStyle(.secondary)
                        Text(r.1).monospacedDigit().textSelection(.enabled)
                    }
                }
            }
            Text("There are no errors").font(.headline)
            HStack {
                Spacer()
                Button("OK") { w.close() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 320)
        w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = String(localized: "Testing")
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        if let parent, parent.isVisible {
            w.setFrameOrigin(NSPoint(x: parent.frame.midX - 160, y: parent.frame.midY - 80))
        } else {
            w.center()
        }
        w.makeKeyAndOrderFront(nil)
        QuickActions.retain(w)
    }

    /// Lines for the error list: each failing archive's path, then its messages.
    static func errorLines(_ results: [ArchiveTestResult]) -> (lines: [String], count: Int) {
        var lines: [String] = [], count = 0
        for r in results where !r.isOK {
            lines.append(r.archivePath)
            lines += r.errors + r.warnings
            count += max(1, r.errors.count)
        }
        return (lines, count)
    }
}
