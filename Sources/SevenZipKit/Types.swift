// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Errors reported by the 7-Zip engine layer.
public enum SevenZipError: Error, LocalizedError, Equatable {
    case executableNotFound
    /// A RAR archive, and no installed tool reads RAR (Lite variant).
    case rarToolMissing
    case wrongPassword(String)
    case passwordRequired
    case cancelled
    case cannotOpenArchive(String)
    case unsupportedOperation(String)
    case commandLine(String)
    case outOfMemory
    case failed(code: Int32, message: String)

    /// 7-Zip prints Windows error names (E_NOTIMPL, …); users see plain words instead.
    public static func readable(_ message: String) -> String {
        let names: [(String, String)] = [
            ("E_NOTIMPL", String(localized: "not supported for this file type")),
            ("E_NOINTERFACE", String(localized: "not supported for this file type")),
            ("E_OUTOFMEMORY", String(localized: "out of memory")),
            ("E_INVALIDARG", String(localized: "invalid argument")),
            ("E_ABORT", String(localized: "canceled")),
            ("E_FAIL", String(localized: "unspecified error")),
        ]
        var m = message
        for (name, words) in names { m = m.replacingOccurrences(of: name, with: words) }
        // "0x80004001" style codes add nothing for the user.
        m = m.replacingOccurrences(of: #"\s*\(?0x8[0-9A-Fa-f]{7}\)?"#, with: "", options: .regularExpression)
        return m
    }

    public var errorDescription: String? {
        rawDescription.map(Self.readable)
    }

    private var rawDescription: String? {
        switch self {
        case .executableNotFound:
            return String(localized: "The 7-Zip command line tool (7zz) was not found. Install it with: brew install sevenzip")
        case .rarToolMissing:
            return String(localized: "Reading RAR archives needs an extra tool. Install the official 7-Zip for macOS from 7-zip.org, or run: brew install unar")
        case .wrongPassword(let msg):
            return msg.isEmpty ? String(localized: "Wrong password.") : String(localized: "Wrong password.\n\(msg)")
        case .passwordRequired:
            return String(localized: "This archive is encrypted. A password is required.")
        case .cancelled:
            return String(localized: "The operation was canceled.")
        case .cannotOpenArchive(let msg):
            return String(localized: "Cannot open the file as an archive.\n\(msg)")
        case .unsupportedOperation(let msg):
            return String(localized: "This operation is not supported for this archive type.\n\(msg)")
        case .commandLine(let msg):
            return String(localized: "7-Zip rejected the command line.\n\(msg)")
        case .outOfMemory:
            return String(localized: "7-Zip ran out of memory.")
        case .failed(let code, let message):
            return message.isEmpty ? String(localized: "7-Zip failed (exit code \(code)).") : message
        }
    }
}

/// How existing files are handled during extraction (maps to -ao* switches).
public enum OverwriteMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case ask
    case overwrite
    case skip
    case renameExtracted
    case renameExisting

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ask: return String(localized: "Ask before overwrite")
        case .overwrite: return String(localized: "Overwrite without prompt")
        case .skip: return String(localized: "Skip existing files")
        case .renameExtracted: return String(localized: "Auto rename")
        case .renameExisting: return String(localized: "Auto rename existing files")
        }
    }

    var switchArgument: String? {
        switch self {
        case .ask: return nil
        case .overwrite: return "-aoa"
        case .skip: return "-aos"
        case .renameExtracted: return "-aou"
        case .renameExisting: return "-aot"
        }
    }
}

/// Path handling during extraction.
public enum PathMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case fullPaths
    case noPaths

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .fullPaths: return String(localized: "Full pathnames")
        case .noPaths: return String(localized: "No pathnames")
        }
    }
}

/// Information shown when 7-Zip asks whether to replace an existing file.
public struct OverwriteRequest: Sendable, Equatable {
    public var existingPath: String
    public var existingSize: String?
    public var existingModified: String?
    public var newPath: String
    public var newSize: String?
    public var newModified: String?

    public init(existingPath: String, existingSize: String? = nil, existingModified: String? = nil,
                newPath: String, newSize: String? = nil, newModified: String? = nil) {
        self.existingPath = existingPath
        self.existingSize = existingSize
        self.existingModified = existingModified
        self.newPath = newPath
        self.newSize = newSize
        self.newModified = newModified
    }

    /// Size of the existing file in bytes, parsed from 7-Zip's "123 bytes (1 KiB)".
    public var existingBytes: UInt64? { Self.bytes(existingSize) }
    public var newBytes: UInt64? { Self.bytes(newSize) }
    /// Modification dates, parsed from 7-Zip's local "yyyy-MM-dd HH:mm:ss".
    public var existingDate: Date? { ListingParser.parseDate(existingModified) }
    public var newDate: Date? { ListingParser.parseDate(newModified) }

    static func bytes(_ s: String?) -> UInt64? {
        guard let s else { return nil }
        let digits = s.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }
        return UInt64(digits)
    }

    /// Formats a date the way 7-Zip prints it (local time), for building requests.
    static func format(_ date: Date) -> String { ListingParser.formatDate(date) }
}

/// Answer to an overwrite prompt; raw values are the keys 7-Zip expects on stdin.
public enum OverwriteAnswer: String, Sendable {
    case yes = "y"
    case no = "n"
    case yesToAll = "a"
    case skipAll = "s"
    case autoRenameAll = "u"
    case cancel = "q"
}

/// Interactive callbacks for prompts 7-Zip shows while running.
/// Implementations may present UI; they are awaited from a background context.
public protocol SevenZipInteraction: AnyObject {
    /// Return nil to cancel the operation.
    func passwordRequested() async -> String?
    /// Asked by the unar backend, which can only pass the password on the command line.
    func passwordRequestedForCommandLine() async -> String?
    func overwriteRequested(_ request: OverwriteRequest) async -> OverwriteAnswer
}

public extension SevenZipInteraction {
    func passwordRequestedForCommandLine() async -> String? { await passwordRequested() }
}

/// Progress of a running operation.
public struct JobProgress: Sendable, Equatable {
    public var percent: Int
    public var currentFile: String?
    public var filesDone: Int?

    public init(percent: Int, currentFile: String? = nil, filesDone: Int? = nil) {
        self.percent = percent
        self.currentFile = currentFile
        self.filesDone = filesDone
    }
}

/// Output of a finished 7zz invocation.
public struct CommandResult: Sendable {
    public var exitCode: Int32
    /// stdout text with progress noise removed.
    public var output: String
    public var errorOutput: String
    public var hasWarnings: Bool { exitCode == 1 }
}
