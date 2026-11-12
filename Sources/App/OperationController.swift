import AppKit
import SwiftUI
import SevenZipKit

/// Observable state of a running operation, shown in the progress window.
@MainActor
final class ProgressModel: ObservableObject {
    @Published var title: String
    @Published var detail: String = ""
    @Published var percent: Int = 0
    @Published var currentFile: String = ""
    @Published var filesDone: Int?
    @Published var isPaused = false
    @Published var elapsed: TimeInterval = 0
    @Published var isIndeterminate = true

    init(title: String) { self.title = title }
}

/// Runs an engine operation with a progress window (pause / cancel) and
/// answers 7-Zip prompts (password, overwrite) with native dialogs.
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
    private static var running: Set<OperationController> = []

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
        }
    }

    /// Runs `body` while showing progress (after a short delay). Errors are rethrown.
    static func run<T>(title: String, parent: NSWindow?,
                       body: @escaping (OperationController) async throws -> T) async throws -> T {
        let c = OperationController(title: title, parent: parent)
        running.insert(c)
        defer {
            c.finish()
            running.remove(c)
        }
        c.scheduleShow()
        return try await body(c)
    }

    // MARK: Window

    private func scheduleShow() {
        started = Date()
        let item = DispatchWorkItem { [weak self] in self?.showPanel() }
        showWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let now = Date()
                let pausedNow = self.pausedAt.map { now.timeIntervalSince($0) } ?? 0
                self.model.elapsed = now.timeIntervalSince(self.started) - self.pausedTotal - pausedNow
            }
        }
    }

    @discardableResult
    func showPanel() -> NSWindow {
        if let panel { return panel }
        let view = OperationProgressView(model: model,
                                         onPause: { [weak self] in self?.togglePause() },
                                         onCancel: { [weak self] in self?.cancel() })
        let hosting = NSHostingController(rootView: view)
        let p = NSPanel(contentViewController: hosting)
        p.styleMask = [.titled, .closable, .miniaturizable]
        p.title = model.title
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.delegate = self
        p.setContentSize(NSSize(width: 480, height: 190))
        if let parent = parentWindow, parent.isVisible {
            let pf = parent.frame
            p.setFrameOrigin(NSPoint(x: pf.midX - 240, y: pf.midY - 60))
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
        panel?.delegate = nil
        panel?.close()
        panel = nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        cancel()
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

    func askPassword() async -> String? {
        let pw = await Prompts.password(message: passwordPromptMessage, window: promptWindow())
        promptClosed()
        if let pw { enteredPassword = pw }
        return pw
    }

    nonisolated func overwriteRequested(_ request: OverwriteRequest) async -> OverwriteAnswer {
        await askOverwrite(request)
    }

    func askOverwrite(_ request: OverwriteRequest) async -> OverwriteAnswer {
        let answer = await Prompts.overwrite(request, window: promptWindow())
        promptClosed()
        return answer
    }
}

/// SwiftUI content of the progress window.
struct OperationProgressView: View {
    @ObservedObject var model: ProgressModel
    var onPause: () -> Void
    var onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.title).font(.headline)
            if model.isIndeterminate {
                ProgressView().progressViewStyle(.linear)
            } else {
                ProgressView(value: Double(model.percent), total: 100)
            }
            HStack {
                Text(model.isPaused ? "Paused" : "\(model.percent)%")
                    .monospacedDigit()
                Spacer()
                Text("Elapsed: \(Self.format(model.elapsed))").monospacedDigit()
                if let n = model.filesDone { Text("Files: \(n)").monospacedDigit() }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            Text(model.currentFile.isEmpty ? " " : model.currentFile)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack {
                Spacer()
                // Fixed width (the longer title) so the button and its focus ring
                // don't change size when it toggles between Pause and Continue.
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
        .padding(20)
        .frame(width: 480)
    }

    static func format(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return String(format: "%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }
}

/// Native prompt dialogs.
@MainActor
enum Prompts {
    static func password(message: String, window: NSWindow?) async -> String? {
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
        stack.frame = NSRect(x: 0, y: 0, width: 260, height: 56)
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
