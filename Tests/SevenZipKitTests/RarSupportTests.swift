// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import SevenZipKit

final class RarSupportTests: XCTestCase {
    let fm = FileManager.default
    var dir: URL!

    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let vendored = repo.appendingPathComponent("Vendor/7zz")
    static let homebrew = ["/opt/homebrew/bin/7zz", "/usr/local/bin/7zz"].map(URL.init(fileURLWithPath:))
        .first { FileManager.default.isExecutableFile(atPath: $0.path) }

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("7zm-rar-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: dir)
        UserDefaults.standard.removeObject(forKey: SevenZipLocator.overrideKey)
    }

    private func makeRar(_ name: String = "test.rar") throws -> URL {
        let url = dir.appendingPathComponent(name)
        try RarFixture.make([("docs", nil), ("docs/readme.txt", "hello rar\n"), ("top.txt", "top level\n")]).write(to: url)
        return url
    }

    // MARK: Tool detection

    func testInfoParsing() {
        let homebrew = """

        7-Zip (z) 25.00 (arm64) : Copyright (c) 1999-2025 Igor Pavlov : 2025-07-05
         64-bit arm_v:8.5-A locale=en_US.UTF-8 Threads:14 OPEN_MAX:1048576, ASM

        Formats:
            ...F..................  Rar      rar r00       R a r ! 1A 07 00
            ...F..................  Rar5     rar r00       R a r ! 1A 07 01 00

        Codecs:
            ED     40202 BZip2
            ED        21 LZMA2
            EDF  6F10701 7zAES

        Hashers:
              4        1 CRC32
        """
        let h = SevenZipInfo.parse(homebrew)
        XCTAssertEqual(h.version, "25.00")
        XCTAssertFalse(h.hasRarCodec, "the Rar formats alone do not decode RAR")

        let official = homebrew.replacingOccurrences(of: "25.00", with: "25.01")
            .replacingOccurrences(of: "    ED        21 LZMA2", with: "    ED        21 LZMA2\n     D     40301 Rar1\n     D     40305 Rar5")
        let o = SevenZipInfo.parse(official)
        XCTAssertEqual(o.version, "25.01")
        XCTAssertTrue(o.hasRarCodec)

        XCTAssertNil(SevenZipInfo.parse("not 7-zip at all").version)
    }

    func testVersionCompare() {
        XCTAssertEqual(SevenZipInfo.compare("25.01", "25.00"), .orderedDescending)
        XCTAssertEqual(SevenZipInfo.compare("24.09", "25.00"), .orderedAscending)
        XCTAssertEqual(SevenZipInfo.compare("25.00", "25.00"), .orderedSame)
        XCTAssertEqual(SevenZipInfo.compare(nil, "1.0"), .orderedAscending)
    }

    func testProbeRealBinaries() throws {
        var probed = false
        if fm.isExecutableFile(atPath: Self.vendored.path) {
            XCTAssertTrue(SevenZipProbe.supportsRar(Self.vendored), "the official 7zz has the RAR codecs")
            XCTAssertNotNil(SevenZipProbe.info(for: Self.vendored)?.version)
            probed = true
        }
        if let hb = Self.homebrew {
            XCTAssertFalse(SevenZipProbe.supportsRar(hb), "Homebrew's sevenzip is built without RAR")
            probed = true
        }
        XCTAssertNil(SevenZipProbe.info(for: URL(fileURLWithPath: "/bin/echo")), "not a 7zz")
        if !probed { throw XCTSkip("no 7zz to probe") }
    }

    func testIsRarArchive() throws {
        let rar = try makeRar("no-extension.bin")
        XCTAssertTrue(RarSupport.isRarArchive(rar), "detected by signature")
        let txt = dir.appendingPathComponent("fake.rar")
        try "not a rar".write(to: txt, atomically: true, encoding: .utf8)
        XCTAssertFalse(RarSupport.isRarArchive(txt), "the signature wins over the name")
        XCTAssertTrue(RarSupport.isRarArchive(dir.appendingPathComponent("missing.r07")), "unreadable: by name")
        XCTAssertFalse(RarSupport.isRarArchive(dir.appendingPathComponent("missing.zip")))
    }

    func testPasswordOnCommandLineOnlyWithUnar() throws {
        let rar = try makeRar("p.rar")
        let txt = dir.appendingPathComponent("plain.zip")
        try "x".write(to: txt, atomically: true, encoding: .utf8)
        guard let engine = try? SevenZipEngine.located() else { throw XCTSkip("no 7zz") }
        XCTAssertFalse(engine.passesPasswordOnCommandLine(txt))
        let rarToUnar: Bool
        if case .unar? = RarSupport.tool(for: engine.executableURL), !SevenZipProbe.supportsRar(engine.executableURL) {
            rarToUnar = true
        } else {
            rarToUnar = false
        }
        // Only RARs that this 7zz can't read and unar reads.
        XCTAssertEqual(engine.passesPasswordOnCommandLine(rar), rarToUnar)
    }

    func testCustomOfficial7zzIsFoundAndPreferred() throws {
        guard fm.isExecutableFile(atPath: Self.vendored.path) else { throw XCTSkip("Vendor/7zz missing (Tools/fetch_7zz.sh)") }
        UserDefaults.standard.set(Self.vendored.path, forKey: SevenZipLocator.overrideKey)
        let found = RarSupport.findRarCapableSevenZip(excluding: Self.homebrew)
        XCTAssertNotNil(found)
        XCTAssertTrue(found?.info.hasRarCodec ?? false)
        XCTAssertEqual(SevenZipLocator.locate()?.path, Self.vendored.path, "a chosen 7zz is used for everything")
        if let hb = Self.homebrew {
            XCTAssertNotNil(RarSupport.tool(for: hb))
            XCTAssertNil(RarSupport.tool(for: Self.vendored), "nothing extra needed")
        }
    }

    // MARK: Routing (Homebrew 7zz + official 7zz for RAR)

    func testRarReadsGoToRarCapable7zz() async throws {
        guard let hb = Self.homebrew, !SevenZipProbe.supportsRar(hb) else { throw XCTSkip("no Homebrew 7zz without RAR") }
        guard fm.isExecutableFile(atPath: Self.vendored.path) else { throw XCTSkip("Vendor/7zz missing") }
        UserDefaults.standard.set(Self.vendored.path, forKey: SevenZipLocator.overrideKey)
        let engine = SevenZipEngine(executableURL: hb)
        let rar = try makeRar()
        guard case .sevenZip(let other) = try engine.readRoute(rar) else { return XCTFail("expected the official 7zz") }
        XCTAssertEqual(other.executableURL.path, Self.vendored.path)

        let listing = try await engine.list(archive: rar)
        XCTAssertEqual(listing.type, "Rar")
        XCTAssertEqual(Set(listing.entries.map(\.path)), ["docs", "docs/readme.txt", "top.txt"])
        XCTAssertFalse(listing.isUpdatable)

        let out = dir.appendingPathComponent("out")
        try await engine.extract(archive: rar, items: ["docs"], to: out)
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("docs/readme.txt"), encoding: .utf8), "hello rar\n")
        XCTAssertFalse(fm.fileExists(atPath: out.appendingPathComponent("top.txt").path))

        let report = try await engine.testReport(archive: rar)
        XCTAssertTrue(report.isOK, "\(report.errors)")

        // Non-RAR archives stay with the primary 7zz.
        let zip = dir.appendingPathComponent("a.zip")
        try await engine.add(files: [out.appendingPathComponent("docs")], to: zip, options: AddOptions(format: .zip))
        guard case .this = try engine.readRoute(zip) else { return XCTFail("zip must not be rerouted") }
    }

    // MARK: lsar JSON

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: Self.repo.appendingPathComponent("Tests/SevenZipKitTests/Fixtures/\(name)"))
    }

    func testLsarJSONParsing() throws {
        let archive = dir.appendingPathComponent("test.rar")
        try Data(count: 1234).write(to: archive)
        let r = try LsarParser.parse(try fixture("lsar-rar5.json"), archive: archive, passwordGiven: false)
        let l = r.listing
        XCTAssertEqual(l.type, "Rar5")
        XCTAssertEqual(l.property("Physical Size"), "1234")
        XCTAssertEqual(l.property("Volumes"), "2")
        XCTAssertEqual(l.property("Solid"), "+")
        XCTAssertFalse(l.isUpdatable)
        XCTAssertEqual(l.entries.map(\.path), ["docs", "docs/readme.txt", "secret/zażółć.bin", "top.txt"],
                       "the resource fork is not an item")
        XCTAssertEqual(r.items.map(\.index), [0, 1, 3, 4])

        let docs = l.entries[0]
        XCTAssertTrue(docs.isDirectory)
        XCTAssertEqual(docs.attributes, "D drwxr-xr-x")
        let readme = l.entries[1]
        XCTAssertFalse(readme.isDirectory)
        XCTAssertEqual(readme.size, 10)
        XCTAssertEqual(readme.packedSize, 8)
        XCTAssertEqual(readme.method, "Normal")
        XCTAssertEqual(readme.modified, Date(timeIntervalSince1970: 1_714_551_630))
        XCTAssertEqual(readme.attributes, "A -rw-r--r--")
        XCTAssertFalse(readme.encrypted)
        let secret = l.entries[2]
        XCTAssertTrue(secret.encrypted, "1 counts as true")
        XCTAssertEqual(secret.size, 4096)
        XCTAssertNil(l.entries[3].modified)

        // Tree: implicit folder "secret", aggregated sizes.
        XCTAssertEqual(l.root.children.map(\.name).sorted(), ["docs", "secret", "top.txt"])
        XCTAssertEqual(l.node(at: "secret")?.size, 4096)
        XCTAssertTrue(l.node(at: "secret")?.encrypted ?? false)

        // Selection: a folder selects its contents.
        XCTAssertEqual(LsarParser.select(r.items, paths: ["docs"]).map(\.index), [0, 1])
        XCTAssertEqual(LsarParser.select(r.items, paths: ["top.txt", "secret/"]).map(\.index), [3, 4])
        XCTAssertEqual(LsarParser.select(r.items, paths: []).count, 4)

        // Test results in 7-Zip's words.
        XCTAssertEqual(r.items.last?.testResult, "wrong_checksum")
        XCTAssertEqual(LsarParser.testMessage("wrong_checksum"), "CRC failed")
        XCTAssertNil(LsarParser.testMessage("ok"))
        XCTAssertNil(LsarParser.testMessage("no_checksum"))
    }

    func testLsarErrors() throws {
        let archive = dir.appendingPathComponent("x.rar")
        let pw = Data(#"{"lsarFormatVersion": 2, "lsarError": 15}"#.utf8)
        XCTAssertThrowsError(try LsarParser.parse(pw, archive: archive, passwordGiven: false)) {
            XCTAssertEqual($0 as? SevenZipError, .passwordRequired)
        }
        XCTAssertThrowsError(try LsarParser.parse(pw, archive: archive, passwordGiven: true)) {
            XCTAssertEqual($0 as? SevenZipError, .wrongPassword(""))
        }
        let unknown = Data(#"{"lsarFormatVersion": 2, "lsarError": 0}"#.utf8)
        XCTAssertThrowsError(try LsarParser.parse(unknown, archive: archive, passwordGiven: false)) {
            guard case .cannotOpenArchive? = $0 as? SevenZipError else { return XCTFail("\($0)") }
        }
        // Truncated JSON (lsar exits early when it needs a password).
        let truncated = Data("{\n\"lsarFormatVersion\": 2,\n\"lsarContents\": [".utf8)
        XCTAssertThrowsError(try LsarParser.parse(truncated, archive: archive, passwordGiven: false))
        XCTAssertEqual(LsarParser.typeName("RAR"), "Rar")
        XCTAssertEqual(LsarParser.typeName("Zip"), "Zip")
    }

    // MARK: unar (only if installed)

    func testUnarBackend() async throws {
        guard case .unar(let unar, let lsar)? = RarSupport.findUnar() else { throw XCTSkip("unar is not installed (brew install unar)") }
        let backend = UnarBackend(unar: unar, lsar: lsar)
        let rar = try makeRar()
        let listing = try await backend.list(archive: rar, password: nil, job: nil)
        XCTAssertEqual(listing.type, "Rar")
        XCTAssertEqual(Set(listing.entries.map(\.path)), ["docs", "docs/readme.txt", "top.txt"])

        let out = dir.appendingPathComponent("out")
        let r = try await backend.extract(archive: rar, items: ["docs"], to: out, pathMode: .fullPaths,
                                          overwrite: .overwrite, password: nil, job: nil)
        XCTAssertTrue(r.output.contains("- docs/readme.txt"))
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("docs/readme.txt"), encoding: .utf8), "hello rar\n")
        XCTAssertFalse(fm.fileExists(atPath: out.appendingPathComponent("top.txt").path))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: out.path).filter { $0.hasPrefix(".7zm") }, [], "staging removed")

        // Existing file + skip keeps it; no paths flattens.
        try "mine".write(to: out.appendingPathComponent("docs/readme.txt"), atomically: true, encoding: .utf8)
        try await backend.extract(archive: rar, items: [], to: out, pathMode: .fullPaths, overwrite: .skip, password: nil, job: nil)
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("docs/readme.txt"), encoding: .utf8), "mine")
        XCTAssertTrue(fm.fileExists(atPath: out.appendingPathComponent("top.txt").path))
        let flat = dir.appendingPathComponent("flat")
        try await backend.extract(archive: rar, items: [], to: flat, pathMode: .noPaths, overwrite: .overwrite, password: nil, job: nil)
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: flat.path)), ["readme.txt", "top.txt"])

        let report = try await backend.testReport(archive: rar, items: [], password: nil, job: nil)
        XCTAssertTrue(report.isOK, "\(report.errors)")
        XCTAssertEqual(report.files, 2)
    }

    func testLocateIsCachedAndFollowsTheSetting() throws {
        let found = try XCTUnwrap(SevenZipLocator.locate())
        XCTAssertEqual(SevenZipLocator.locate(), found)
        // The path chosen in Settings wins at once, without invalidating.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("7zm-locate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("7zz")
        try FileManager.default.copyItem(at: found.resolvingSymlinksInPath(), to: copy)
        UserDefaults.standard.set(copy.path, forKey: SevenZipLocator.overrideKey)
        defer { UserDefaults.standard.removeObject(forKey: SevenZipLocator.overrideKey) }
        XCTAssertEqual(SevenZipLocator.locate()?.path, copy.path)
        UserDefaults.standard.removeObject(forKey: SevenZipLocator.overrideKey)
        XCTAssertEqual(SevenZipLocator.locate(), found)
        SevenZipLocator.invalidateCache()
        XCTAssertEqual(SevenZipLocator.locate(), found)
    }
}
