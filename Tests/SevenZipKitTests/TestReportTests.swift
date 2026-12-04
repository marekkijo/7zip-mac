// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import SevenZipKit

/// "Test archive" report: statistics for good archives and the error list for
/// corrupt ones (flipped bytes, a truncated file, a file that is no archive).
final class TestReportTests: XCTestCase {
    var engine: SevenZipEngine!
    var dir: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        engine = try SevenZipEngine.located()
        dir = fm.temporaryDirectory.appendingPathComponent("7zm-testreport-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir.appendingPathComponent("src/sub"), withIntermediateDirectories: true)
        // Text that compresses, large enough that flipped bytes land in packed data.
        for (name, seed) in [("src/f1.txt", 1), ("src/sub/f2.txt", 2)] {
            let text = (0..<4000).map { "line \($0 * seed) of \(name)\n" }.joined()
            try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: dir) }

    private func make(_ name: String, format: ArchiveFormat = .sevenZip, solid: Bool = true) async throws -> URL {
        let url = dir.appendingPathComponent(name)
        var options = AddOptions(format: format)
        if format == .zip { options.method = nil } else if !solid { options.solidBlock = .off }
        try await engine.add(files: [dir.appendingPathComponent("src")], to: url, options: options)
        return url
    }

    /// Inverts `count` bytes starting at the middle of the file.
    private func flip(_ url: URL, count: Int = 16) throws {
        var data = try Data(contentsOf: url)
        let start = data.count / 2
        for i in start..<min(start + count, data.count) { data[i] ^= 0xFF }
        try data.write(to: url)
    }

    func testGoodArchiveReportsStatistics() async throws {
        let a = try await make("ok.7z")
        let r = try await engine.testReport(archive: a)
        XCTAssertTrue(r.isOK, "\(r.errors)")
        XCTAssertEqual(r.files, 2)
        XCTAssertEqual(r.folders, 2)
        let size = try XCTUnwrap(r.size), packed = try XCTUnwrap(r.packedSize)
        XCTAssertGreaterThan(size, 0)
        XCTAssertGreaterThan(packed, 0)
        XCTAssertLessThan(packed, size)
    }

    func testFlippedBytesIn7z() async throws {
        let a = try await make("flip.7z", solid: false)
        try flip(a)
        let r = try await engine.testReport(archive: a)
        XCTAssertFalse(r.isOK)
        XCTAssertFalse(r.errors.isEmpty)
        XCTAssertTrue(r.errors.contains { $0.contains("Data error") || $0.contains("CRC failed") }, "\(r.errors)")
    }

    func testFlippedBytesInZip() async throws {
        let a = try await make("flip.zip", format: .zip)
        try flip(a)
        let r = try await engine.testReport(archive: a)
        XCTAssertFalse(r.isOK)
        XCTAssertTrue(r.errors.contains { $0.contains("Data error") || $0.contains("CRC failed") }, "\(r.errors)")
        XCTAssertTrue(r.errors.contains { $0.contains("f1.txt") || $0.contains("f2.txt") }, "\(r.errors)")
    }

    func testTruncatedArchive() async throws {
        let a = try await make("trunc.7z")
        let data = try Data(contentsOf: a)
        try data.prefix(data.count * 2 / 3).write(to: a)
        let r = try await engine.testReport(archive: a)
        XCTAssertFalse(r.isOK)
        XCTAssertTrue(r.errors.contains { $0.contains("Unexpected end of archive") || $0.contains("Cannot open") }, "\(r.errors)")
    }

    func testNotAnArchive() async throws {
        let a = dir.appendingPathComponent("notarc.7z")
        try "this is plain text, not an archive".write(to: a, atomically: true, encoding: .utf8)
        let r = try await engine.testReport(archive: a)
        XCTAssertFalse(r.isOK)
        XCTAssertTrue(r.errors.contains { $0.contains("Cannot open the file as") }, "\(r.errors)")
    }
}
