// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// The items of a folder before an extraction, to tell afterwards what the
/// extraction created or replaced, whatever names they got (auto rename).
public struct FolderSnapshot: Sendable {
    public let root: URL
    /// Top-level names to look inside (the archive's top-level items); nil = all.
    private let names: Set<String>?
    private var stamps: [String: Stamp] = [:]
    private var inodes: Set<UInt64> = []

    private struct Stamp: Sendable {
        let inode: UInt64
        let ctime: Int64
        let ctimeNsec: Int
        let isDirectory: Bool
    }

    public init(of root: URL, names: Set<String>? = nil) {
        self.root = root
        self.names = names
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] {
            guard let s = Self.stamp(root.appendingPathComponent(name)) else { continue }
            add(name, s)
            guard s.isDirectory, names?.contains(name) ?? true else { continue }
            for rel in Self.descendants(of: root.appendingPathComponent(name)) {
                let path = name + "/" + rel
                if let s = Self.stamp(root.appendingPathComponent(path)) { add(path, s) }
            }
        }
    }

    private mutating func add(_ path: String, _ s: Stamp) {
        stamps[path] = s
        inodes.insert(s.inode)
    }

    /// Files and folders created since the snapshot, and files that were
    /// written over. Items that only moved (an existing file auto-renamed) and
    /// folders that existed before are not included.
    public func changes() -> [URL] {
        let fm = FileManager.default
        var out: [URL] = []
        func check(_ path: String) -> Bool {
            let url = root.appendingPathComponent(path)
            guard let s = Self.stamp(url) else { return false }
            if !inodes.contains(s.inode) {
                out.append(url)
            } else if !s.isDirectory, let old = stamps[path], old.inode == s.inode,
                      old.ctime != s.ctime || old.ctimeNsec != s.ctimeNsec {
                out.append(url)
            }
            return s.isDirectory
        }
        for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] {
            let isNew = stamps[name] == nil
            guard check(name), isNew || names?.contains(name) ?? true else { continue }
            for rel in Self.descendants(of: root.appendingPathComponent(name)) { _ = check(name + "/" + rel) }
        }
        return out
    }

    /// Relative paths of everything inside `dir` (symlinks are not followed).
    private static func descendants(of dir: URL) -> [String] {
        guard let e = FileManager.default.enumerator(atPath: dir.path) else { return [] }
        return e.compactMap { $0 as? String }
    }

    private static func stamp(_ url: URL) -> Stamp? {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        return Stamp(inode: UInt64(st.st_ino), ctime: Int64(st.st_ctimespec.tv_sec), ctimeNsec: st.st_ctimespec.tv_nsec,
                     isDirectory: (st.st_mode & S_IFMT) == S_IFDIR)
    }
}
