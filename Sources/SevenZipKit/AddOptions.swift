// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Archive formats 7-Zip can create.
public enum ArchiveFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case sevenZip = "7z"
    case zip
    case tar
    case gzip
    case bzip2
    case xz
    case wim

    public var id: String { rawValue }
    public var title: String { rawValue }

    public var typeSwitch: String { "-t\(rawValue)" }

    public var fileExtension: String {
        switch self {
        case .sevenZip: return "7z"
        case .zip: return "zip"
        case .tar: return "tar"
        case .gzip: return "gz"
        case .bzip2: return "bz2"
        case .xz: return "xz"
        case .wim: return "wim"
        }
    }

    /// gzip/bzip2/xz compress a single file stream.
    public var isSingleFile: Bool { [.gzip, .bzip2, .xz].contains(self) }

    public var supportsEncryption: Bool { self == .sevenZip || self == .zip }
    public var supportsHeaderEncryption: Bool { self == .sevenZip }
    public var supportsSolid: Bool { self == .sevenZip }
    public var supportsVolumes: Bool { true }
    public var supportsLevel: Bool { ![.tar, .wim].contains(self) }
    public var supportsHardLinks: Bool { self == .tar || self == .wim }
    public var supportsThreads: Bool { [.sevenZip, .zip, .bzip2, .xz].contains(self) }

    public var methods: [CompressionMethod] {
        switch self {
        case .sevenZip: return [.lzma2, .lzma, .ppmd, .bzip2, .deflate, .copy]
        case .zip: return [.deflate, .deflate64, .bzip2, .lzma, .ppmd, .copy]
        case .gzip: return [.deflate]
        case .bzip2: return [.bzip2]
        case .xz: return [.lzma2]
        case .tar, .wim: return []
        }
    }

    public var defaultMethod: CompressionMethod? { methods.first }

    public var encryptionMethods: [EncryptionMethod] {
        switch self {
        case .sevenZip: return [.aes256]
        case .zip: return [.zipCrypto, .aes256]
        default: return []
        }
    }
}

public enum CompressionMethod: String, CaseIterable, Codable, Identifiable, Sendable {
    case lzma2 = "LZMA2"
    case lzma = "LZMA"
    case ppmd = "PPMd"
    case bzip2 = "BZip2"
    case deflate = "Deflate"
    case deflate64 = "Deflate64"
    case copy = "Copy"

    public var id: String { rawValue }

    /// Whether the dictionary size option applies.
    public var hasDictionary: Bool { [.lzma2, .lzma, .ppmd, .bzip2].contains(self) }
    /// Whether the word size option applies (fast bytes / model order).
    public var hasWordSize: Bool { [.lzma2, .lzma, .ppmd, .deflate, .deflate64].contains(self) }

    /// Dictionary sizes (bytes) offered in the UI, like the Windows dialog.
    public var dictionarySizes: [UInt64] {
        let k: UInt64 = 1 << 10, m: UInt64 = 1 << 20
        switch self {
        case .lzma, .lzma2:
            return [64 * k, 256 * k, 1 * m, 2 * m, 3 * m, 4 * m, 6 * m, 8 * m, 12 * m, 16 * m, 24 * m, 32 * m,
                    48 * m, 64 * m, 96 * m, 128 * m, 192 * m, 256 * m, 384 * m, 512 * m, 768 * m, 1024 * m, 1536 * m]
        case .ppmd:
            return [1 * m, 2 * m, 3 * m, 4 * m, 6 * m, 8 * m, 12 * m, 16 * m, 24 * m, 32 * m, 64 * m, 128 * m,
                    192 * m, 256 * m, 384 * m, 512 * m, 768 * m, 1024 * m]
        case .bzip2:
            return [100 * k, 200 * k, 300 * k, 400 * k, 500 * k, 600 * k, 700 * k, 800 * k, 900 * k]
        default:
            return []
        }
    }

    public var wordSizes: [Int] {
        switch self {
        case .lzma, .lzma2: return [8, 12, 16, 24, 32, 48, 64, 96, 128, 192, 256, 273]
        case .ppmd: return [2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 32]
        case .deflate: return [8, 12, 16, 24, 32, 48, 64, 96, 128, 192, 256, 258]
        case .deflate64: return [8, 12, 16, 24, 32, 48, 64, 96, 128, 192, 256, 257]
        default: return []
        }
    }

    /// 7-Zip's defaults for a given level (0-9), in bytes.
    public func defaultDictionary(level: Int) -> UInt64? {
        let k: UInt64 = 1 << 10, m: UInt64 = 1 << 20
        switch self {
        case .lzma, .lzma2:
            switch level {
            case 0: return nil
            case 1: return 256 * k
            case 2: return 1 * m
            case 3: return 4 * m
            case 4: return 16 * m
            case 5, 6: return 16 * m
            case 7: return 32 * m
            default: return 64 * m
            }
        case .ppmd:
            switch level {
            case ...4: return 4 * m
            case 5, 6: return 16 * m
            case 7: return 64 * m
            default: return 192 * m
            }
        case .bzip2:
            return level <= 1 ? 100 * k : (level <= 3 ? 500 * k : 900 * k)
        default:
            return nil
        }
    }

    public func defaultWordSize(level: Int) -> Int? {
        switch self {
        case .lzma, .lzma2: return level >= 7 ? 64 : 32
        case .ppmd: return level >= 9 ? 32 : (level >= 7 ? 16 : 6)
        case .deflate, .deflate64: return level >= 9 ? 128 : (level >= 7 ? 64 : 32)
        default: return nil
        }
    }
}

public enum EncryptionMethod: String, CaseIterable, Codable, Identifiable, Sendable {
    case aes256 = "AES-256"
    case zipCrypto = "ZipCrypto"
    public var id: String { rawValue }
}

/// Why 7-Zip can't encrypt a zip with a password. As in Windows 7-Zip, zip
/// passwords may use only printable ASCII (7zz fails with E_INVALIDARG otherwise),
/// and AES-256 takes at most 99 characters. 7z takes any password.
public enum ZipPasswordProblem: Equatable, Sendable {
    case notASCII
    case tooLong

    public static let maxAESLength = 99

    public static func check(_ password: String, method: EncryptionMethod?) -> ZipPasswordProblem? {
        if password.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value > 0x7F }) { return .notASCII }
        if method == .aes256, password.unicodeScalars.count > maxAESLength { return .tooLong }
        return nil
    }

    public var message: String {
        switch self {
        case .notASCII: return String(localized: "Use only English letters, numbers and special characters (!, #, $, …) for password")
        case .tooLong: return String(localized: "Password is too long")
        }
    }
}

/// Update modes from the Windows "Add to Archive" dialog.
public enum UpdateMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case addAndReplace
    case updateAndAdd
    case freshen
    case synchronize

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .addAndReplace: return String(localized: "Add and replace files")
        case .updateAndAdd: return String(localized: "Update and add files")
        case .freshen: return String(localized: "Freshen existing files")
        case .synchronize: return String(localized: "Synchronize files")
        }
    }

    /// -u switch flags (p: archive item not matched, q: in archive not on disk,
    /// r: on disk not in archive, x: archive newer, y: disk newer, z: same, w: unknown).
    var updateSwitch: String {
        switch self {
        case .addAndReplace: return "-up1q1r2x2y2z2w2"
        case .updateAndAdd: return "-up1q1r2x1y2z1w2"
        case .freshen: return "-up1q1r0x1y2z1w2"
        case .synchronize: return "-up1q0r2x1y2z1w2"
        }
    }
}

/// How paths of added files are stored.
public enum AddPathMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case relative
    case full
    case absolute
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .relative: return String(localized: "Relative pathnames")
        case .full: return String(localized: "Full pathnames")
        case .absolute: return String(localized: "Absolute pathnames")
        }
    }

    var pathSwitch: String? {
        switch self {
        case .relative: return nil
        case .full: return "-spf2"
        case .absolute: return "-spf"
        }
    }
}

/// Solid block size choices.
public enum SolidBlock: Codable, Hashable, Sendable {
    case off
    case solid               // unlimited
    case bytes(UInt64)
    case perExtension        // "e"

    var argument: String {
        switch self {
        case .off: return "-ms=off"
        case .solid: return "-ms=on"
        case .perExtension: return "-ms=e"
        case .bytes(let b): return "-ms=\(SizeFormat.switchValue(b))"
        }
    }
}

extension AddOptions {
    /// Missing keys keep their defaults, so options saved by older versions still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(format: try c.decodeIfPresent(ArchiveFormat.self, forKey: .format) ?? .sevenZip)
        level = try c.decodeIfPresent(Int.self, forKey: .level) ?? level
        method = try c.decodeIfPresent(CompressionMethod.self, forKey: .method)
        dictionarySize = try c.decodeIfPresent(UInt64.self, forKey: .dictionarySize)
        wordSize = try c.decodeIfPresent(Int.self, forKey: .wordSize)
        solidBlock = try c.decodeIfPresent(SolidBlock.self, forKey: .solidBlock)
        threads = try c.decodeIfPresent(Int.self, forKey: .threads)
        volumeSize = try c.decodeIfPresent(UInt64.self, forKey: .volumeSize)
        updateMode = try c.decodeIfPresent(UpdateMode.self, forKey: .updateMode) ?? updateMode
        pathMode = try c.decodeIfPresent(AddPathMode.self, forKey: .pathMode) ?? pathMode
        password = try c.decodeIfPresent(String.self, forKey: .password)
        encryptionMethod = try c.decodeIfPresent(EncryptionMethod.self, forKey: .encryptionMethod) ?? encryptionMethod
        encryptFileNames = try c.decodeIfPresent(Bool.self, forKey: .encryptFileNames) ?? false
        deleteAfterCompression = try c.decodeIfPresent(Bool.self, forKey: .deleteAfterCompression) ?? false
        storeSymlinksAsLinks = try c.decodeIfPresent(Bool.self, forKey: .storeSymlinksAsLinks) ?? false
        storeHardLinks = try c.decodeIfPresent(Bool.self, forKey: .storeHardLinks) ?? false
        setArchiveTimeToLatest = try c.decodeIfPresent(Bool.self, forKey: .setArchiveTimeToLatest) ?? false
        extraParameters = try c.decodeIfPresent(String.self, forKey: .extraParameters) ?? ""
    }
}

/// Everything the "Add to Archive" dialog can configure.
public struct AddOptions: Codable, Equatable, Sendable {
    public var format: ArchiveFormat = .sevenZip
    public var level: Int = 5
    public var method: CompressionMethod? = .lzma2
    public var dictionarySize: UInt64?
    public var wordSize: Int?
    public var solidBlock: SolidBlock?
    public var threads: Int?
    /// Volume size in bytes; nil = single file.
    public var volumeSize: UInt64?
    public var updateMode: UpdateMode = .addAndReplace
    public var pathMode: AddPathMode = .relative
    public var password: String?
    public var encryptionMethod: EncryptionMethod = .aes256
    public var encryptFileNames = false
    public var deleteAfterCompression = false
    public var storeSymlinksAsLinks = false
    /// Only tar and wim support hard links.
    public var storeHardLinks = false
    public var setArchiveTimeToLatest = false
    /// Extra raw parameters, e.g. "-mf=off" (space separated).
    public var extraParameters: String = ""
    /// macOS files left out of the added folders (an app setting, not saved with the options).
    public var excludedJunk: [MacJunk] = []

    public init(format: ArchiveFormat = .sevenZip) {
        self.format = format
        self.method = format.defaultMethod
        self.encryptionMethod = format == .zip ? .zipCrypto : .aes256
    }

    /// A password 7-Zip can't encrypt this zip with (nil for other formats).
    public var zipPasswordProblem: ZipPasswordProblem? {
        guard format == .zip, let pw = password, !pw.isEmpty else { return nil }
        return ZipPasswordProblem.check(pw, method: encryptionMethod)
    }

    /// Switches for `7zz a`.
    public func switches() -> [String] {
        var args: [String] = [format.typeSwitch]
        let lvl = max(0, min(9, level))
        if format.supportsLevel { args.append("-mx=\(lvl)") }

        if let method, lvl > 0 || method == .copy {
            switch format {
            case .sevenZip:
                var m = "-m0=\(method.rawValue)"
                if method.hasDictionary, let d = dictionarySize {
                    switch method {
                    case .ppmd: m += ":mem=\(SizeFormat.switchValue(d))"
                    default: m += ":d=\(SizeFormat.switchValue(d))"
                    }
                }
                if method.hasWordSize, let w = wordSize {
                    switch method {
                    case .ppmd: m += ":o=\(w)"
                    default: m += ":fb=\(w)"
                    }
                }
                args.append(m)
            case .zip:
                args.append("-mm=\(method.rawValue)")
                if method.hasDictionary, let d = dictionarySize {
                    if method == .ppmd { args.append("-mmem=\(SizeFormat.switchValue(d))") }
                    else { args.append("-md=\(SizeFormat.switchValue(d))") }
                }
                if method.hasWordSize, let w = wordSize {
                    if method == .ppmd { args.append("-mo=\(w)") } else { args.append("-mfb=\(w)") }
                }
            case .xz:
                if let d = dictionarySize { args.append("-md=\(SizeFormat.switchValue(d))") }
                if let w = wordSize { args.append("-mfb=\(w)") }
            case .bzip2:
                if let d = dictionarySize { args.append("-md=\(SizeFormat.switchValue(d))") }
            case .gzip:
                if let w = wordSize { args.append("-mfb=\(w)") }
            case .tar, .wim:
                break
            }
        } else if format == .sevenZip, lvl == 0 {
            args.append("-m0=Copy")
        }

        if format.supportsSolid, let s = solidBlock { args.append(s.argument) }
        if format.supportsThreads, let t = threads, t > 0 { args.append("-mmt=\(t)") }
        if let v = volumeSize, v > 0 { args.append("-v\(SizeFormat.volumeValue(v))") }
        args.append(updateMode.updateSwitch)
        if let p = pathMode.pathSwitch { args.append(p) }
        if storeSymlinksAsLinks { args.append("-snl") }
        if storeHardLinks, format.supportsHardLinks { args.append("-snh") }
        if setArchiveTimeToLatest { args.append("-stl") }
        if let pw = password, !pw.isEmpty, format.supportsEncryption {
            // The password itself is answered on 7zz's prompt (see ProcessRunner.password).
            args.append("-p")
            if format == .zip && encryptionMethod == .aes256 { args.append("-mem=AES256") }
            if format == .zip && encryptionMethod == .zipCrypto { args.append("-mem=ZipCrypto") }
            if format.supportsHeaderEncryption { args.append(encryptFileNames ? "-mhe=on" : "-mhe=off") }
        }
        if deleteAfterCompression { args.append("-sdel") }
        args.append(contentsOf: MacJunk.excludeSwitches(excludedJunk))
        args.append(contentsOf: Self.parameterSwitches(extraParameters))
        return args
    }

    /// Switches from the Parameters field. As in Windows 7-Zip, a value without
    /// "-" is a method parameter ("x=9 f=off" -> -mx=9 -mf=off). Switches that
    /// would change where files go, what is deleted, the password or the output
    /// the app reads are dropped.
    public static func parameterSwitches(_ text: String) -> [String] {
        let blocked = ["-sdel", "-o", "-w", "-p", "-t", "-v", "-ao", "-i", "-x", "-scrc", "-si", "-so",
                       "-bs", "-scc"]
        return text.split(whereSeparator: \.isWhitespace).compactMap { token in
            let s = token.hasPrefix("-") ? String(token) : "-m" + token
            return blocked.contains { s.lowercased().hasPrefix($0) } ? nil : s
        }
    }

    /// Rough memory estimate (bytes) for compression and decompression, LZMA-family only.
    public func memoryEstimate() -> (compress: UInt64, decompress: UInt64)? {
        guard let method, lvl > 0 else { return nil }
        let dict = dictionarySize ?? method.defaultDictionary(level: level) ?? 0
        let m: UInt64 = 1 << 20
        let t = UInt64(max(1, threads ?? ProcessInfo.processInfo.activeProcessorCount))
        switch method {
        case .lzma, .lzma2:
            let streams = method == .lzma2 ? max(1, t / 2) : 1
            let perStream = dict * 23 / 2 + 6 * m
            return (perStream * streams, dict + 2 * m)
        case .ppmd:
            return (dict + 2 * m, dict + 2 * m)
        case .bzip2:
            return (10 * m * t, 4 * m)
        case .deflate, .deflate64:
            return (3 * m * t, 2 * m)
        case .copy:
            return (1 * m, 1 * m)
        }
    }

    private var lvl: Int { max(0, min(9, level)) }
}

public enum SizeFormat {
    /// Formats a byte count for 7-Zip switches: uses b/k/m/g suffix when exact.
    public static func switchValue(_ bytes: UInt64) -> String {
        let g: UInt64 = 1 << 30, m: UInt64 = 1 << 20, k: UInt64 = 1 << 10
        if bytes >= g && bytes % g == 0 { return "\(bytes / g)g" }
        if bytes >= m && bytes % m == 0 { return "\(bytes / m)m" }
        if bytes >= k && bytes % k == 0 { return "\(bytes / k)k" }
        return "\(bytes)b"
    }

    static func volumeValue(_ bytes: UInt64) -> String { switchValue(bytes) }

    /// Parses "100M", "4.7G", "1440k", "650m", "100MB", "100 MiB", plain bytes ("4096", "4096B").
    public static func parse(_ text: String) -> UInt64? {
        var t = text.lowercased().replacingOccurrences(of: " ", with: "")
        for suffix in ["ib", "b"] where t.count > suffix.count && t.hasSuffix(suffix) {
            t.removeLast(suffix.count)
            break
        }
        var mult: Double = 1
        if let last = t.last, last.isLetter {
            switch last {
            case "k": mult = 1024
            case "m": mult = 1024 * 1024
            case "g": mult = 1024 * 1024 * 1024
            case "t": mult = 1024 * 1024 * 1024 * 1024
            default: return nil
            }
            t.removeLast()
        }
        guard let v = Double(t.replacingOccurrences(of: ",", with: ".")), v > 0 else { return nil }
        return UInt64(v * mult)
    }

    public static func human(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .binary)
    }
}
