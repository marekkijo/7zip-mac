// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What `7zz i` says about a 7zz binary.
public struct SevenZipInfo: Sendable, Equatable {
    /// "25.00" from "7-Zip (z) 25.00 (arm64) : …".
    public var version: String?
    /// Whether the RAR decoders (codec ids 403xx) are built in. Homebrew's sevenzip
    /// lists the Rar *formats* but has no RAR codecs, so it cannot extract RAR.
    public var hasRarCodec: Bool

    public init(version: String?, hasRarCodec: Bool) {
        self.version = version
        self.hasRarCodec = hasRarCodec
    }

    /// Parses the output of `7zz i`.
    public static func parse(_ text: String) -> SevenZipInfo {
        var version: String?
        var inCodecs = false
        var rar = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if version == nil, line.hasPrefix("7-Zip") {
                // "7-Zip (z) 25.00 (arm64) : …" / "7-Zip 24.09 (x64) : …"
                version = line.split(separator: " ").first { $0.first?.isNumber == true && $0.contains(".") }.map(String.init)
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasSuffix(":") {
                inCodecs = trimmed == "Codecs:"
                continue
            }
            if inCodecs {
                let fields = trimmed.split(separator: " ")
                if let name = fields.last, name.hasPrefix("Rar"), fields.count >= 2, fields[fields.count - 2].hasPrefix("403") {
                    rar = true
                }
            }
        }
        return SevenZipInfo(version: version, hasRarCodec: rar)
    }

    /// Numeric comparison of "25.00" style versions.
    public static func compare(_ a: String?, _ b: String?) -> ComparisonResult {
        func parts(_ s: String?) -> [Int] { (s ?? "").split(separator: ".").map { Int($0) ?? 0 } }
        let pa = parts(a), pb = parts(b)
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x < y ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }
}

/// Runs `7zz i` once per binary (cached by path and modification date).
public enum SevenZipProbe {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (Date?, SevenZipInfo?)] = [:]

    public static func info(for url: URL) -> SevenZipInfo? {
        let path = url.resolvingSymlinksInPath().path
        let mod = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
        if let hit = lock.withLock({ cache[path] }), hit.0 == mod { return hit.1 }
        let info = run(url, ["i"]).map(SevenZipInfo.parse)
        let valid = info?.version != nil ? info : nil
        lock.withLock { cache[path] = (mod, valid) }
        return valid
    }

    public static func supportsRar(_ url: URL) -> Bool { info(for: url)?.hasRarCodec ?? false }

    public static func invalidate() { lock.withLock { cache.removeAll() } }

    /// Runs a tool synchronously (short commands only) and returns stdout.
    static func run(_ url: URL, _ args: [String], timeout: TimeInterval = 5, includeStderr: Bool = false) -> String? {
        guard FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        let p = Process()
        p.executableURL = url
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = includeStderr ? out : FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let deadline = DispatchTime.now() + timeout
        DispatchQueue.global().asyncAfter(deadline: deadline) { if p.isRunning { p.terminate() } }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

/// A tool installed by the user that reads RAR archives. The Lite variant never
/// ships RAR code (unRAR license); it uses one of these instead.
public enum RarTool: Sendable, Equatable {
    /// The official 7zz from 7-zip.org (it has the RAR codecs).
    case sevenZip(URL)
    /// unar / lsar (The Unarchiver's command line tools, LGPL; brew install unar).
    case unar(unar: URL, lsar: URL)

    public var path: String {
        switch self {
        case .sevenZip(let u): return u.path
        case .unar(let u, _): return u.path
        }
    }
}

public enum RarSupport {
    /// True if the file starts with a RAR signature ("Rar!\x1A\x07"), or has a RAR
    /// name (.rar, .r00 …) when it cannot be read.
    public static func isRarArchive(_ url: URL) -> Bool {
        if let h = try? FileHandle(forReadingFrom: url) {
            defer { try? h.close() }
            let head = (try? h.read(upToCount: 7)) ?? Data()
            if head.count >= 6 { return head.starts(with: [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07]) }
        }
        let ext = url.pathExtension.lowercased()
        return ext == "rar" || (ext.count == 3 && ext.hasPrefix("r") && ext.dropFirst().allSatisfy(\.isNumber))
    }

    /// Folders searched for user-installed tools (an app started from Finder has a minimal PATH).
    static var searchDirectories: [String] {
        let home = NSHomeDirectory()
        var dirs = ["/opt/homebrew/bin", "/usr/local/bin", home + "/bin", home + "/.local/bin"]
        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for d in envPath.split(separator: ":").map(String.init) where !dirs.contains(d) { dirs.append(d) }
        return dirs
    }

    /// Candidate paths of a user-installed 7zz, including the official macOS
    /// download unpacked to /Applications/7-Zip… (or 7z2500-mac …).
    public static var sevenZipCandidates: [String] {
        var paths = searchDirectories.map { $0 + "/7zz" }
        let fm = FileManager.default
        for apps in ["/Applications", NSHomeDirectory() + "/Applications"] {
            let names = (try? fm.contentsOfDirectory(atPath: apps)) ?? []
            for name in names.sorted() where !name.hasSuffix(".app")
                && (name.lowercased().hasPrefix("7-zip") || name.lowercased().hasPrefix("7z")) {
                let dir = apps + "/" + name
                paths.append(dir + "/7zz")
                for sub in ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted() where !sub.hasSuffix(".app") {
                    paths.append(dir + "/" + sub + "/7zz")
                }
            }
        }
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
    }

    /// The newest RAR-capable 7zz among the user's (not the one in `excluding`).
    public static func findRarCapableSevenZip(excluding: URL? = nil) -> (url: URL, info: SevenZipInfo)? {
        let fm = FileManager.default
        let skip = excluding?.resolvingSymlinksInPath().path
        var best: (URL, SevenZipInfo)?
        var seen = Set<String>()
        var candidates = sevenZipCandidates
        if let custom = UserDefaults.standard.string(forKey: SevenZipLocator.overrideKey), !custom.isEmpty {
            candidates.insert(custom, at: 0)
        }
        for p in candidates where fm.isExecutableFile(atPath: p) {
            let url = URL(fileURLWithPath: p)
            let real = url.resolvingSymlinksInPath().path
            guard real != skip, seen.insert(real).inserted else { continue }
            guard let info = SevenZipProbe.info(for: url), info.hasRarCodec else { continue }
            if best == nil || SevenZipInfo.compare(info.version, best!.1.version) == .orderedDescending {
                best = (url, info)
            }
        }
        return best.map { (url: $0.0, info: $0.1) }
    }

    /// unar chosen in Settings › General (lsar must be in the same folder).
    public static let unarOverrideKey = "UnarExecutablePath"

    static var unarOverride: RarTool? {
        guard let p = UserDefaults.standard.string(forKey: unarOverrideKey), !p.isEmpty else { return nil }
        return unarPair(URL(fileURLWithPath: p))
    }

    /// unar plus the lsar next to it, if both are executable.
    public static func unarPair(_ unar: URL) -> RarTool? {
        let lsar = unar.deletingLastPathComponent().appendingPathComponent("lsar")
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: unar.path), fm.isExecutableFile(atPath: lsar.path) else { return nil }
        return .unar(unar: unar, lsar: lsar)
    }

    /// "unar v1.10.8" from `unar -v`.
    public static func unarVersion(_ unar: URL) -> String? {
        guard let out = SevenZipProbe.run(unar, ["-v"], includeStderr: true) else { return nil }
        let line = out.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        guard !line.isEmpty else { return nil }
        return line.hasPrefix("unar") ? line : "unar " + line
    }

    /// unar and lsar from the same folder (Homebrew formula "unar"), or the one chosen in Settings.
    public static func findUnar() -> RarTool? {
        if let custom = unarOverride { return custom }
        let fm = FileManager.default
        for d in searchDirectories {
            let u = d + "/unar", l = d + "/lsar"
            if fm.isExecutableFile(atPath: u), fm.isExecutableFile(atPath: l) {
                return .unar(unar: URL(fileURLWithPath: u), lsar: URL(fileURLWithPath: l))
            }
        }
        return nil
    }

    /// The tool that reads RAR archives when `primary` (the 7zz in use) cannot;
    /// nil if `primary` can, or if nothing is installed (see `status`).
    public static func tool(for primary: URL?) -> RarTool? {
        if let primary, SevenZipProbe.supportsRar(primary) { return nil }
        if let custom = unarOverride { return custom }
        if let s = findRarCapableSevenZip(excluding: primary) { return .sevenZip(s.url) }
        return findUnar()
    }

    public enum Status: Sendable, Equatable {
        /// The 7zz in use reads RAR (Full variant, or an official 7zz).
        case builtIn(String)
        case tool(RarTool)
        case missing
    }

    public static func status() -> Status {
        let primary = SevenZipLocator.locate()
        if let primary, SevenZipProbe.supportsRar(primary) { return .builtIn(primary.path) }
        if let t = tool(for: primary) { return .tool(t) }
        return .missing
    }

    public static var isAvailable: Bool { status() != .missing }
}

#if DEBUG
/// A tiny RAR 4 archive with stored (uncompressed) files, built byte by byte:
/// the tests need a RAR file and nothing here may create one with RAR code.
public enum RarFixture {
    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for b in data {
            crc ^= UInt32(b)
            for _ in 0..<8 { crc = (crc >> 1) ^ (0xEDB8_8320 & (0 &- (crc & 1))) }
        }
        return ~crc
    }

    private static func le<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }

    private static func header(_ type: UInt8, flags: UInt16, body: Data) -> Data {
        var rest = Data([type]) + le(flags) + le(UInt16(7 + body.count))
        rest += body
        return le(UInt16(truncatingIfNeeded: crc32(rest))) + rest
    }

    /// Entries: (path, contents); a nil contents is a folder.
    public static func make(_ entries: [(String, String?)]) -> Data {
        var out = Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00])
        out += header(0x73, flags: 0, body: Data(count: 6))
        // 2024-05-01 10:20:30 (DOS time, local)
        let date: UInt32 = (44 << 9) | (5 << 5) | 1          // 2024 (1980 + 44), May, 1
        let time: UInt32 = (10 << 11) | (20 << 5) | 15       // 10:20:30 (seconds / 2)
        let dosTime: UInt32 = (date << 16) | time
        for (name, text) in entries {
            let data = Data((text ?? "").utf8)
            let nm = Data(name.utf8)
            var body = le(UInt32(data.count)) + le(UInt32(data.count))
            body += Data([3]) + le(crc32(data)) + le(dosTime) + Data([20, 0x30])
            body += le(UInt16(nm.count)) + le(UInt32(text == nil ? 0o40755 : 0o100644)) + nm
            out += header(0x74, flags: 0x8000 | (text == nil ? 0xE0 : 0), body: body) + data
        }
        out += Data([0xC4, 0x3D, 0x7B, 0x00, 0x40, 0x07, 0x00])
        return out
    }
}
#endif
