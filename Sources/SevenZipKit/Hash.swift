// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public struct HashLine: Sendable, Equatable {
    public var hashes: [String]
    public var size: UInt64?
    public var path: String
}

public struct HashReport: Sendable {
    public var method: String
    /// Hash names in column order (e.g. ["CRC32", "SHA256"]), from 7-Zip's header.
    public var hashNames: [String] = []
    public var lines: [HashLine]
    /// Summary lines such as "SHA256 for data: …".
    public var summary: [String]

    /// Summary as (label, value), e.g. ("SHA256 checksum for data", "…-00000001"),
    /// in 7-Zip's order, like the "Checksum information" window.
    public var summaryRows: [(label: String, value: String)] {
        summary.compactMap { line in
            guard let r = line.range(of: " for data") else { return nil }
            let alg = line[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            let rest = line[r.lowerBound...]
            guard let colon = rest.firstIndex(of: ":") else { return nil }
            let what = rest[..<colon].trimmingCharacters(in: .whitespaces)  // "for data" / "for data and names"
            let value = rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            return ("\(alg) checksum \(what)", value)
        }
    }

    /// Number of files (7-Zip's "Files:" line, else the table).
    public var fileCount: Int {
        summary.first { $0.hasPrefix("Files:") }.flatMap { Int($0.dropFirst(6).trimmingCharacters(in: .whitespaces)) }
            ?? lines.count
    }

    /// Total size of the data (7-Zip's "Size:" line, else the sum of the table).
    public var totalSize: UInt64 {
        summary.first { $0.hasPrefix("Size:") }.flatMap { UInt64($0.dropFirst(5).trimmingCharacters(in: .whitespaces)) }
            ?? lines.reduce(0) { $0 &+ ($1.size ?? 0) }
    }
}

extension SevenZipEngine {
    /// Computes checksums with `7zz h`. `method` is CRC32, CRC64, SHA1, SHA256, … or "*".
    /// Names are relative to `base` (default: the files' common parent folder).
    public func hash(files: [URL], method: String, base: URL? = nil, job: JobController? = nil) async throws -> HashReport {
        let (cwd, items) = Self.hashItems(files, base: base)
        let args = ["h", "-sccUTF-8", "-bse2", "-bsp1", "-spd", "-scrc\(method)", "--"] + items
        let result = try await run(args, cwd: cwd, job: job)
        return Self.parseHashOutput(result.output, method: method)
    }

    /// Writes a checksum file (e.g. "name.sha256", one "<hash> *<name>" line per
    /// file) with 7-Zip's hash handler; the method follows the file extension.
    @discardableResult
    public func writeChecksumFile(files: [URL], to checksumFile: URL, base: URL? = nil,
                                  job: JobController? = nil) async throws -> CommandResult {
        let (cwd, items) = Self.hashItems(files, base: base)
        let args = ["a", "-thash"] + Self.commonSwitches + ["-spd", "--", checksumFile.path] + items
        return try await run(args, cwd: cwd, job: job)
    }

    /// Working folder and item arguments: paths relative to `base` (or to the
    /// common parent folder), else absolute paths.
    static func hashItems(_ files: [URL], base: URL?) -> (URL?, [String]) {
        if let base {
            let b = base.standardizedFileURL.path + "/"
            let rel = files.map { $0.standardizedFileURL.path }
            if rel.allSatisfy({ $0.hasPrefix(b) }) {
                return (base, rel.map { String($0.dropFirst(b.count)) })
            }
        }
        let parents = Set(files.map { $0.deletingLastPathComponent().standardizedFileURL.path })
        if parents.count == 1, let p = parents.first {
            return (URL(fileURLWithPath: p, isDirectory: true), files.map(\.lastPathComponent))
        }
        return (nil, files.map(\.path))
    }

    /// Runs 7-Zip's benchmark (`7zz b`) and returns its report.
    public func benchmark(job: JobController? = nil) async throws -> CommandResult {
        try await run(["b", "-sccUTF-8", "-bse2"], job: job)
    }

    static func parseHashOutput(_ text: String, method: String) -> HashReport {
        var lines: [HashLine] = []
        var summary: [String] = []
        var inTable = false
        var names: [String] = []
        var previous = ""
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            defer { previous = line }
            if line.hasPrefix("----") {
                if !inTable && names.isEmpty {
                    names = previous.split(separator: " ").map(String.init).filter { $0 != "Size" && $0 != "Name" }
                }
                inTable.toggle()
                continue
            }
            if inTable {
                // "<hash> [<hash> …] <size> <name>"; names may contain spaces.
                let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                guard parts.count >= 2 else { continue }
                var hashes: [String] = []
                var idx = 0
                while idx < parts.count, parts[idx].allSatisfy({ $0.isHexDigit || $0 == "-" }), parts[idx].count >= 8 {
                    hashes.append(String(parts[idx])); idx += 1
                }
                var size: UInt64?
                if idx < parts.count, let s = UInt64(parts[idx]) { size = s; idx += 1 }
                // Recover the name with its original spacing: skip `idx` tokens.
                var rest = Substring(line)
                for _ in 0..<idx {
                    rest = rest.drop(while: { $0 == " " })
                    rest = rest.drop(while: { $0 != " " })
                }
                let name = String(rest.drop(while: { $0 == " " }))
                if !hashes.isEmpty && !name.isEmpty { lines.append(HashLine(hashes: hashes, size: size, path: name)) }
            } else if line.contains(" for data") || line.hasPrefix("Files:") || line.hasPrefix("Folders:") || line.hasPrefix("Size:") {
                summary.append(line)
            }
        }
        if names.isEmpty, method != "*" { names = [method] }
        return HashReport(method: method, hashNames: names, lines: lines, summary: summary)
    }
}
