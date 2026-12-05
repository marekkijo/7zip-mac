// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// macOS `tar` (bsdtar) stores extended attributes such as com.apple.provenance as
/// `SCHILY.xattr.*` PAX records with the raw, often binary value. 7zz reports a
/// NUL byte in a record as "Headers Error" and refuses to update the archive
/// (E_NOTIMPL). Before such a tar is changed, those records are rewritten as
/// `LIBARCHIVE.xattr.*` (base64), which bsdtar reads back as the same attribute.
enum TarPaxRepair {
    private static let block = 512

    /// Whether `url` is a tar archive with PAX records 7zz rejects.
    static func needsRepair(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        var found = false
        do {
            try walk(h) { _, pax in
                if pax.contains(where: { $0.value.contains(0) }) { found = true }
                return found
            }
        } catch { return false }
        return found
    }

    /// Rewrites the rejected records in place (through a temp file next to `url`).
    static func repair(_ url: URL) throws {
        let fm = FileManager.default
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).7zm-\(UUID().uuidString)")
        guard fm.createFile(atPath: tmp.path, contents: nil) else {
            throw SevenZipError.failed(code: 0, message: "Can't write \(tmp.path)")
        }
        do {
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: tmp)
            defer { try? output.close() }
            try copy(input, to: output)
            if let perms = try? fm.attributesOfItem(atPath: url.path)[.posixPermissions] {
                try? fm.setAttributes([.posixPermissions: perms], ofItemAtPath: tmp.path)
            }
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
    }

    // MARK: Format

    struct Record {
        var key: String
        var value: Data
    }

    struct Header {
        var raw: Data          // the 512-byte header block
        var dataSize: Int      // bytes of data that follow (unpadded)
        var isPax: Bool { raw[156] == UInt8(ascii: "x") || raw[156] == UInt8(ascii: "g") }
        var isLocalPax: Bool { raw[156] == UInt8(ascii: "x") }
    }

    enum Malformed: Error { case notTar, truncated, badRecord }

    private static func readExactly(_ h: FileHandle, _ count: Int) throws -> Data {
        guard let d = try h.read(upToCount: count), d.count == count else { throw Malformed.truncated }
        return d
    }

    /// Parses the header block; nil for the zero end-of-archive block.
    static func header(_ raw: Data, sizeOverride: Int?) throws -> Header? {
        if raw.allSatisfy({ $0 == 0 }) { return nil }
        guard raw[257..<262] == Data("ustar".utf8) else { throw Malformed.notTar }
        var sum = 0
        for (i, b) in raw.enumerated() { sum += (148..<156).contains(i) ? 32 : Int(b) }
        guard octal(raw[148..<156]) == sum else { throw Malformed.notTar }
        guard let size = sizeOverride ?? numeric(raw[124..<136]) else { throw Malformed.notTar }
        return Header(raw: raw, dataSize: size)
    }

    private static func octal(_ field: Data) -> Int? {
        let s = String(decoding: field, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\0 "))
        return s.isEmpty ? 0 : Int(s, radix: 8)
    }

    /// Octal, or GNU base-256 for large values.
    private static func numeric(_ field: Data) -> Int? {
        guard let first = field.first, first & 0x80 != 0 else { return octal(field) }
        var v = Int(first & 0x7F)
        for b in field.dropFirst() {
            guard v < Int.max >> 8 else { return nil }
            v = v << 8 | Int(b)
        }
        return v
    }

    static func parseRecords(_ d: Data) throws -> [Record] {
        var out: [Record] = []
        var i = d.startIndex
        while i < d.endIndex {
            if d[i] == 0 { break }  // padding
            guard let sp = d[i...].firstIndex(of: UInt8(ascii: " ")),
                  let len = Int(String(decoding: d[i..<sp], as: UTF8.self)), len > 0, i + len <= d.endIndex,
                  d[i + len - 1] == UInt8(ascii: "\n"),
                  let eq = d[(sp + 1)..<(i + len)].firstIndex(of: UInt8(ascii: "="))
            else { throw Malformed.badRecord }
            out.append(Record(key: String(decoding: d[(sp + 1)..<eq], as: UTF8.self),
                              value: Data(d[(eq + 1)..<(i + len - 1)])))
            i += len
        }
        return out
    }

    static func serialize(_ records: [Record]) -> Data {
        var out = Data()
        for r in records {
            let body = Data(" \(r.key)=".utf8) + r.value + Data("\n".utf8)
            var len = body.count + 1
            while String(len).utf8.count + body.count != len { len += 1 }
            out += Data(String(len).utf8) + body
        }
        return out
    }

    /// The records with NUL bytes, as bsdtar's base64 form (or dropped when that is already there).
    static func fixed(_ records: [Record]) -> [Record] {
        let keys = Set(records.map(\.key))
        var out: [Record] = []
        for r in records {
            guard r.value.contains(0) else { out.append(r); continue }
            let prefix = "SCHILY.xattr."
            guard r.key.hasPrefix(prefix) else { continue }
            let key = "LIBARCHIVE.xattr." + urlEncode(String(r.key.dropFirst(prefix.count)))
            if keys.contains(key) { continue }
            var b64 = r.value.base64EncodedString()
            while b64.hasSuffix("=") { b64.removeLast() }
            out.append(Record(key: key, value: Data(b64.utf8)))
        }
        return out
    }

    /// libarchive's encoding of attribute names in LIBARCHIVE.xattr keys.
    private static func urlEncode(_ s: String) -> String {
        var out = ""
        for b in s.utf8 {
            if b < 33 || b > 126 || b == UInt8(ascii: "%") || b == UInt8(ascii: "=") {
                out += String(format: "%%%02X", b)
            } else {
                out.unicodeScalars.append(Unicode.Scalar(b))
            }
        }
        return out
    }

    /// Visits each header with its PAX records (empty for other entries), skipping
    /// the data. `visit` returns true to stop.
    private static func walk(_ h: FileHandle, _ visit: (Header, [Record]) throws -> Bool) throws {
        var sizeOverride: Int?
        var offset: UInt64 = 0
        while true {
            let raw = try readExactly(h, block)
            offset += UInt64(block)
            guard let hdr = try header(raw, sizeOverride: sizeOverride) else { return }
            sizeOverride = nil
            let padded = (hdr.dataSize + block - 1) / block * block
            var records: [Record] = []
            if hdr.isPax {
                let data = try readExactly(h, padded)
                records = try parseRecords(data.prefix(hdr.dataSize))
                if hdr.isLocalPax, let s = records.last(where: { $0.key == "size" }) {
                    sizeOverride = Int(String(decoding: s.value, as: UTF8.self))
                }
            } else {
                try h.seek(toOffset: offset + UInt64(padded))
            }
            offset += UInt64(padded)
            if try visit(hdr, records) { return }
        }
    }

    private static func copy(_ input: FileHandle, to output: FileHandle) throws {
        var sizeOverride: Int?
        while true {
            let raw = try readExactly(input, block)
            guard let hdr = try header(raw, sizeOverride: sizeOverride) else {
                // End of archive: keep the rest (zero blocks, padding) as it is.
                output.write(raw)
                while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty { output.write(chunk) }
                return
            }
            sizeOverride = nil
            let padded = (hdr.dataSize + block - 1) / block * block
            if hdr.isPax {
                let data = try readExactly(input, padded)
                let records = try parseRecords(data.prefix(hdr.dataSize))
                if hdr.isLocalPax, let s = records.last(where: { $0.key == "size" }) {
                    sizeOverride = Int(String(decoding: s.value, as: UTF8.self))
                }
                guard records.contains(where: { $0.value.contains(0) }) else {
                    output.write(raw)
                    output.write(data)
                    continue
                }
                let body = serialize(fixed(records))
                output.write(withSize(raw, body.count))
                output.write(body + Data(count: (block - body.count % block) % block))
            } else {
                output.write(raw)
                var left = padded
                while left > 0 {
                    let chunk = try readExactly(input, min(left, 1 << 20))
                    output.write(chunk)
                    left -= chunk.count
                }
            }
        }
    }

    /// The header with a new size and checksum.
    static func withSize(_ raw: Data, _ size: Int) -> Data {
        var h = raw
        h.replaceSubrange(124..<136, with: Data(String(format: "%011o", size).utf8) + Data([0]))
        h.replaceSubrange(148..<156, with: Data(repeating: 32, count: 8))
        let sum = h.reduce(0) { $0 + Int($1) }
        h.replaceSubrange(148..<156, with: Data(String(format: "%06o", sum).utf8) + Data([0, 32]))
        return h
    }
}
