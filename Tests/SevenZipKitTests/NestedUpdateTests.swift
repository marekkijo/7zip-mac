// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import SevenZipKit

/// Archives inside archives: edit the innermost one and write the changes back
/// level by level (what the app does when the user leaves a modified nested archive).
final class NestedUpdateTests: XCTestCase {
    var engine: SevenZipEngine!
    var dir: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        engine = try SevenZipEngine.located()
        dir = fm.temporaryDirectory.appendingPathComponent("7zm-nested-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: dir)
    }

    private func file(_ name: String, _ text: String, in folder: URL) throws -> URL {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Creates `archive` with `files`, stored under `folder` inside the archive.
    private func pack(_ files: [URL], into archive: URL, folder: String = "", format: ArchiveFormat = .sevenZip) async throws {
        try await engine.add(files: files, to: archive, options: AddOptions(format: format), intoFolder: folder)
    }

    /// Extracts the item at `path` of `archive` into a fresh temp folder; returns the copy.
    private func extractCopy(_ path: String, from archive: URL) async throws -> URL {
        let out = dir.appendingPathComponent("x-\(UUID().uuidString)", isDirectory: true)
        try await engine.extract(archive: archive, items: [path], to: out, overwrite: .overwrite)
        return out.appendingPathComponent(path)
    }

    private func names(_ archive: URL) async throws -> Set<String> {
        Set(try await engine.list(archive: archive).entries.map(\.path))
    }

    func testTwoLevelChainedUpdate() async throws {
        // inner.zip { a.txt } inside outer.7z { docs/inner.zip }
        let inner = dir.appendingPathComponent("inner.zip")
        try await pack([try file("a.txt", "one", in: dir.appendingPathComponent("s1"))], into: inner, format: .zip)
        let outer = dir.appendingPathComponent("outer.7z")
        try await pack([inner], into: outer, folder: "docs")

        // Open the nested archive (temp copy), modify it.
        let copy = try await extractCopy("docs/inner.zip", from: outer)
        try await engine.add(files: [try file("b.txt", "two", in: dir.appendingPathComponent("s2"))], to: copy,
                             options: AddOptions(format: .zip))
        try await engine.delete(items: ["a.txt"], from: copy)

        // Leave it: write back into the parent.
        try await engine.replaceItem(at: "docs/inner.zip", in: outer, with: copy)

        let outerNames = try await names(outer)
        XCTAssertTrue(outerNames.contains("docs/inner.zip"))
        let again = try await extractCopy("docs/inner.zip", from: outer)
        let innerNames = try await names(again)
        XCTAssertEqual(innerNames, ["b.txt"])
    }

    func testThreeLevelChainedUpdate() async throws {
        // l3.7z { deep.txt } in l2.zip { l3.7z } in l1.7z { a/b/l2.zip }
        let l3 = dir.appendingPathComponent("l3.7z")
        try await pack([try file("deep.txt", "old", in: dir.appendingPathComponent("s3"))], into: l3)
        let l2 = dir.appendingPathComponent("l2.zip")
        try await pack([l3], into: l2, format: .zip)
        let l1 = dir.appendingPathComponent("l1.7z")
        try await pack([l2], into: l1, folder: "a/b")
        let before = try await engine.list(archive: l1).entries.first { $0.path == "a/b/l2.zip" }?.size

        // Enter l2, then l3; edit deep.txt in l3.
        let l2Copy = try await extractCopy("a/b/l2.zip", from: l1)
        let l3Copy = try await extractCopy("l3.7z", from: l2Copy)
        let editRoot = dir.appendingPathComponent("edit", isDirectory: true)
        _ = try file("deep.txt", "new and longer content", in: editRoot)
        try await engine.update(archive: l3Copy, root: editRoot, relativePaths: ["deep.txt"])

        // Leave l3 (write into l2 copy), then leave l2 (write into l1): one step per level.
        try await engine.replaceItem(at: "l3.7z", in: l2Copy, with: l3Copy)
        try await engine.replaceItem(at: "a/b/l2.zip", in: l1, with: l2Copy)

        let after = try await engine.list(archive: l1).entries.first { $0.path == "a/b/l2.zip" }?.size
        XCTAssertNotEqual(before, after)
        let l2Again = try await extractCopy("a/b/l2.zip", from: l1)
        let l3Again = try await extractCopy("l3.7z", from: l2Again)
        let deep = try await extractCopy("deep.txt", from: l3Again)
        XCTAssertEqual(try String(contentsOf: deep, encoding: .utf8), "new and longer content")
    }

    func testChainedUpdateKeepsEncryptedParentEncrypted() async throws {
        let inner = dir.appendingPathComponent("inner.7z")
        try await pack([try file("a.txt", "one", in: dir.appendingPathComponent("s1"))], into: inner)
        let outer = dir.appendingPathComponent("outer.7z")
        var o = AddOptions(format: .sevenZip)
        o.password = "pw"
        o.encryptFileNames = true
        try await engine.add(files: [inner], to: outer, options: o)

        let out = dir.appendingPathComponent("x", isDirectory: true)
        try await engine.extract(archive: outer, items: ["inner.7z"], to: out, overwrite: .overwrite, password: "pw")
        let copy = out.appendingPathComponent("inner.7z")
        try await engine.add(files: [try file("b.txt", "two", in: dir.appendingPathComponent("s2"))], to: copy,
                             options: AddOptions(format: .sevenZip))
        try await engine.replaceItem(at: "inner.7z", in: outer, with: copy,
                                     context: UpdateContext(password: "pw", encryptHeaders: true))

        // Names still encrypted: listing without a password fails.
        do {
            _ = try await engine.list(archive: outer)
            XCTFail("expected the archive to still need a password")
        } catch {}
        let listing = try await engine.list(archive: outer, password: "pw")
        XCTAssertEqual(Set(listing.entries.map(\.path)), ["inner.7z"])
    }
}
