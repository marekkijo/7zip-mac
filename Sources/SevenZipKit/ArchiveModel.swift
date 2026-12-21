// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// One item as reported by `7zz l -slt`.
public struct ArchiveEntry: Hashable, Sendable {
    /// Normalized path ("./a/b" and "/a/b/" become "a/b").
    public var path: String
    public var isDirectory: Bool
    public var size: UInt64?
    public var packedSize: UInt64?
    public var modified: Date?
    public var created: Date?
    public var accessed: Date?
    public var crc: String?
    public var encrypted: Bool
    public var method: String?
    public var attributes: String?
    public var comment: String?
    /// All raw key/value pairs, in order.
    public var properties: [KeyValue]
    /// The path exactly as 7zz lists it, when it differs from `path`.
    public var rawPath: String? = nil

    public var name: String { (path as NSString).lastPathComponent }

    /// The path to pass to 7zz (with -spd) for this item.
    public var archivePath: String { rawPath ?? path }

    /// Solid block number ("Block" in 7-Zip's list).
    public var block: String? { properties.first { $0.key == "Block" }.flatMap { $0.value.isEmpty ? nil : $0.value } }

    /// Raw "Modified" value with 7-Zip's full precision ("2026-12-03 11:29:08.1268630").
    public var modifiedText: String? { properties.first { $0.key == "Modified" }?.value }
}

public struct KeyValue: Hashable, Sendable {
    public var key: String
    public var value: String
    public init(_ key: String, _ value: String) { self.key = key; self.value = value }
}

/// Node in the archive directory tree. Directories may be implicit
/// (present only as a prefix of other paths).
public final class ArchiveNode: Hashable, Identifiable {
    public let name: String
    public let path: String
    public private(set) var entry: ArchiveEntry?
    /// For implicit folders: the folder's path as a prefix of a descendant's raw path.
    private let impliedArchivePath: String?
    public let isDirectory: Bool
    public private(set) weak var parent: ArchiveNode?
    public private(set) var children: [ArchiveNode] = []
    private var childIndex: [String: Int] = [:]

    // Aggregated values (for directories: sum over descendants).
    public private(set) var size: UInt64 = 0
    public private(set) var packedSize: UInt64 = 0
    public private(set) var fileCount: Int = 0
    public private(set) var folderCount: Int = 0
    public private(set) var containsEncrypted = false

    public var id: String { path }
    public var modified: Date? { entry?.modified }
    public var crc: String? { entry?.crc }
    public var method: String? { entry?.method }
    public var encrypted: Bool { isDirectory ? containsEncrypted : (entry?.encrypted ?? false) }
    public var isRoot: Bool { parent == nil }

    /// The path to pass to 7zz for this item: the entry's raw path (e.g. "./a/b"
    /// in tarballs made with `tar cf x.tar .`), which can differ from `path`.
    public var archivePath: String { entry?.archivePath ?? impliedArchivePath ?? path }

    init(name: String, path: String, isDirectory: Bool, parent: ArchiveNode?, archivePath: String? = nil) {
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.parent = parent
        self.impliedArchivePath = archivePath == path ? nil : archivePath
    }

    public static func == (lhs: ArchiveNode, rhs: ArchiveNode) -> Bool { lhs === rhs }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    public func child(named name: String) -> ArchiveNode? {
        childIndex[name].map { children[$0] }
    }

    fileprivate func addChild(_ node: ArchiveNode) {
        childIndex[node.name] = children.count
        children.append(node)
    }

    fileprivate func replaceChild(named name: String, with node: ArchiveNode) {
        if let i = childIndex[name] { children[i] = node } else { addChild(node) }
    }

    fileprivate func setEntry(_ e: ArchiveEntry) { entry = e }

    fileprivate func aggregate() {
        if !isDirectory {
            size = entry?.size ?? 0
            packedSize = entry?.packedSize ?? 0
            fileCount = 0
            folderCount = 0
            containsEncrypted = entry?.encrypted ?? false
            return
        }
        var s: UInt64 = 0, p: UInt64 = 0, f = 0, d = 0, enc = false
        for c in children {
            c.aggregate()
            s &+= c.size
            p &+= c.packedSize
            if c.isDirectory { d += 1 + c.folderCount; f += c.fileCount } else { f += 1 }
            enc = enc || c.encrypted
        }
        size = s; packedSize = p; fileCount = f; folderCount = d; containsEncrypted = enc
    }

    /// All descendant nodes (depth first), excluding self.
    public func descendants() -> [ArchiveNode] {
        var out: [ArchiveNode] = []
        var stack = children.reversed() as [ArchiveNode]
        while let n = stack.popLast() {
            out.append(n)
            stack.append(contentsOf: n.children.reversed())
        }
        return out
    }

    /// Path components from root (exclusive) to self.
    public var pathComponents: [ArchiveNode] {
        var out: [ArchiveNode] = []
        var n: ArchiveNode? = self
        while let cur = n, !cur.isRoot { out.append(cur); n = cur.parent }
        return out.reversed()
    }
}

/// Parsed result of listing an archive.
public struct ArchiveListing {
    /// Properties of the archive itself (Type, Physical Size, Method, Solid, ...).
    /// For nested containers (e.g. tar inside gz) the outermost level comes first.
    public var archiveProperties: [KeyValue]
    public var entries: [ArchiveEntry]
    public var root: ArchiveNode
    public var warnings: [String]

    public var type: String? { archiveProperties.last(where: { $0.key == "Type" })?.value }

    public func property(_ key: String) -> String? {
        archiveProperties.last(where: { $0.key == key })?.value
    }

    public func node(at path: String) -> ArchiveNode? {
        if path.isEmpty { return root }
        var n = root
        for comp in path.split(separator: "/") {
            guard let c = n.child(named: String(comp)) else { return nil }
            n = c
        }
        return n
    }

    /// Name of the single top-level folder, if the archive contains exactly one
    /// top-level item and it is a folder.
    public var singleRootFolderName: String? {
        guard root.children.count == 1, let only = root.children.first, only.isDirectory else { return nil }
        return only.name
    }

    /// Compressed single streams (gzip, bzip2, ...) hold one unnamed item;
    /// extract them without an item filter.
    public var isSingleStream: Bool {
        guard let t = type?.lowercased() else { return false }
        return ["gzip", "bzip2", "xz", "lzma", "zstd", "z", "lz", "lz4", "brotli", "lzip"].contains(t)
    }

    /// How a zip archive's items are encrypted (nil: not a zip, or nothing encrypted).
    public var zipEncryption: EncryptionMethod? {
        guard type?.lowercased() == "zip" else { return nil }
        let methods = entries.filter(\.encrypted).compactMap(\.method)
        if methods.contains(where: { $0.contains("AES") }) { return .aes256 }
        return methods.isEmpty ? nil : .zipCrypto
    }

    /// The smallest encrypted file: a cheap item to check a password against.
    public var smallestEncryptedFile: ArchiveEntry? {
        entries.filter { $0.encrypted && !$0.isDirectory }.min { ($0.size ?? 0) < ($1.size ?? 0) }
    }

    /// Whether 7-Zip can modify archives of this type (add / delete / rename).
    /// zstd is read-only: 7zz can't write it (E_NOTIMPL).
    public var isUpdatable: Bool {
        guard let t = type?.lowercased() else { return false }
        return ["7z", "zip", "tar", "wim", "gzip", "bzip2", "xz"].contains(t)
    }

    /// The sources (files and folders on disk, as added with `pathMode`) that are
    /// stored in this archive. A folder counts only if everything in it is stored,
    /// so "delete after compression" never removes what was skipped (Freshen).
    public func storedSources(_ files: [URL], pathMode: AddPathMode) -> [URL] {
        files.filter { contains(source: $0, pathMode: pathMode) }
    }

    private func contains(source: URL, pathMode: AddPathMode) -> Bool {
        let base = pathMode != .relative ? String(source.path.drop { $0 == "/" }) : source.lastPathComponent
        guard let top = node(at: base) else { return false }
        guard top.isDirectory else { return true }
        guard let e = FileManager.default.enumerator(atPath: source.path) else { return false }
        for case let rel as String in e where node(at: base + "/" + rel) == nil { return false }
        return true
    }
}

enum ListingParser {
    /// `defaultName` is used for items without a path (e.g. bzip2 streams).
    static func parse(_ text: String, defaultName: String = "[Content]") -> ArchiveListing {
        var archiveProps: [KeyValue] = []
        var entries: [ArchiveEntry] = []
        var warnings: [String] = []

        // Split header ("--" ... "----------") and entries.
        let lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        var i = 0
        var inHeader = false
        var sawSeparator = false
        while i < lines.count {
            let line = lines[i]
            if line == "----------" { sawSeparator = true; i += 1; break }
            if line == "--" { inHeader = true; i += 1; continue }
            if inHeader, let kv = splitKV(line) {
                archiveProps.append(multiline(kv, lines, &i))
            } else if line.hasPrefix("WARNING") || line.hasPrefix("ERROR") || line.hasPrefix("Warnings:") || line.hasPrefix("Errors:") {
                warnings.append(line)
            }
            i += 1
        }
        if !sawSeparator {
            // `-ba` style output (no header): everything is entries.
            i = 0
            archiveProps = []
        }

        var current: [KeyValue] = []
        func flush() {
            if !current.isEmpty, let e = makeEntry(current, defaultName: defaultName) { entries.append(e) }
            current = []
        }
        while i < lines.count {
            let line = lines[i]
            if line.isEmpty {
                flush()
            } else if let kv = splitKV(line) {
                if kv.key == "Path" && current.contains(where: { $0.key == "Path" }) { flush() }
                current.append(multiline(kv, lines, &i))
            } else if line.hasPrefix("WARNING") || line.hasPrefix("ERROR") {
                warnings.append(line)
            }
            i += 1
        }
        flush()

        let root = buildTree(entries)
        return ArchiveListing(archiveProperties: archiveProps, entries: entries, root: root, warnings: warnings)
    }

    /// 7zz prints values with line breaks (comments) as "Key = ", "{", the lines, "}".
    /// Reads such a value; `i` ends on the closing brace.
    static func multiline(_ kv: KeyValue, _ lines: [String], _ i: inout Int) -> KeyValue {
        guard kv.value.isEmpty, i + 1 < lines.count, lines[i + 1] == "{",
              let end = lines[(i + 2)...].firstIndex(of: "}") else { return kv }
        let value = lines[(i + 2)..<end].joined(separator: "\n")
        i = end
        return KeyValue(kv.key, value)
    }

    static func splitKV(_ line: String) -> KeyValue? {
        guard let r = line.range(of: " = ") else {
            if line.hasSuffix(" =") { return KeyValue(String(line.dropLast(2)), "") }
            return nil
        }
        return KeyValue(String(line[..<r.lowerBound]), String(line[r.upperBound...]))
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func parseDate(_ s: String?) -> Date? {
        guard let s, s.count >= 19 else { return nil }
        return dateFormatter.date(from: String(s.prefix(19)))
    }

    static func formatDate(_ date: Date) -> String { dateFormatter.string(from: date) }

    static func makeEntry(_ kvs: [KeyValue], defaultName: String = "[Content]") -> ArchiveEntry? {
        var dict: [String: String] = [:]
        for kv in kvs where dict[kv.key] == nil { dict[kv.key] = kv.value }
        var raw = dict["Path"] ?? defaultName
        if raw.isEmpty { raw = defaultName }
        let path = normalize(raw)
        // "." (the root of `tar cf x.tar .`) is not an item of its own.
        guard !path.isEmpty else { return nil }
        let attr = dict["Attributes"]
        let isDir = dict["Folder"] == "+" || (attr?.hasPrefix("D") ?? false)
        func num(_ k: String) -> UInt64? { dict[k].flatMap { UInt64($0) } }
        func nonEmpty(_ k: String) -> String? { dict[k].flatMap { $0.isEmpty ? nil : $0 } }
        return ArchiveEntry(
            path: path,
            isDirectory: isDir,
            size: num("Size"),
            packedSize: num("Packed Size"),
            modified: parseDate(dict["Modified"]),
            created: parseDate(dict["Created"]),
            accessed: parseDate(dict["Accessed"]),
            crc: nonEmpty("CRC"),
            encrypted: dict["Encrypted"] == "+",
            method: nonEmpty("Method"),
            attributes: nonEmpty("Attributes"),
            comment: nonEmpty("Comment"),
            properties: kvs,
            rawPath: raw == path ? nil : raw)
    }

    /// "./a//b/", "/a/b" and "a\\b" become "a/b"; "." components are dropped.
    static func normalize(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/").filter { $0 != "." }.joined(separator: "/")
    }

    /// The part of `raw` that holds its first `count` normalized components
    /// ("./a/b/c", 2 -> "./a/b").
    static func rawPrefix(_ raw: String, components count: Int) -> String {
        var seen = 0
        var start = raw.startIndex
        var i = raw.startIndex
        while i <= raw.endIndex {
            if i == raw.endIndex || raw[i] == "/" || raw[i] == "\\" {
                let comp = raw[start..<i]
                if !comp.isEmpty && comp != "." {
                    seen += 1
                    if seen == count { return String(raw[..<i]) }
                }
                if i == raw.endIndex { break }
                start = raw.index(after: i)
            }
            i = raw.index(after: i)
        }
        return raw
    }

    static func buildTree(_ entries: [ArchiveEntry]) -> ArchiveNode {
        let root = ArchiveNode(name: "", path: "", isDirectory: true, parent: nil)
        for e in entries {
            let comps = e.path.split(separator: "/").map(String.init)
            // Implicit folders take their 7zz path from this entry's raw path.
            func implied(_ idx: Int) -> String? { e.rawPath.map { rawPrefix($0, components: idx + 1) } }
            var node = root
            for (idx, comp) in comps.enumerated() {
                let isLast = idx == comps.count - 1
                let subPath = comps[0...idx].joined(separator: "/")
                if isLast {
                    if let existing = node.child(named: comp) {
                        if existing.isDirectory == e.isDirectory {
                            existing.setEntry(e)
                        } else if e.isDirectory {
                            // A file with the same name exists; keep the file.
                        } else if existing.children.isEmpty {
                            let n = ArchiveNode(name: comp, path: subPath, isDirectory: false, parent: node)
                            n.setEntry(e)
                            node.replaceChild(named: comp, with: n)
                        }
                    } else {
                        let n = ArchiveNode(name: comp, path: subPath, isDirectory: e.isDirectory, parent: node)
                        n.setEntry(e)
                        node.addChild(n)
                    }
                } else {
                    if let existing = node.child(named: comp), existing.isDirectory {
                        node = existing
                    } else {
                        let n = ArchiveNode(name: comp, path: subPath, isDirectory: true, parent: node,
                                            archivePath: implied(idx))
                        if node.child(named: comp) != nil {
                            node.replaceChild(named: comp, with: n)
                        } else {
                            node.addChild(n)
                        }
                        node = n
                    }
                }
            }
        }
        root.aggregate()
        return root
    }
}
