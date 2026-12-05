// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Runs one 7zz invocation in the background, streaming stdout/stderr,
/// parsing -bsp1 progress and answering interactive prompts via stdin.
final class ProcessRunner: @unchecked Sendable {
    let executable: URL
    let arguments: [String]
    let currentDirectory: URL?
    weak var job: JobController?

    var startSuspended = false
    /// Run at background (Darwin BG) priority.
    var background = false
    /// Exit code 2 (data errors) is returned as a result instead of thrown
    /// (wrong password, cancel and missing password still throw).
    var acceptsDataErrors = false
    /// Called on the runner's queue with every complete stdout line (tools without -bsp1 progress).
    var onLine: ((String) -> Void)?
    /// Known password: the answer to 7zz's "Enter password" prompts, so it is
    /// never on the command line (visible in ps). Asked prompts after it go to
    /// the job's interaction.
    var password: String?

    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let queue = DispatchQueue(label: "SevenZipKit.ProcessRunner")

    // Accessed on `queue` only.
    private var pendingOut = Data()
    private var pendingErr = Data()
    private var outText = ""
    private var errText = ""
    private var cleanLines: [String] = []
    private var currentLine = ""
    private var awaitingAnswer = false
    private var sawPasswordPrompt = false
    private var lastProgress: JobProgress?
    private var terminatedByUs = false
    private var stdinClosed = false
    private var knownPasswordAnswers = 0
    private static let ignoreSIGPIPE: Void = { signal(SIGPIPE, SIG_IGN) }()

    private static let overwritePromptMarker = "? (Y)es / (N)o / (A)lways / (S)kip all / A(u)to rename all / (Q)uit?"

    init(executable: URL, arguments: [String], currentDirectory: URL?, job: JobController?) {
        self.executable = executable
        self.arguments = arguments
        self.currentDirectory = currentDirectory
        self.job = job
    }

    // MARK: Control

    func terminate() {
        queue.async { self.terminateOnQueue() }
    }

    /// 7zz only checks its break flag between work units and ignores SIGTERM
    /// while blocked on a prompt, so close stdin and escalate to SIGKILL.
    private func terminateOnQueue() {
        terminatedByUs = true
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        kill(pid, SIGCONT)
        process.terminate()
        closeStdin()
        queue.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.process.isRunning, self.process.processIdentifier == pid else { return }
            kill(pid, SIGKILL)
        }
    }

    /// Background (low CPU / I/O priority) or normal priority for the running 7zz.
    func setBackground(_ on: Bool) {
        queue.async {
            self.background = on
            if self.process.isRunning {
                setpriority(PRIO_DARWIN_PROCESS, id_t(self.process.processIdentifier), on ? PRIO_DARWIN_BG : 0)
            }
        }
    }

    func suspend() {
        queue.async {
            if self.process.isRunning { kill(self.process.processIdentifier, SIGSTOP) }
        }
    }

    func resume() {
        queue.async {
            if self.process.isRunning { kill(self.process.processIdentifier, SIGCONT) }
        }
    }

    // MARK: Run

    func run() async throws -> CommandResult {
        if let job { try job.attach(self) }
        defer { job?.detach(self) }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<CommandResult, Error>) in
                // Launch on the runner's own queue: never spawn or wait on the
                // caller's thread (which may be the main thread).
                self.queue.async { self.start(continuation: cont) }
            }
        } onCancel: {
            self.job?.cancel()
            self.terminate()
        }
    }

    /// Runs on `queue`.
    private func start(continuation: CheckedContinuation<CommandResult, Error>) {
        if terminatedByUs || (job?.isCancelled ?? false) {
            continuation.resume(throwing: SevenZipError.cancelled)
            return
        }
        _ = Self.ignoreSIGPIPE
        process.executableURL = executable
        process.arguments = arguments
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "en_US.UTF-8"
        env["LANG"] = "en_US.UTF-8"
        process.environment = env
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let group = DispatchGroup()
        group.enter(); group.enter(); group.enter()

        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                group.leave()
            } else {
                self?.queue.async { self?.consumeStdout(data) }
            }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                group.leave()
            } else {
                self?.queue.async { self?.consumeStderr(data) }
            }
        }
        process.terminationHandler = { _ in group.leave() }

        do {
            try process.run()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            continuation.resume(throwing: SevenZipError.failed(code: -1, message: "Could not launch 7zz: \(error.localizedDescription)"))
            return
        }
        if background { setpriority(PRIO_DARWIN_PROCESS, id_t(process.processIdentifier), PRIO_DARWIN_BG) }
        if startSuspended { kill(process.processIdentifier, SIGSTOP) }
        // Without a prompt handler or a password, close stdin right away so prompts receive EOF.
        if job?.interaction == nil && password == nil {
            queue.async { self.closeStdin() }
        }

        group.notify(queue: queue) {
            // Flush any trailing bytes.
            self.flushPending()
            self.closeStdin()
            continuation.resume(with: self.makeResult())
        }
    }

    private func makeResult() -> Result<CommandResult, Error> {
        if !currentLine.isEmpty { cleanLines.append(currentLine); currentLine = "" }
        let code = process.terminationStatus
        let output = cleanLines.joined(separator: "\n")
        let result = CommandResult(exitCode: code, output: output, errorOutput: errText)
        let cancelled = terminatedByUs || (job?.isCancelled ?? false)
        if cancelled { return .failure(SevenZipError.cancelled) }

        let errorMessage = Self.condenseErrors(errText.isEmpty ? output : errText)
        let lowerAll = (errText + "\n" + output).lowercased()

        switch code {
        case 0, 1:
            return .success(result)
        case 2:
            if lowerAll.contains("wrong password") {
                return .failure(SevenZipError.wrongPassword(errorMessage))
            }
            if acceptsDataErrors { return .success(result) }
            if lowerAll.contains("cannot open the file as archive") || lowerAll.contains("can not open the file as archive")
                || lowerAll.contains("is not archive") {
                return .failure(SevenZipError.cannotOpenArchive(errorMessage))
            }
            if lowerAll.contains("not implemented") || lowerAll.contains("can not update") || lowerAll.contains("cannot update")
                || lowerAll.contains("unsupported") {
                return .failure(SevenZipError.unsupportedOperation(errorMessage))
            }
            return .failure(SevenZipError.failed(code: code, message: errorMessage))
        case 7:
            return .failure(SevenZipError.commandLine(errorMessage))
        case 8:
            return .failure(SevenZipError.outOfMemory)
        case 255:
            if sawPasswordPrompt { return .failure(SevenZipError.passwordRequired) }
            return .failure(SevenZipError.cancelled)
        default:
            if process.terminationReason == .uncaughtSignal {
                return .failure(SevenZipError.cancelled)
            }
            return .failure(SevenZipError.failed(code: code, message: errorMessage))
        }
    }

    /// Keeps the meaningful error lines from 7-Zip's output.
    static func condenseErrors(_ text: String) -> String {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let interesting = lines.filter { line in
            let l = line.lowercased()
            return l.hasPrefix("error") || l.hasPrefix("warning") || l.contains("wrong password")
                || l.contains("cannot") || l.contains("can not") || l.contains("not implemented")
                || l.contains("unsupported") || l.contains("data error") || l.contains("crc failed")
                || l.contains("headers error") || l.contains("unexpected end") || l.contains("is not")
                || l.hasPrefix("e_") || l.contains("incorrect") || l.contains("there are some data after")
        }
        let chosen = interesting.isEmpty ? Array(lines.suffix(6)) : interesting
        return chosen.prefix(30).joined(separator: "\n")
    }

    // MARK: Stream processing

    private func flushPending() {
        if !pendingOut.isEmpty {
            let text = String(decoding: pendingOut, as: UTF8.self)
            pendingOut.removeAll()
            appendStdoutText(text)
        }
        if !pendingErr.isEmpty {
            errText += String(decoding: pendingErr, as: UTF8.self)
            pendingErr.removeAll()
        }
    }

    private func consumeStderr(_ data: Data) {
        pendingErr.append(data)
        let (text, rest) = UTF8Splitter.split(pendingErr)
        pendingErr = rest
        errText += text
        if errText.contains("Enter password") { scanForPrompts(in: errText, isStderr: true) }
    }

    private func consumeStdout(_ data: Data) {
        pendingOut.append(data)
        let (text, rest) = UTF8Splitter.split(pendingOut)
        pendingOut = rest
        appendStdoutText(text)
    }

    private func appendStdoutText(_ text: String) {
        guard !text.isEmpty else { return }
        outText += text
        // Tokenize for progress / clean output.
        for ch in text {
            switch ch {
            case "\u{8}", "\r":
                handleToken(currentLine, terminatedByNewline: false)
                currentLine = ""
            case "\n", "\r\n":
                handleToken(currentLine, terminatedByNewline: true)
                currentLine = ""
            default:
                currentLine.append(ch)
            }
        }
        // A progress token may be sitting unterminated at the end.
        if let p = Self.parseProgress(currentLine) { emit(p) }
        scanForPrompts(in: outText, isStderr: false)
    }

    private func handleToken(_ token: String, terminatedByNewline: Bool) {
        if let p = Self.parseProgress(token) {
            emit(p)
            return
        }
        let trimmed = token.trimmingCharacters(in: .whitespaces)
        if terminatedByNewline {
            cleanLines.append(token)
            onLine?(token)
        } else if !trimmed.isEmpty {
            // Text overwritten by backspaces (e.g. scanning status); drop it.
        }
    }

    private func emit(_ progress: JobProgress) {
        guard progress != lastProgress else { return }
        lastProgress = progress
        job?.reportProgress(progress)
    }

    private static let progressRegex = try! NSRegularExpression(
        pattern: #"^\s*(\d{1,3})%(?:\s+(\d+))?(?:\s+([+\-=UTRDA.])\s+(.*?))?\s*$"#)

    static func parseProgress(_ token: String) -> JobProgress? {
        guard token.contains("%") else { return nil }
        let ns = token as NSString
        guard let m = progressRegex.firstMatch(in: token, range: NSRange(location: 0, length: ns.length)) else { return nil }
        guard let pct = Int(ns.substring(with: m.range(at: 1))) else { return nil }
        var files: Int?
        if m.range(at: 2).location != NSNotFound { files = Int(ns.substring(with: m.range(at: 2))) }
        var file: String?
        if m.range(at: 4).location != NSNotFound {
            let f = ns.substring(with: m.range(at: 4))
            if !f.isEmpty { file = f }
        }
        return JobProgress(percent: min(100, pct), currentFile: file, filesDone: files)
    }

    // MARK: Prompts

    private func scanForPrompts(in _: String, isStderr: Bool) {
        guard !awaitingAnswer else { return }
        if isStderr {
            if let r = errText.range(of: "Enter password"), errText[r.upperBound...].contains(":") {
                errText.removeSubrange(errText.startIndex..<r.upperBound)
                sawPasswordPrompt = true
                askPassword()
            }
            return
        }
        if let r = outText.range(of: Self.overwritePromptMarker) {
            let request = Self.parseOverwriteBlock(String(outText[..<r.lowerBound]))
            outText.removeSubrange(outText.startIndex..<r.upperBound)
            askOverwrite(request)
            return
        }
        if let r = outText.range(of: "Enter password"),
           let colon = outText[r.upperBound...].firstIndex(of: ":") {
            outText.removeSubrange(outText.startIndex...colon)
            sawPasswordPrompt = true
            askPassword()
            return
        }
        // Keep only a small tail; prompts are short.
        if outText.utf8.count > 16_384 {
            outText = String(outText.suffix(4096))
        }
    }

    private func closeStdin() {
        guard !stdinClosed else { return }
        stdinClosed = true
        try? stdinPipe.fileHandleForWriting.close()
    }

    private func write(_ answer: String) {
        guard !stdinClosed, process.isRunning else { return }
        let data = Data((answer + "\n").utf8)
        do {
            try stdinPipe.fileHandleForWriting.write(contentsOf: data)
        } catch {
            // Process already gone.
        }
    }

    private func askPassword() {
        // 7zz asks once per command; answer the known password up to twice
        // (a verify prompt), then ask, so a loop can't hang the job.
        if let password, knownPasswordAnswers < 2 {
            knownPasswordAnswers += 1
            write(password)
            return
        }
        guard let interaction = job?.interaction else { closeStdin(); return }
        awaitingAnswer = true
        Task {
            let pw = await interaction.passwordRequested()
            self.queue.async {
                self.awaitingAnswer = false
                if let pw {
                    self.write(pw)
                } else {
                    self.job?.cancel()
                    self.terminateOnQueue()
                }
            }
        }
    }

    private func askOverwrite(_ request: OverwriteRequest) {
        guard let interaction = job?.interaction else {
            write(OverwriteAnswer.cancel.rawValue)
            return
        }
        awaitingAnswer = true
        Task {
            let answer = await interaction.overwriteRequested(request)
            self.queue.async {
                self.awaitingAnswer = false
                self.write(answer.rawValue)
                if answer == .cancel {
                    self.job?.cancel()
                    self.terminateOnQueue()
                    return
                }
                // Re-scan in case another prompt already arrived.
                self.scanForPrompts(in: self.outText, isStderr: false)
            }
        }
    }

    static func parseOverwriteBlock(_ text: String) -> OverwriteRequest {
        guard let r = text.range(of: "Would you like to replace the existing file:", options: .backwards) else {
            return OverwriteRequest(existingPath: "", newPath: "")
        }
        let block = text[r.upperBound...]
        let parts = block.components(separatedBy: "with the file from archive:")
        func fields(_ s: String) -> (String, String?, String?) {
            var path = "", size: String?, modified: String?
            for line in s.split(whereSeparator: \.isNewline) {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("Path:") { path = t.dropFirst(5).trimmingCharacters(in: .whitespaces) }
                else if t.hasPrefix("Size:") { size = t.dropFirst(5).trimmingCharacters(in: .whitespaces) }
                else if t.hasPrefix("Modified:") { modified = t.dropFirst(9).trimmingCharacters(in: .whitespaces) }
            }
            return (path, size, modified)
        }
        let existing = fields(parts.first ?? "")
        let new = parts.count > 1 ? fields(parts[1]) : ("", nil, nil)
        return OverwriteRequest(existingPath: existing.0, existingSize: existing.1, existingModified: existing.2,
                                newPath: new.0, newSize: new.1, newModified: new.2)
    }
}

enum UTF8Splitter {
    /// Decodes as much complete UTF-8 as possible, returning the incomplete tail.
    static func split(_ data: Data) -> (String, Data) {
        guard !data.isEmpty else { return ("", Data()) }
        let bytes = [UInt8](data)
        var cut = bytes.count
        var i = bytes.count - 1
        var back = 0
        while i >= 0 && back < 4 && (bytes[i] & 0xC0) == 0x80 { i -= 1; back += 1 }
        if i >= 0 {
            let lead = bytes[i]
            let needed: Int
            if lead & 0x80 == 0 { needed = 1 }
            else if lead & 0xE0 == 0xC0 { needed = 2 }
            else if lead & 0xF0 == 0xE0 { needed = 3 }
            else if lead & 0xF8 == 0xF0 { needed = 4 }
            else { needed = 1 }
            if bytes.count - i < needed { cut = i }
        }
        let text = String(decoding: bytes[0..<cut], as: UTF8.self)
        return (text, Data(bytes[cut...]))
    }
}
