// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Writes zip archive comments. 7zz can't, so this uses macOS's own zip (`zip -z`).
public enum ZipComment {
    public static var tool = URL(fileURLWithPath: "/usr/bin/zip")

    public static var isAvailable: Bool { FileManager.default.isExecutableFile(atPath: tool.path) }

    /// The zip format stores at most 65535 bytes of comment.
    public static let maxLength = 65535

    /// Sets the comment of `archive`; an empty comment removes it.
    public static func write(_ comment: String, to archive: URL) async throws {
        // zip turns each line feed into CR LF and drops a final line break.
        let text = comment.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let data = Data(text.utf8)
        guard data.count <= maxLength else {
            throw SevenZipError.failed(code: 0, message: String(localized: "The comment is too long."))
        }
        let p = Process()
        p.executableURL = tool
        p.arguments = ["-q", "-z", archive.path]
        p.currentDirectoryURL = archive.deletingLastPathComponent()
        let input = Pipe(), errors = Pipe()
        p.standardInput = input
        p.standardOutput = FileHandle.nullDevice
        p.standardError = errors
        let status: Int32 = try await withCheckedThrowingContinuation { cont in
            p.terminationHandler = { cont.resume(returning: $0.terminationStatus) }
            do {
                try p.run()
            } catch {
                p.terminationHandler = nil
                cont.resume(throwing: error)
                return
            }
            input.fileHandleForWriting.write(data)
            try? input.fileHandleForWriting.close()
        }
        guard status == 0 else {
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw SevenZipError.failed(code: status, message: message.isEmpty ? "zip exited with \(status)" : message)
        }
    }
}
