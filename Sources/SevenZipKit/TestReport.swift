// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Result of testing one archive, as shown by Windows 7-Zip ("Testing" dialog,
/// or the error list in the progress window).
public struct ArchiveTestResult: Sendable, Equatable {
    public var archivePath: String
    public var exitCode: Int32
    /// Messages such as "CRC failed : b.txt", "Data error : src/b.txt",
    /// "Cannot open the file as [7z] archive", "Unexpected end of archive".
    public var errors: [String]
    public var warnings: [String]
    public var folders: Int?
    public var files: Int?
    public var size: UInt64?
    public var packedSize: UInt64?

    public var isOK: Bool { exitCode == 0 && errors.isEmpty }

    public init(archivePath: String, exitCode: Int32 = 0, errors: [String] = [], warnings: [String] = [],
                folders: Int? = nil, files: Int? = nil, size: UInt64? = nil, packedSize: UInt64? = nil) {
        self.archivePath = archivePath
        self.exitCode = exitCode
        self.errors = errors
        self.warnings = warnings
        self.folders = folders
        self.files = files
        self.size = size
        self.packedSize = packedSize
    }

    /// Normalizes 7zz's wording to Windows 7-Zip's ("CRC Failed" → "CRC failed").
    static func normalize(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        for (a, b) in [("CRC Failed", "CRC failed"), ("Data Error", "Data error"), ("Headers Error", "Headers error"),
                       ("Unsupported Method", "Unsupported method"), ("Wrong password", "Wrong password")] {
            if t.hasPrefix(a) { t = b + t.dropFirst(a.count) }
        }
        return SevenZipError.readable(t)
    }

    static func parse(_ r: CommandResult, archive: String) -> ArchiveTestResult {
        var result = ArchiveTestResult(archivePath: archive, exitCode: r.exitCode)
        let name = (archive as NSString).lastPathComponent
        var inErrors = false, inWarnings = false
        var sawStats = false
        for raw in (r.errorOutput + "\n" + r.output).split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { inErrors = false; inWarnings = false; continue }
            func value(_ prefix: String) -> String? {
                line.hasPrefix(prefix) ? line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces) : nil
            }
            if let v = value("Folders:") { result.folders = Int(v); sawStats = true; continue }
            if let v = value("Files:") { result.files = Int(v); sawStats = true; continue }
            if let v = value("Size:") { result.size = UInt64(v); continue }
            if let v = value("Compressed:") { result.packedSize = UInt64(v); continue }
            if line == "ERRORS:" { inErrors = true; inWarnings = false; continue }
            if line == "WARNINGS:" { inWarnings = true; inErrors = false; continue }
            if let v = value("Open ERROR:") { result.errors.append(normalize(v)); continue }
            if let v = value("ERROR:") {
                // "ERROR: name.7z" just names the archive (the list starts with its path).
                if v == name || v == archive { continue }
                result.errors.append(normalize(v))
                continue
            }
            if let v = value("WARNING:") { result.warnings.append(normalize(v)); continue }
            if line.hasPrefix("Can't open as archive") || line.hasPrefix("Sub items Errors") || line.hasPrefix("Archives with Errors")
                || line == name || line == archive { inErrors = false; continue }
            if inErrors { result.errors.append(normalize(line)); continue }
            if inWarnings { result.warnings.append(normalize(line)); continue }
        }
        // A single file has no "Files:" line in 7zz's output.
        if !sawStats, result.errors.isEmpty, r.exitCode == 0 { result.files = 1 }
        // Errors without a message (e.g. exit code 2 and nothing parsed).
        if r.exitCode >= 2, result.errors.isEmpty {
            result.errors.append(ProcessRunner.condenseErrors(r.errorOutput.isEmpty ? r.output : r.errorOutput))
        }
        return result
    }
}
