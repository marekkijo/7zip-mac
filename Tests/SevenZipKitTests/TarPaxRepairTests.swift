// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import SevenZipKit

/// Tars from macOS tar with binary extended attributes (#95).
final class TarPaxRepairTests: XCTestCase {
    var engine: SevenZipEngine!
    var dir: URL!
    let fm = FileManager.default
    let tar = URL(fileURLWithPath: "/usr/bin/tar")
    let attr = "com.example.binary"
    let value: [UInt8] = [1, 2, 0, 0xE0, 10, 0x9E]

    override func setUpWithError() throws {
        engine = try SevenZipEngine.located()
        dir = fm.temporaryDirectory.appendingPathComponent("7zm-tarpax-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir.appendingPathComponent("src"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: dir)
    }

    private func runTar(_ args: [String], in cwd: URL) throws {
        let p = Process()
        p.executableURL = tar
        p.arguments = args
        p.currentDirectoryURL = cwd
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, "tar \(args)")
    }

    private func xattr(_ url: URL) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: 64)
        let n = getxattr(url.path, attr, &buf, buf.count, 0, 0)
        return n < 0 ? nil : Array(buf.prefix(n))
    }

    /// a.txt with a binary attribute, packed by macOS tar.
    private func makeTar() throws -> URL {
        let src = dir.appendingPathComponent("src")
        let a = src.appendingPathComponent("a.txt")
        try "hello".write(to: a, atomically: true, encoding: .utf8)
        XCTAssertEqual(setxattr(a.path, attr, value, value.count, 0, 0), 0)
        let archive = dir.appendingPathComponent("t.tar")
        try runTar(["-cf", archive.path, "a.txt"], in: src)
        return archive
    }

    func testRecordsRoundTrip() throws {
        let records = [TarPaxRepair.Record(key: "mtime", value: Data("1.5".utf8)),
                       TarPaxRepair.Record(key: "SCHILY.xattr.x", value: Data([0, 10, 1]))]
        let parsed = try TarPaxRepair.parseRecords(TarPaxRepair.serialize(records))
        XCTAssertEqual(parsed.map(\.key), records.map(\.key))
        XCTAssertEqual(parsed.map(\.value), records.map(\.value))
        let fixed = TarPaxRepair.fixed(parsed)
        XCTAssertEqual(fixed.map(\.key), ["mtime", "LIBARCHIVE.xattr.x"])
        XCTAssertEqual(String(decoding: fixed[1].value, as: UTF8.self), "AAoB")
    }

    func testAddToTarFromMacOSTar() async throws {
        let archive = try makeTar()
        XCTAssertTrue(TarPaxRepair.needsRepair(archive))

        let b = dir.appendingPathComponent("b.txt")
        try "world".write(to: b, atomically: true, encoding: .utf8)
        try await engine.add(files: [b], to: archive, options: AddOptions(format: .tar))

        XCTAssertFalse(TarPaxRepair.needsRepair(archive))
        let listing = try await engine.list(archive: archive)
        XCTAssertTrue(Set(listing.entries.map(\.path)).isSuperset(of: ["a.txt", "b.txt"]))
        XCTAssertFalse(listing.warnings.joined().contains("Headers Error"), "\(listing.warnings)")

        // macOS tar still restores the attribute.
        let out = dir.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        try runTar(["-xf", archive.path], in: out)
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("a.txt"), encoding: .utf8), "hello")
        XCTAssertEqual(xattr(out.appendingPathComponent("a.txt")), value)
    }

    func testDeleteAndRenameInTarFromMacOSTar() async throws {
        let archive = try makeTar()
        try await engine.rename(item: "a.txt", to: "c.txt", in: archive)
        let renamed = try await engine.list(archive: archive).entries.map(\.path)
        XCTAssertTrue(renamed.contains("c.txt"))

        let archive2 = dir.appendingPathComponent("t2.tar")
        try fm.moveItem(at: archive, to: archive2)
        _ = try makeTar()
        try await engine.delete(items: ["a.txt"], from: archive)
        let left = try await engine.list(archive: archive).entries.map(\.path)
        XCTAssertFalse(left.contains("a.txt"))
    }

    func testOtherArchivesAreLeftAlone() async throws {
        let a = dir.appendingPathComponent("src/a.txt")
        try "hello".write(to: a, atomically: true, encoding: .utf8)
        let archive = dir.appendingPathComponent("plain.tar")
        try await engine.add(files: [a], to: archive, options: AddOptions(format: .tar))
        XCTAssertFalse(TarPaxRepair.needsRepair(archive))
        let zip = dir.appendingPathComponent("a.zip")
        try await engine.add(files: [a], to: zip, options: AddOptions(format: .zip))
        XCTAssertFalse(TarPaxRepair.needsRepair(zip))
    }
}
