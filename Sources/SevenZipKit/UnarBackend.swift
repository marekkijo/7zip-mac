// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Reads RAR archives with The Unarchiver's command line tools (`lsar`, `unar`;
/// Homebrew formula "unar", LGPL), which the user installs. Read only: list,
/// extract and test. Used by the Lite variant when no official 7zz is installed.
final class UnarBackend: @unchecked Sendable {
    let unar: URL
    let lsar: URL

    init(unar: URL, lsar: URL) {
        self.unar = unar
        self.lsar = lsar
    }

    // MARK: Running

    private func run(_ exe: URL, _ args: [String], job: JobController?,
                     onLine: ((String) -> Void)? = nil) async throws -> CommandResult {
        let runner = ProcessRunner(executable: exe, arguments: args, currentDirectory: nil, job: job)
        runner.acceptsDataErrors = true
        runner.onLine = onLine
        let r = try await runner.run()
        // Both tools exit with 2 when an archive needs a password and none was given.
        if r.exitCode == 2, (r.errorOutput + r.output).lowercased().contains("requires a password") {
            throw SevenZipError.passwordRequired
        }
        return r
    }

    /// Runs `body`; when a password is needed and none is known, asks the job's
    /// interaction (like 7zz's prompt) and runs it again.
    private func withPassword<T>(_ password: String?, job: JobController?,
                                 _ body: (String?) async throws -> T) async throws -> T {
        var pw = password
        while true {
            do {
                return try await body(pw)
            } catch SevenZipError.passwordRequired where pw == nil {
                guard let interaction = job?.interaction else { throw SevenZipError.passwordRequired }
                guard let entered = await interaction.passwordRequested() else { throw SevenZipError.cancelled }
                pw = entered
            }
        }
    }

    private func passwordArgs(_ pw: String?) -> [String] {
        guard let pw, !pw.isEmpty else { return [] }
        return ["-p", pw]
    }

    // MARK: List

    func list(archive: URL, password: String?, job: JobController?) async throws -> ArchiveListing {
        try await withPassword(password, job: job) { pw in
            try await lsarListing(archive, password: pw, test: false, job: job).listing
        }
    }

    private func lsarListing(_ archive: URL, password: String?, test: Bool,
                             job: JobController?) async throws -> LsarParser.Result {
        let args = ["-j"] + (test ? ["-t"] : []) + passwordArgs(password) + [archive.path]
        let r = try await run(lsar, args, job: job)
        return try LsarParser.parse(Data(r.output.utf8), archive: archive, passwordGiven: password != nil,
                                    errorText: r.errorOutput)
    }

    // MARK: Test

    func testReport(archive: URL, items: [String], password: String?, job: JobController?) async throws -> ArchiveTestResult {
        try await withPassword(password, job: job) { pw in
            let parsed = try await lsarListing(archive, password: pw, test: true, job: job)
            let selected = LsarParser.select(parsed.items, paths: items)
            var result = ArchiveTestResult(archivePath: archive.path)
            var files = 0, folders = 0
            var size: UInt64 = 0
            var wrongPassword = false
            for item in selected {
                if item.entry.isDirectory { folders += 1 } else { files += 1; size &+= item.entry.size ?? 0 }
                guard let t = item.testResult, let message = LsarParser.testMessage(t) else { continue }
                if t == "wrong_password" { wrongPassword = true }
                result.errors.append("\(message) : \(item.entry.path)")
            }
            if wrongPassword, result.errors.allSatisfy({ $0.hasPrefix("Wrong password") }) {
                if pw == nil { throw SevenZipError.passwordRequired }
                throw SevenZipError.wrongPassword("")
            }
            result.files = files
            result.folders = folders
            result.size = size
            result.exitCode = result.errors.isEmpty ? 0 : 2
            return result
        }
    }

    // MARK: Extract

    /// Extracts with full paths (or none), resolving existing files like 7zz:
    /// unar writes into a staging folder first, then the items are merged.
    func extract(archive: URL, items: [String], to destination: URL, pathMode: PathMode,
                 overwrite: OverwriteMode, password: String?, job: JobController?) async throws -> CommandResult {
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        return try await withPassword(password, job: job) { pw in
            let parsed = try await lsarListing(archive, password: pw, test: false, job: job)
            let selected = items.isEmpty ? parsed.items : LsarParser.select(parsed.items, paths: items)
            if !items.isEmpty, selected.isEmpty { return CommandResult(exitCode: 0, output: "", errorOutput: "") }
            let staging = destination.appendingPathComponent(".7zm-staging-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: staging) }

            var args = ["-o", staging.path, "-f", "-D", "-nr", "-nq"] + passwordArgs(pw)
            if !items.isEmpty { args.append("-i") }
            args.append(archive.path)
            if !items.isEmpty { args += selected.map { String($0.index) } }

            let total = max(1, selected.count)
            var done = 0
            let r = try await run(unar, args, job: job) { [weak job] line in
                guard line.hasPrefix("  "), line.contains("... ") else { return }
                done += 1
                let name = line.trimmingCharacters(in: .whitespaces).components(separatedBy: "  (").first
                job?.reportProgress(JobProgress(percent: min(100, done * 100 / total), currentFile: name, filesDone: done))
            }
            let failed = r.exitCode != 0
            let failures = (r.output + "\n" + r.errorOutput).split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.contains("Failed!") || $0.hasPrefix("Couldn't") || $0.contains("failed (") }
            if failed, pw != nil, failures.contains(where: { $0.lowercased().contains("wrong password") }) {
                throw SevenZipError.wrongPassword(failures.prefix(10).joined(separator: "\n"))
            }

            // Merge what was extracted (also after errors, like 7zz keeps the good files).
            let merger = FileMerger(mode: overwrite, interaction: job?.interaction)
            var listed: [String] = []
            if pathMode == .fullPaths {
                listed = Self.relativeFiles(in: staging, includeDirs: true)
                for top in (try? fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)) ?? [] {
                    try await job?.checkpoint()
                    try await merger.move(top, into: destination)
                }
            } else {
                for rel in Self.relativeFiles(in: staging, includeDirs: false) {
                    try await job?.checkpoint()
                    try await merger.move(staging.appendingPathComponent(rel), into: destination)
                    listed.append((rel as NSString).lastPathComponent)
                }
            }
            if failed {
                let message = failures.isEmpty ? ProcessRunner.condenseErrors(r.errorOutput + "\n" + r.output)
                                               : failures.prefix(30).joined(separator: "\n")
                throw SevenZipError.failed(code: 2, message: message)
            }
            // 7zz -bb1 style "- path" lines (quarantine propagation reads them).
            return CommandResult(exitCode: 0, output: listed.map { "- " + $0 }.joined(separator: "\n"), errorOutput: "")
        }
    }

    /// Paths of the items below `root`, relative to it.
    private static func relativeFiles(in root: URL, includeDirs: Bool) -> [String] {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        var out: [String] = []
        let base = root.standardizedFileURL.path + "/"
        for case let url as URL in e {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir && !includeDirs { continue }
            let p = url.standardizedFileURL.path
            if p.hasPrefix(base) { out.append(String(p.dropFirst(base.count))) }
        }
        return out
    }
}

/// Parses `lsar -j` output into the app's listing model.
enum LsarParser {
    struct Item {
        var index: Int
        var entry: ArchiveEntry
        /// `lsarTestResult` with `-t`: ok, no_checksum, wrong_checksum, wrong_password, …
        var testResult: String?
    }

    struct Result {
        var listing: ArchiveListing
        var items: [Item]
    }

    /// XADError codes (XADException.h) worth telling apart.
    static let passwordErrorCode = 15

    static func parse(_ data: Data, archive: URL, passwordGiven: Bool, errorText: String = "") throws -> Result {
        guard let obj = try? JSONSerialization.jsonObject(with: data), let root = obj as? [String: Any] else {
            let msg = ProcessRunner.condenseErrors(errorText.isEmpty ? String(decoding: data, as: UTF8.self) : errorText)
            throw SevenZipError.cannotOpenArchive(msg)
        }
        let contents = root["lsarContents"] as? [[String: Any]] ?? []
        if let code = int(root["lsarError"]), code != 0 || contents.isEmpty {
            if code == passwordErrorCode {
                throw passwordGiven ? SevenZipError.wrongPassword("") : SevenZipError.passwordRequired
            }
            if contents.isEmpty {
                throw SevenZipError.cannotOpenArchive(describe(code))
            }
        }

        var items: [Item] = []
        for (i, d) in contents.enumerated() {
            if bool(d["XADIsResourceFork"]) { continue }
            guard var path = d["XADFileName"] as? String else { continue }
            path = path.replacingOccurrences(of: "\\", with: "/")
            while path.hasPrefix("./") { path.removeFirst(2) }
            while path.hasPrefix("/") { path.removeFirst() }
            while path.hasSuffix("/") { path.removeLast() }
            guard !path.isEmpty else { continue }
            let isDir = bool(d["XADIsDirectory"])
            let size = uint(d["XADFileSize"])
            let packed = uint(d["XADCompressedSize"])
            let modified = date(d["XADLastModificationDate"])
            let created = date(d["XADCreationDate"])
            let accessed = date(d["XADLastAccessDate"])
            let encrypted = bool(d["XADIsEncrypted"])
            let method = (d["XADCompressionName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let comment = (d["XADComment"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            var attributes: String?
            if let perm = uint(d["XADPosixPermissions"]) {
                attributes = (isDir ? "D" : "A") + " " + permissionString(UInt16(truncatingIfNeeded: perm), isDir: isDir)
            }
            var props: [KeyValue] = [KeyValue("Path", path), KeyValue("Folder", isDir ? "+" : "-")]
            if let size { props.append(KeyValue("Size", String(size))) }
            if let packed { props.append(KeyValue("Packed Size", String(packed))) }
            if let modified { props.append(KeyValue("Modified", ListingParser.formatDate(modified))) }
            if let created { props.append(KeyValue("Created", ListingParser.formatDate(created))) }
            if let accessed { props.append(KeyValue("Accessed", ListingParser.formatDate(accessed))) }
            if let attributes { props.append(KeyValue("Attributes", attributes)) }
            props.append(KeyValue("Encrypted", encrypted ? "+" : "-"))
            if let method { props.append(KeyValue("Method", method)) }
            if bool(d["XADIsSolid"]) { props.append(KeyValue("Solid", "+")) }
            if let comment { props.append(KeyValue("Comment", comment)) }
            if let link = d["XADLinkDestination"] as? String { props.append(KeyValue("Symbolic Link", link)) }
            let entry = ArchiveEntry(path: path, isDirectory: isDir, size: size, packedSize: packed, modified: modified,
                                     created: created, accessed: accessed, crc: nil, encrypted: encrypted, method: method,
                                     attributes: attributes, comment: comment, properties: props)
            items.append(Item(index: int(d["XADIndex"]) ?? i, entry: entry, testResult: d["lsarTestResult"] as? String))
        }

        var archiveProps: [KeyValue] = [KeyValue("Path", archive.path)]
        let format = root["lsarFormatName"] as? String ?? ""
        archiveProps.append(KeyValue("Type", typeName(format)))
        if let size = (try? FileManager.default.attributesOfItem(atPath: archive.path)[.size]) as? NSNumber {
            archiveProps.append(KeyValue("Physical Size", size.stringValue))
        }
        if items.contains(where: { $0.entry.properties.contains { $0.key == "Solid" } }) {
            archiveProps.append(KeyValue("Solid", "+"))
        }
        if let volumes = (root["lsarProperties"] as? [String: Any])?["XADVolumes"] as? [Any], volumes.count > 1 {
            archiveProps.append(KeyValue("Volumes", String(volumes.count)))
        }
        if let comment = (root["lsarProperties"] as? [String: Any])?["XADComment"] as? String, !comment.isEmpty {
            archiveProps.append(KeyValue("Comment", comment))
        }
        archiveProps.append(KeyValue("Reader", "unar"))

        var warnings: [String] = []
        if let code = int(root["lsarError"]), code != 0 { warnings.append("ERROR: " + describe(code)) }
        let entries = items.map(\.entry)
        let listing = ArchiveListing(archiveProperties: archiveProps, entries: entries,
                                     root: ListingParser.buildTree(entries), warnings: warnings)
        return Result(listing: listing, items: items)
    }

    /// Items equal to or inside one of `paths` (archive paths; folders select their contents).
    static func select(_ items: [Item], paths: [String]) -> [Item] {
        guard !paths.isEmpty else { return items }
        let clean = paths.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
        return items.filter { item in
            clean.contains { p in p.isEmpty || item.entry.path == p || item.entry.path.hasPrefix(p + "/") }
        }
    }

    /// 7-Zip's wording for a failed `lsarTestResult` (nil = passed).
    static func testMessage(_ result: String) -> String? {
        switch result {
        case "ok", "no_checksum", "not_tested": return nil
        case "wrong_password": return "Wrong password"
        case "wrong_checksum": return "CRC failed"
        case "wrong_size": return "Data error"
        case "not_supported": return "Unsupported method"
        default: return "Data error"
        }
    }

    /// "RAR 5" → "Rar5", "RAR" → "Rar" (7-Zip's type names).
    static func typeName(_ format: String) -> String {
        switch format.uppercased().replacingOccurrences(of: " ", with: "") {
        case "RAR5": return "Rar5"
        case "RAR": return "Rar"
        default: return format
        }
    }

    static func describe(_ code: Int) -> String {
        switch code {
        case 0: return "Unknown file type"
        case 2: return "Unexpected end of archive"
        case 6, 9: return "Data error"
        case 7: return "Unsupported method"
        case 10, 20: return "Unknown file type"
        case 11: return "Opening file failed"
        case 15: return "Wrong password"
        case 17: return "CRC failed"
        default: return "Error \(code)"
        }
    }

    // MARK: Values

    static func bool(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.intValue != 0 }
        if let s = v as? String { return s == "1" || s.lowercased() == "true" }
        return false
    }

    static func int(_ v: Any?) -> Int? {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) }
        return nil
    }

    static func uint(_ v: Any?) -> UInt64? {
        if let n = v as? NSNumber { return n.uint64Value }
        if let s = v as? String { return UInt64(s) }
        return nil
    }

    private static let dateFormatters: [DateFormatter] = ["yyyy-MM-dd HH:mm:ss Z", "yyyy-MM-dd HH:mm:ss ZZZZZ",
                                                         "yyyy-MM-dd'T'HH:mm:ssZZZZZ", "yyyy-MM-dd HH:mm:ss"].map {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = $0
        return f
    }

    /// NSDate's description ("2024-05-01 10:20:30 +0000").
    static func date(_ v: Any?) -> Date? {
        if let n = v as? NSNumber { return Date(timeIntervalSinceReferenceDate: n.doubleValue) }
        guard let s = v as? String else { return nil }
        for f in dateFormatters { if let d = f.date(from: s) { return d } }
        return nil
    }

    /// "rwxr-xr-x" from POSIX permission bits.
    static func permissionString(_ mode: UInt16, isDir: Bool) -> String {
        let chars: [(UInt16, Character)] = [(0o400, "r"), (0o200, "w"), (0o100, "x"), (0o040, "r"), (0o020, "w"),
                                            (0o010, "x"), (0o004, "r"), (0o002, "w"), (0o001, "x")]
        return (isDir ? "d" : "-") + String(chars.map { mode & $0.0 != 0 ? $0.1 : "-" })
    }
}
