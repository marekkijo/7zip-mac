// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import SevenZipKit

final class ParserTests: XCTestCase {
    func testProgressParsing() {
        XCTAssertEqual(ProcessRunner.parseProgress("  2% 1 + src/big.bin"),
                       JobProgress(percent: 2, currentFile: "src/big.bin", filesDone: 1))
        XCTAssertEqual(ProcessRunner.parseProgress(" 45% 13 - folder/file name.txt"),
                       JobProgress(percent: 45, currentFile: "folder/file name.txt", filesDone: 13))
        XCTAssertEqual(ProcessRunner.parseProgress("  0%"), JobProgress(percent: 0))
        XCTAssertEqual(ProcessRunner.parseProgress("100% 3"), JobProgress(percent: 100, filesDone: 3))
        XCTAssertNil(ProcessRunner.parseProgress("Archive size: 270 bytes (1 KiB)"))
        XCTAssertNil(ProcessRunner.parseProgress("50% done of something else entirely ok"))
    }

    func testOverwriteBlockParsing() {
        let text = """
        Would you like to replace the existing file:
          Path:     out/src/sub/b.txt
          Size:     6 bytes (1 KiB)
          Modified: 2026-12-03 00:29:11
        with the file from archive:
          Path:     src/sub/b.txt
          Size:     7 bytes (1 KiB)
          Modified: 2026-12-04 00:29:11

        """
        let r = ProcessRunner.parseOverwriteBlock(text)
        XCTAssertEqual(r.existingPath, "out/src/sub/b.txt")
        XCTAssertEqual(r.newPath, "src/sub/b.txt")
        XCTAssertEqual(r.existingSize, "6 bytes (1 KiB)")
        XCTAssertEqual(r.newModified, "2026-12-04 00:29:11")
        XCTAssertEqual(r.existingBytes, 6)
        XCTAssertEqual(r.newBytes, 7)
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: r.existingDate!)
        XCTAssertEqual([c.year, c.month, c.day, c.hour, c.minute], [2026, 12, 3, 0, 29])
        XCTAssertEqual(OverwriteRequest.format(r.existingDate!), "2026-12-03 00:29:11")
    }

    func testUTF8Splitter() {
        let full = Data("aż".utf8) // 'ż' = 2 bytes
        let (t1, rest1) = UTF8Splitter.split(full.prefix(2))
        XCTAssertEqual(t1, "a")
        XCTAssertEqual(rest1.count, 1)
        var d = rest1
        d.append(full.suffix(1))
        let (t2, rest2) = UTF8Splitter.split(d)
        XCTAssertEqual(t2, "ż")
        XCTAssertTrue(rest2.isEmpty)
    }

    func testListingParserHeaderAndEntries() {
        let text = """
        7-Zip (z) 25.00

        Listing archive: x.7z

        --
        Path = x.7z
        Type = 7z
        Solid = +

        ----------
        Path = dir
        Size = 0
        Attributes = D drwxr-xr-x
        Modified = 2026-01-02 03:04:05.123

        Path = dir/f = g.txt
        Size = 10
        Packed Size = 8
        Encrypted = +
        CRC = ABCD1234
        Method = LZMA2:12 7zAES:19

        Path = other\\win.txt
        Size = 3

        """
        let l = ListingParser.parse(text)
        XCTAssertEqual(l.type, "7z")
        XCTAssertEqual(l.property("Solid"), "+")
        XCTAssertEqual(l.entries.count, 3)
        let f = l.node(at: "dir/f = g.txt")
        XCTAssertEqual(f?.size, 10)
        XCTAssertEqual(f?.packedSize, 8)
        XCTAssertEqual(f?.crc, "ABCD1234")
        XCTAssertTrue(f?.encrypted ?? false)
        XCTAssertNotNil(l.node(at: "dir")?.modified)
        XCTAssertTrue(l.node(at: "dir")!.encrypted)
        XCTAssertNotNil(l.node(at: "other/win.txt"))
        XCTAssertEqual(l.root.size, 13)
    }

    func testRawPaths() {
        XCTAssertEqual(ListingParser.normalize("./a//b/"), "a/b")
        XCTAssertEqual(ListingParser.normalize("/a/./b"), "a/b")
        XCTAssertEqual(ListingParser.normalize("a\\b"), "a/b")
        XCTAssertEqual(ListingParser.normalize("."), "")
        XCTAssertEqual(ListingParser.rawPrefix("./a/b/c.txt", components: 2), "./a/b")
        XCTAssertEqual(ListingParser.rawPrefix("/a/./b", components: 1), "/a")
        XCTAssertEqual(ListingParser.rawPrefix("a/b", components: 2), "a/b")

        let text = "----------\nPath = .\nFolder = +\n\nPath = ./x/y.txt\nFolder = -\nSize = 1\n\n"
        let l = ListingParser.parse(text)
        XCTAssertEqual(l.entries.map(\.path), ["x/y.txt"])
        XCTAssertEqual(l.node(at: "x")?.archivePath, "./x")
        XCTAssertEqual(l.node(at: "x/y.txt")?.archivePath, "./x/y.txt")
    }

    func testZstdIsReadOnly() {
        func listing(_ type: String) -> ArchiveListing {
            ListingParser.parse("--\nPath = x\nType = \(type)\n\n----------\nPath = x\nSize = 1\n\n")
        }
        XCTAssertEqual(listing("zstd").type, "zstd")
        XCTAssertFalse(listing("zstd").isUpdatable)
        XCTAssertTrue(listing("zstd").isSingleStream)
        XCTAssertTrue(listing("gzip").isUpdatable)
    }

    func testSizeFormat() {
        XCTAssertEqual(SizeFormat.switchValue(64 << 20), "64m")
        XCTAssertEqual(SizeFormat.switchValue(1 << 30), "1g")
        XCTAssertEqual(SizeFormat.switchValue(1000), "1000b")
        XCTAssertEqual(SizeFormat.parse("100M"), 100 << 20)
        XCTAssertEqual(SizeFormat.parse("1.5g"), UInt64(1.5 * Double(1 << 30)))
        XCTAssertEqual(SizeFormat.parse("4096"), 4096)
        XCTAssertNil(SizeFormat.parse("abc"))
        XCTAssertEqual(SizeFormat.parse("100MB"), 100 << 20)
        XCTAssertEqual(SizeFormat.parse("100 mb"), 100 << 20)
        XCTAssertEqual(SizeFormat.parse("2GB"), 2 << 30)
        XCTAssertEqual(SizeFormat.parse("1440KB"), 1440 << 10)
        XCTAssertEqual(SizeFormat.parse("1TB"), 1 << 40)
        XCTAssertEqual(SizeFormat.parse("100 MiB"), 100 << 20)
        XCTAssertEqual(SizeFormat.parse("4096B"), 4096)
        XCTAssertNil(SizeFormat.parse("100XB"))
        XCTAssertNil(SizeFormat.parse("B"))
        XCTAssertNil(SizeFormat.parse("-5M"))
    }

    func testParameterSwitches() {
        XCTAssertEqual(AddOptions.parameterSwitches("x=9  f=off -mmt=2 -snl"), ["-mx=9", "-mf=off", "-mmt=2", "-snl"])
        XCTAssertEqual(AddOptions.parameterSwitches("-sdel -o/tmp -w/tmp -pX -tzip -v1m -aoa -i!a -x!b -scrcSHA1 -si -so -bso0 -sccWIN"), [])
        XCTAssertEqual(AddOptions.parameterSwitches(""), [])
    }

    func testMultilineComment() {
        let text = "--\nPath = a.zip\nType = zip\nComment = \n{\nline one\n\nline three\n}\n\n----------\n"
            + "Path = x.txt\nSize = 1\nComment = \n{\nitem\nnote\n}\n\nPath = y.txt\nSize = 2\n\n"
        let l = ListingParser.parse(text)
        XCTAssertEqual(l.property("Comment"), "line one\n\nline three")
        XCTAssertEqual(l.entries.map(\.path), ["x.txt", "y.txt"])
        XCTAssertEqual(l.entries.first?.comment, "item\nnote")
    }

    func testAddOptionSwitches() {
        var o = AddOptions()
        o.level = 9
        o.dictionarySize = 64 << 20
        o.wordSize = 64
        o.solidBlock = .bytes(4 << 30)
        o.threads = 4
        o.volumeSize = 100 << 20
        o.password = "p"
        o.encryptFileNames = true
        o.deleteAfterCompression = true
        let s = o.switches()
        XCTAssertEqual(s, ["-t7z", "-mx=9", "-m0=LZMA2:d=64m:fb=64", "-ms=4g", "-mmt=4", "-v100m",
                           "-up1q1r2x2y2z2w2", "-p", "-mhe=on", "-sdel"])
        var z = AddOptions(format: .zip)
        z.password = "p"
        z.encryptionMethod = .aes256
        XCTAssertTrue(z.switches().contains("-mem=AES256"))
        XCTAssertFalse(z.switches().contains { $0.hasPrefix("-mhe") })
    }

    func testPathAndLinkSwitches() throws {
        var o = AddOptions(format: .tar)
        o.pathMode = .full
        o.storeHardLinks = true
        o.setArchiveTimeToLatest = true
        XCTAssertTrue(o.switches().contains("-spf2"))
        XCTAssertTrue(o.switches().contains("-snh"))
        XCTAssertTrue(o.switches().contains("-stl"))
        o.pathMode = .absolute
        XCTAssertTrue(o.switches().contains("-spf"))
        XCTAssertFalse(o.switches().contains("-spf2"))
        o.format = .zip
        XCTAssertFalse(o.switches().contains("-snh"))

        // Options saved before these fields existed still load.
        let old = #"{"format":"zip","level":7,"pathMode":"absolute","updateMode":"freshen"}"#
        let decoded = try JSONDecoder().decode(AddOptions.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.level, 7)
        XCTAssertEqual(decoded.pathMode, .absolute)
        XCTAssertEqual(decoded.updateMode, .freshen)
        XCTAssertFalse(decoded.storeHardLinks)
        let roundTrip = try JSONDecoder().decode(AddOptions.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(roundTrip, o)
    }
}

final class HashTests: XCTestCase {
    func testHashFilesAndFolder() async throws {
        let engine = try SevenZipEngine.located()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("7zm-hash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub dir"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("hello world.txt")
        try "hello".write(to: f, atomically: true, encoding: .utf8)
        try "x".write(to: dir.appendingPathComponent("sub dir/a.txt"), atomically: true, encoding: .utf8)

        let crc = try await engine.hash(files: [f], method: "CRC32")
        XCTAssertEqual(crc.lines.count, 1)
        XCTAssertEqual(crc.lines[0].hashes, ["3610A686"])
        XCTAssertEqual(crc.lines[0].size, 5)
        XCTAssertEqual(crc.lines[0].path, "hello world.txt")
        XCTAssertEqual(crc.hashNames, ["CRC32"])

        let all = try await engine.hash(files: [f], method: "*")
        XCTAssertEqual(all.hashNames.count, all.lines[0].hashes.count)
        XCTAssertTrue(all.hashNames.contains("SHA256"))

        let sha = try await engine.hash(files: [f, dir.appendingPathComponent("sub dir")], method: "SHA256")
        XCTAssertEqual(sha.lines.first { $0.path == "hello world.txt" }?.hashes,
                       ["2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"])
        XCTAssertTrue(sha.lines.contains { $0.path.hasSuffix("a.txt") })
        XCTAssertFalse(sha.summary.isEmpty)

        // Flat View: files from several subfolders, named relative to the base folder.
        let flat = try await engine.hash(files: [f, dir.appendingPathComponent("sub dir/a.txt")], method: "CRC32", base: dir)
        XCTAssertEqual(Set(flat.lines.map(\.path)), ["hello world.txt", "sub dir/a.txt"])
        let sum = dir.appendingPathComponent("x.sha256")
        try await engine.writeChecksumFile(files: [dir.appendingPathComponent("sub dir/a.txt")], to: sum, base: dir)
        XCTAssertTrue((try String(contentsOf: sum, encoding: .utf8)).contains("sub dir/a.txt"))
    }
}
