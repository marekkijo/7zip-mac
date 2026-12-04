// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import SevenZipKit

/// Engine features behind Windows 7-Zip parity: checksum information, checksum
/// files, "Open archive as" types, extracted-file listing and the working folder.
final class ParityTests: XCTestCase {
    var engine: SevenZipEngine!
    var dir: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        engine = try SevenZipEngine.located()
        dir = fm.temporaryDirectory.appendingPathComponent("7zm-parity-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        SevenZipEngine.workingFolder = nil
        try? fm.removeItem(at: dir)
    }

    private func file(_ name: String, _ text: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testChecksumInformationRows() async throws {
        let a = try file("a.txt", "hello"), b = try file("b c.txt", "world")
        let r = try await engine.hash(files: [a, b], method: "*")
        let labels = r.summaryRows.map(\.label)
        XCTAssertEqual(labels.first, "CRC32 checksum for data")
        XCTAssertTrue(labels.contains("SHA256 checksum for data and names"))
        XCTAssertTrue(labels.contains("SHA3-256 checksum for data"))
        XCTAssertEqual(r.fileCount, 2)
        XCTAssertEqual(r.totalSize, 10)
        let sha = r.summaryRows.first { $0.label == "SHA256 checksum for data" }?.value ?? ""
        XCTAssertTrue(sha.contains("-0000000"), sha)

        let single = try await engine.hash(files: [a], method: "SHA256")
        XCTAssertEqual(single.summaryRows.first?.value,
                       "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
        XCTAssertEqual(single.fileCount, 1)
    }

    func testChecksumFileWriteAndTest() async throws {
        let a = try file("a.txt", "hello")
        let sum = dir.appendingPathComponent("a.txt.sha256")
        try await engine.writeChecksumFile(files: [a], to: sum)
        let text = try String(contentsOf: sum, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"), text)
        let ok = try await engine.test(archive: sum)
        XCTAssertTrue(ok.output.contains("Everything is Ok"))
        try "changed".write(to: a, atomically: true, encoding: .utf8)
        do {
            _ = try await engine.test(archive: sum)
            XCTFail("a changed file must fail the checksum test")
        } catch {}
    }

    func testOpenTypeAndExtractedPaths() async throws {
        let a = try file("a.txt", "hello")
        let zip = dir.appendingPathComponent("data.bin")
        try await engine.add(files: [a], to: zip, options: AddOptions(format: .zip))
        SevenZipEngine.setOpenType("zip", for: zip)
        defer { SevenZipEngine.setOpenType(nil, for: zip) }
        let listing = try await engine.list(archive: zip)
        XCTAssertEqual(listing.type, "zip")
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let r = try await engine.extract(archive: zip, to: out, overwrite: .overwrite)
        XCTAssertTrue(r.output.split(whereSeparator: \.isNewline).contains { $0.hasSuffix("- a.txt") }, r.output)
    }

    func testWorkingFolderSwitch() async throws {
        let work = dir.appendingPathComponent("work", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        SevenZipEngine.workingFolder = { _ in work }
        let a = try file("a.txt", "hello")
        let archive = dir.appendingPathComponent("w.7z")
        try await engine.add(files: [a], to: archive, options: AddOptions(format: .sevenZip))
        XCTAssertEqual(engine.workSwitch(archive), ["-w\(work.path)"])
        let b = try file("b.txt", "world")
        try await engine.add(files: [b], to: archive, options: AddOptions(format: .sevenZip))
        let names = try await engine.list(archive: archive).entries.map(\.path)
        XCTAssertEqual(Set(names), ["a.txt", "b.txt"])
    }
}
