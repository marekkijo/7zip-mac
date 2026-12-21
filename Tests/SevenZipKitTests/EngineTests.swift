// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import SevenZipKit

final class StubInteraction: SevenZipInteraction {
    var passwords: [String?]
    var overwriteAnswers: [OverwriteAnswer]
    private(set) var passwordRequests = 0
    private(set) var overwriteRequests: [OverwriteRequest] = []

    init(passwords: [String?] = [], overwriteAnswers: [OverwriteAnswer] = []) {
        self.passwords = passwords
        self.overwriteAnswers = overwriteAnswers
    }

    func passwordRequested() async -> String? {
        passwordRequests += 1
        return passwords.isEmpty ? nil : passwords.removeFirst()
    }

    func overwriteRequested(_ request: OverwriteRequest) async -> OverwriteAnswer {
        overwriteRequests.append(request)
        return overwriteAnswers.isEmpty ? .no : overwriteAnswers.removeFirst()
    }
}

final class EngineTests: XCTestCase {
    var engine: SevenZipEngine!
    var dir: URL!
    var src: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        engine = try SevenZipEngine.located()
        dir = fm.temporaryDirectory.appendingPathComponent("7zm-tests-\(UUID().uuidString)", isDirectory: true)
        src = dir.appendingPathComponent("src", isDirectory: true)
        try fm.createDirectory(at: src.appendingPathComponent("sub/deeper"), withIntermediateDirectories: true)
        try "hello".write(to: src.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "world".write(to: src.appendingPathComponent("sub/b.txt"), atomically: true, encoding: .utf8)
        try "deep".write(to: src.appendingPathComponent("sub/deeper/c.txt"), atomically: true, encoding: .utf8)
        try "zażółć".write(to: src.appendingPathComponent("sub/żółw ünï.txt"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: dir)
    }

    private func makeArchive(_ name: String = "test.7z", options: AddOptions = AddOptions()) async throws -> URL {
        let url = dir.appendingPathComponent(name)
        try await engine.add(files: [src], to: url, options: options)
        XCTAssertTrue(fm.fileExists(atPath: url.path))
        return url
    }

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    // MARK: List

    func testListBuildsTree() async throws {
        let arc = try await makeArchive()
        let listing = try await engine.list(archive: arc)
        XCTAssertEqual(listing.type, "7z")
        XCTAssertEqual(listing.root.children.map(\.name), ["src"])
        let sub = try XCTUnwrap(listing.node(at: "src/sub"))
        XCTAssertTrue(sub.isDirectory)
        XCTAssertEqual(Set(sub.children.map(\.name)), ["b.txt", "deeper", "żółw ünï.txt"])
        let b = try XCTUnwrap(listing.node(at: "src/sub/b.txt"))
        XCTAssertEqual(b.size, 5)
        XCTAssertNotNil(b.crc)
        XCTAssertNotNil(b.modified)
        XCTAssertFalse(b.encrypted)
        XCTAssertEqual(listing.node(at: "src")?.fileCount, 4)
        XCTAssertEqual(listing.node(at: "src")?.folderCount, 2)
        XCTAssertEqual(listing.singleRootFolderName, "src")
        XCTAssertTrue(listing.isUpdatable)
    }

    func testListZipWithoutDirectoryEntriesCreatesImplicitFolders() async throws {
        let zip = dir.appendingPathComponent("flat.zip")
        // -r- with explicit file paths: no directory entries are stored.
        _ = try await engine.run(["a", "-tzip", "--", zip.path, "src/sub/deeper/c.txt"], cwd: dir, job: nil)
        let listing = try await engine.list(archive: zip)
        XCTAssertEqual(listing.entries.count, 1)
        let deeper = try XCTUnwrap(listing.node(at: "src/sub/deeper"))
        XCTAssertTrue(deeper.isDirectory)
        XCTAssertNil(deeper.entry)
        XCTAssertEqual(deeper.children.first?.name, "c.txt")
    }

    func testSingleStreamListAndExtract() async throws {
        let bz = dir.appendingPathComponent("a.txt.bz2")
        try await engine.add(files: [src.appendingPathComponent("a.txt")], to: bz, options: AddOptions(format: .bzip2))
        let l = try await engine.list(archive: bz)
        XCTAssertTrue(l.isSingleStream)
        XCTAssertEqual(l.root.children.map(\.name), ["a.txt"])
        let out = dir.appendingPathComponent("bzout")
        try await engine.extract(archive: bz, to: out)
        XCTAssertEqual(read(out.appendingPathComponent("a.txt")), "hello")
    }

    func testSingleStreamWriteBack() async throws {
        // 7-Zip only accepts the item under its derived name ("x.tar" for x.txz).
        for (name, format) in [("x.txz", ArchiveFormat.xz), ("y.tbz2", .bzip2), ("other.xz", .xz)] {
            let arc = dir.appendingPathComponent(name)
            try await engine.add(files: [src.appendingPathComponent("a.txt")], to: arc, options: AddOptions(format: format))
            let item = try await engine.list(archive: arc).root.children.map(\.name)
            XCTAssertEqual(item.count, 1)
            let edited = dir.appendingPathComponent("edited.txt")
            try "edited".write(to: edited, atomically: true, encoding: .utf8)
            try await engine.replaceItem(at: item[0], in: arc, with: edited)
            let out = dir.appendingPathComponent("out-\(name)")
            try await engine.extract(archive: arc, to: out)
            XCTAssertEqual(read(out.appendingPathComponent(item[0])), "edited", name)
        }
        XCTAssertEqual(SevenZipEngine.streamName(for: URL(fileURLWithPath: "/t/X.TGZ")), "X.tar")
        XCTAssertEqual(SevenZipEngine.streamName(for: URL(fileURLWithPath: "/t/a.tar.xz")), "a.tar")
    }

    func testListNonArchiveFails() async throws {
        let f = dir.appendingPathComponent("not-an-archive.7z")
        try "garbage".write(to: f, atomically: true, encoding: .utf8)
        do {
            _ = try await engine.list(archive: f)
            XCTFail("expected failure")
        } catch let e as SevenZipError {
            if case .cannotOpenArchive = e {} else { XCTFail("unexpected \(e)") }
        }
    }

    // MARK: Encryption

    func testEncryptedHeadersRequirePassword() async throws {
        var o = AddOptions()
        o.password = "secret"
        o.encryptFileNames = true
        let arc = try await makeArchive("enc.7z", options: o)

        do {
            _ = try await engine.list(archive: arc)
            XCTFail("expected passwordRequired")
        } catch let e as SevenZipError {
            XCTAssertEqual(e, .passwordRequired)
        }

        do {
            _ = try await engine.list(archive: arc, password: "nope")
            XCTFail("expected wrongPassword")
        } catch let e as SevenZipError {
            if case .wrongPassword = e {} else { XCTFail("unexpected \(e)") }
        }

        let listing = try await engine.list(archive: arc, password: "secret")
        XCTAssertNotNil(listing.node(at: "src/a.txt"))
        XCTAssertTrue(listing.node(at: "src/a.txt")!.encrypted)

        // Interactive password via stdin.
        let stub = StubInteraction(passwords: ["secret"])
        let job = JobController(interaction: stub)
        let l2 = try await engine.list(archive: arc, job: job)
        XCTAssertEqual(stub.passwordRequests, 1)
        XCTAssertNotNil(l2.node(at: "src/sub/b.txt"))
    }

    func testInteractivePasswordCancel() async throws {
        var o = AddOptions()
        o.password = "secret"
        o.encryptFileNames = true
        let arc = try await makeArchive("enc.7z", options: o)
        let stub = StubInteraction(passwords: [nil])
        do {
            _ = try await engine.list(archive: arc, job: JobController(interaction: stub))
            XCTFail("expected cancel")
        } catch let e as SevenZipError {
            XCTAssertEqual(e, .cancelled)
        }
    }

    func testExtractEncryptedFilesWithPassword() async throws {
        var o = AddOptions()
        o.password = "pw"
        let arc = try await makeArchive("encfiles.7z", options: o)
        let listing = try await engine.list(archive: arc)  // headers not encrypted
        XCTAssertTrue(listing.node(at: "src/a.txt")!.encrypted)

        let out = dir.appendingPathComponent("out")
        do {
            try await engine.extract(archive: arc, to: out, overwrite: .overwrite, password: "bad")
            XCTFail("expected wrong password")
        } catch let e as SevenZipError {
            if case .wrongPassword = e {} else { XCTFail("unexpected \(e)") }
        }
        let stub = StubInteraction(passwords: ["pw"])
        try await engine.extract(archive: arc, to: out, overwrite: .overwrite, job: JobController(interaction: stub))
        XCTAssertEqual(read(out.appendingPathComponent("src/a.txt")), "hello")
    }

    func testAddToArchiveWithEncryptedFilesKeepsThemEncrypted() async throws {
        var o = AddOptions()
        o.password = "pw"
        let arc = try await makeArchive("encadd.7z", options: o)
        let listing = try await engine.list(archive: arc)  // names readable, no password needed
        let item = try XCTUnwrap(listing.smallestEncryptedFile)

        // The archive window checks the password against one encrypted file first.
        do {
            try await engine.test(archive: arc, items: [item.archivePath], password: "bad")
            XCTFail("expected wrong password")
        } catch let e as SevenZipError {
            if case .wrongPassword = e {} else { XCTFail("unexpected \(e)") }
        }
        try await engine.test(archive: arc, items: [item.archivePath], password: "pw")

        let extra = dir.appendingPathComponent("extra.txt")
        try "extra".write(to: extra, atomically: true, encoding: .utf8)
        var add = AddOptions()
        add.password = "pw"
        add.encryptFileNames = false
        try await engine.add(files: [extra], to: arc, options: add)

        let l = try await engine.list(archive: arc)
        XCTAssertTrue(try XCTUnwrap(l.node(at: "extra.txt")).encrypted)
        let out = dir.appendingPathComponent("out")
        try await engine.extract(archive: arc, to: out, overwrite: .overwrite, password: "pw")
        XCTAssertEqual(read(out.appendingPathComponent("extra.txt")), "extra")
        XCTAssertEqual(read(out.appendingPathComponent("src/a.txt")), "hello")
    }

    func testZipPasswordRules() async throws {
        XCTAssertEqual(ZipPasswordProblem.check("zażółć", method: .zipCrypto), .notASCII)
        XCTAssertEqual(ZipPasswordProblem.check("пароль", method: .aes256), .notASCII)
        XCTAssertEqual(ZipPasswordProblem.check("日本語", method: .aes256), .notASCII)
        XCTAssertEqual(ZipPasswordProblem.check("emoji😀", method: .zipCrypto), .notASCII)
        XCTAssertEqual(ZipPasswordProblem.check("tab\tx", method: .aes256), .notASCII)
        XCTAssertEqual(ZipPasswordProblem.check(String(repeating: "x", count: 100), method: .aes256), .tooLong)

        // Every password the check accepts works with 7zz.
        let accepted: [(String, EncryptionMethod)] = [
            (" Plain ~!#$%^&*()[]{}<>?/\\|'\"`;:,.=+-_ 7", .aes256),
            (" Plain ~!#$%^&*()[]{}<>?/\\|'\"`;:,.=+-_ 7", .zipCrypto),
            (String(repeating: "x", count: 99), .aes256),
            (String(repeating: "x", count: 300), .zipCrypto),
        ]
        for (i, (pw, method)) in accepted.enumerated() {
            XCTAssertNil(ZipPasswordProblem.check(pw, method: method))
            var o = AddOptions(format: .zip)
            o.password = pw
            o.encryptionMethod = method
            let arc = try await makeArchive("ok\(i).zip", options: o)
            let r = try await engine.test(archive: arc, password: pw)
            XCTAssertEqual(r.exitCode, 0, "\(method) \(pw.count)")
        }

        // A rejected one fails before 7zz runs, with a readable message.
        var bad = AddOptions(format: .zip)
        bad.password = "zażółć"
        do {
            _ = try await makeArchive("bad.zip", options: bad)
            XCTFail("expected failure")
        } catch let e as SevenZipError {
            XCTAssertEqual(e, .failed(code: 7, message: ZipPasswordProblem.notASCII.message))
        }

        // 7z takes any password.
        var s = AddOptions()
        s.password = "zażółć пароль 日本語 😀\t"
        let arc = try await makeArchive("any.7z", options: s)
        let r = try await engine.test(archive: arc, password: s.password)
        XCTAssertEqual(r.exitCode, 0)
    }

    func testZipAESEncryption() async throws {
        var o = AddOptions(format: .zip)
        o.password = "pw"
        o.encryptionMethod = .aes256
        let arc = try await makeArchive("aes.zip", options: o)
        let listing = try await engine.list(archive: arc)
        let a = try XCTUnwrap(listing.node(at: "src/a.txt"))
        XCTAssertTrue(a.encrypted)
        XCTAssertTrue(a.method?.contains("AES") ?? false, a.method ?? "")
        let r = try await engine.test(archive: arc, password: "pw")
        XCTAssertEqual(r.exitCode, 0)
    }

    // MARK: Extract

    func testExtractAllAndSelected() async throws {
        let arc = try await makeArchive()
        let out = dir.appendingPathComponent("out")
        try await engine.extract(archive: arc, to: out)
        XCTAssertEqual(read(out.appendingPathComponent("src/sub/deeper/c.txt")), "deep")
        XCTAssertEqual(read(out.appendingPathComponent("src/sub/żółw ünï.txt")), "zażółć")

        let out2 = dir.appendingPathComponent("out2")
        try await engine.extract(archive: arc, items: ["src/sub"], to: out2)
        XCTAssertTrue(fm.fileExists(atPath: out2.appendingPathComponent("src/sub/deeper/c.txt").path))
        XCTAssertFalse(fm.fileExists(atPath: out2.appendingPathComponent("src/a.txt").path))

        let out3 = dir.appendingPathComponent("out3")
        try await engine.extract(archive: arc, items: ["src/sub"], to: out3, pathMode: .noPaths)
        XCTAssertEqual(read(out3.appendingPathComponent("c.txt")), "deep")
        XCTAssertEqual(read(out3.appendingPathComponent("b.txt")), "world")
    }

    func testExtractRelativeFromSubfolder() async throws {
        let arc = try await makeArchive()
        let out = dir.appendingPathComponent("rel")
        try await engine.extractRelative(archive: arc, items: ["src/sub/deeper", "src/sub/b.txt"],
                                         baseFolder: "src/sub", to: out, overwrite: .overwrite)
        XCTAssertEqual(read(out.appendingPathComponent("deeper/c.txt")), "deep")
        XCTAssertEqual(read(out.appendingPathComponent("b.txt")), "world")
        let leftovers = try fm.contentsOfDirectory(atPath: out.path).filter { $0.hasPrefix(".7zm") }
        XCTAssertTrue(leftovers.isEmpty)

        // Second run with skip keeps the modified file.
        try "changed".write(to: out.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        try await engine.extractRelative(archive: arc, items: ["src/sub/b.txt"], baseFolder: "src/sub", to: out, overwrite: .skip)
        XCTAssertEqual(read(out.appendingPathComponent("b.txt")), "changed")
        try await engine.extractRelative(archive: arc, items: ["src/sub/b.txt"], baseFolder: "src/sub", to: out, overwrite: .renameExtracted)
        XCTAssertEqual(read(out.appendingPathComponent("b_1.txt")), "world")
        let stub = StubInteraction(overwriteAnswers: [.yes])
        try await engine.extractRelative(archive: arc, items: ["src/sub/b.txt"], baseFolder: "src/sub", to: out,
                                         overwrite: .ask, job: JobController(interaction: stub))
        XCTAssertEqual(stub.overwriteRequests.count, 1)
        XCTAssertEqual(read(out.appendingPathComponent("b.txt")), "world")
    }

    func testOverwriteModes() async throws {
        let arc = try await makeArchive()
        let out = dir.appendingPathComponent("ow")
        try await engine.extract(archive: arc, to: out)
        let a = out.appendingPathComponent("src/a.txt")

        try "local".write(to: a, atomically: true, encoding: .utf8)
        try await engine.extract(archive: arc, to: out, overwrite: .skip)
        XCTAssertEqual(read(a), "local")

        try await engine.extract(archive: arc, items: ["src/a.txt"], to: out, overwrite: .renameExtracted)
        XCTAssertEqual(read(a), "local")
        XCTAssertEqual(read(out.appendingPathComponent("src/a_1.txt")), "hello")

        try await engine.extract(archive: arc, items: ["src/a.txt"], to: out, overwrite: .renameExisting)
        XCTAssertEqual(read(a), "hello")
        XCTAssertEqual(read(out.appendingPathComponent("src/a_2.txt")), "local")

        try "local".write(to: a, atomically: true, encoding: .utf8)
        try await engine.extract(archive: arc, items: ["src/a.txt"], to: out, overwrite: .overwrite)
        XCTAssertEqual(read(a), "hello")
    }

    func testSnapshotFindsAutoRenamedFiles() async throws {
        let arc = try await makeArchive()
        let out = dir.appendingPathComponent("snap")
        try await engine.extract(archive: arc, to: out)
        let base = out.appendingPathComponent("src")
        func names(_ urls: [URL]) -> Set<String> {
            Set(urls.map { String($0.path.dropFirst(out.path.count + 1)) })
        }

        // Auto rename: only the new copy is reported, not the file 7zz reported (-bb1).
        var snap = FolderSnapshot(of: out, names: ["src"])
        try await engine.extract(archive: arc, items: ["src/a.txt"], to: out, overwrite: .renameExtracted)
        XCTAssertEqual(names(snap.changes()), ["src/a_1.txt"])

        // Rename existing: the new file, not the moved old one.
        snap = FolderSnapshot(of: out, names: ["src"])
        try await engine.extract(archive: arc, items: ["src/a.txt"], to: out, overwrite: .renameExisting)
        XCTAssertEqual(names(snap.changes()), ["src/a.txt"])

        // Overwrite, a new folder, and the same through FileMerger (extractRelative).
        snap = FolderSnapshot(of: out, names: ["src"])
        try await engine.extract(archive: arc, items: ["src/sub/b.txt"], to: out, overwrite: .overwrite)
        try fm.removeItem(at: base.appendingPathComponent("sub/deeper"))
        try await engine.extract(archive: arc, items: ["src/sub/deeper"], to: out, overwrite: .overwrite)
        XCTAssertEqual(names(snap.changes()), ["src/sub/b.txt", "src/sub/deeper", "src/sub/deeper/c.txt"])

        snap = FolderSnapshot(of: base, names: ["a.txt"])
        try await engine.extractRelative(archive: arc, items: ["src/a.txt"], baseFolder: "src", to: base,
                                         overwrite: .renameExtracted)
        XCTAssertEqual(snap.changes().map(\.lastPathComponent), ["a_3.txt"])
    }

    func testOverwriteAskInteractive() async throws {
        let arc = try await makeArchive()
        let out = dir.appendingPathComponent("ask")
        try await engine.extract(archive: arc, to: out)
        try "local-a".write(to: out.appendingPathComponent("src/a.txt"), atomically: true, encoding: .utf8)
        try "local-b".write(to: out.appendingPathComponent("src/sub/b.txt"), atomically: true, encoding: .utf8)

        // Answer "no" for the first conflict, then "yes to all".
        let stub = StubInteraction(overwriteAnswers: [.no, .yesToAll])
        try await engine.extract(archive: arc, items: ["src/a.txt", "src/sub/b.txt"], to: out,
                                 overwrite: .ask, job: JobController(interaction: stub))
        XCTAssertEqual(stub.overwriteRequests.count, 2)
        XCTAssertFalse(stub.overwriteRequests[0].existingPath.isEmpty)
        XCTAssertFalse(stub.overwriteRequests[0].newPath.isEmpty)
        let contents = [read(out.appendingPathComponent("src/a.txt")), read(out.appendingPathComponent("src/sub/b.txt"))]
        XCTAssertEqual(contents.filter { $0?.hasPrefix("local") == true }.count, 1)

        // Quit cancels the operation.
        try "local-a".write(to: out.appendingPathComponent("src/a.txt"), atomically: true, encoding: .utf8)
        let quit = StubInteraction(overwriteAnswers: [.cancel])
        do {
            try await engine.extract(archive: arc, items: ["src/a.txt"], to: out, overwrite: .ask,
                                     job: JobController(interaction: quit))
            XCTFail("expected cancel")
        } catch let e as SevenZipError {
            XCTAssertEqual(e, .cancelled)
        }
    }

    // MARK: Add

    func testAllFormatsAndMethods() async throws {
        for format in ArchiveFormat.allCases {
            let methods: [CompressionMethod?] = format.methods.isEmpty ? [nil] : format.methods
            for method in methods {
                var o = AddOptions(format: format)
                o.method = method
                o.level = 7
                if let method {
                    o.dictionarySize = method.dictionarySizes.first
                    o.wordSize = method.wordSizes.first
                }
                if format == .sevenZip { o.solidBlock = .bytes(16 << 20) }
                if format.supportsThreads { o.threads = 2 }
                let name = "f-\(format.rawValue)-\(method?.rawValue ?? "none").\(format.fileExtension)"
                let url = dir.appendingPathComponent(name)
                let input: [URL] = format.isSingleFile ? [src.appendingPathComponent("a.txt")] : [src!]
                try await engine.add(files: input, to: url, options: o)
                let r = try await engine.test(archive: url)
                XCTAssertEqual(r.exitCode, 0, name)
                let l = try await engine.list(archive: url)
                XCTAssertFalse(l.entries.isEmpty, name)
            }
        }
    }

    func testLevelZeroAndPerExtensionSolid() async throws {
        var o = AddOptions()
        o.level = 0
        let a = try await makeArchive("store.7z", options: o)
        let l = try await engine.list(archive: a)
        XCTAssertEqual(l.node(at: "src/a.txt")?.method, "Copy")

        var o2 = AddOptions()
        o2.level = 9
        o2.solidBlock = .perExtension
        o2.threads = 1
        _ = try await makeArchive("ultra.7z", options: o2)
        var o3 = AddOptions()
        o3.solidBlock = .off
        o3.extraParameters = "-mf=off -mtc=on"
        _ = try await makeArchive("nonsolid.7z", options: o3)
    }

    func testVolumes() async throws {
        let big = src.appendingPathComponent("big.bin")
        var bytes = [UInt8](repeating: 0, count: 300_000)
        for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        try Data(bytes).write(to: big)
        var o = AddOptions()
        o.level = 0
        o.volumeSize = 100_000
        let url = dir.appendingPathComponent("vol.7z")
        try await engine.add(files: [src], to: url, options: o)
        XCTAssertTrue(fm.fileExists(atPath: url.path + ".001"))
        XCTAssertTrue(fm.fileExists(atPath: url.path + ".003"))
        let listing = try await engine.list(archive: URL(fileURLWithPath: url.path + ".001"))
        XCTAssertNotNil(listing.node(at: "src/big.bin"))
    }

    func testUpdateModesAndDeleteAfter() async throws {
        let arc = try await makeArchive()
        let newFile = src.appendingPathComponent("new.txt")
        try "new".write(to: newFile, atomically: true, encoding: .utf8)

        // Freshen does not add new files.
        var fresh = AddOptions()
        fresh.updateMode = .freshen
        try await engine.add(files: [src], to: arc, options: fresh)
        var l = try await engine.list(archive: arc)
        XCTAssertNil(l.node(at: "src/new.txt"))

        // Update adds new files.
        var upd = AddOptions()
        upd.updateMode = .updateAndAdd
        try await engine.add(files: [src], to: arc, options: upd)
        l = try await engine.list(archive: arc)
        XCTAssertNotNil(l.node(at: "src/new.txt"))

        // Synchronize removes files missing on disk.
        try fm.removeItem(at: newFile)
        var sync = AddOptions()
        sync.updateMode = .synchronize
        try await engine.add(files: [src], to: arc, options: sync)
        l = try await engine.list(archive: arc)
        XCTAssertNil(l.node(at: "src/new.txt"))

        // Delete after compression.
        let tmp = dir.appendingPathComponent("todelete.txt")
        try "x".write(to: tmp, atomically: true, encoding: .utf8)
        var del = AddOptions()
        del.deleteAfterCompression = true
        try await engine.add(files: [tmp], to: dir.appendingPathComponent("del.7z"), options: del)
        XCTAssertFalse(fm.fileExists(atPath: tmp.path))
    }

    func testAddIntoSubfolderAndFromMultipleParents() async throws {
        let arc = try await makeArchive()
        let extra = dir.appendingPathComponent("extra", isDirectory: true)
        try fm.createDirectory(at: extra.appendingPathComponent("inner"), withIntermediateDirectories: true)
        try "e".write(to: extra.appendingPathComponent("inner/e.txt"), atomically: true, encoding: .utf8)
        let other = dir.appendingPathComponent("other.txt")
        try "o".write(to: other, atomically: true, encoding: .utf8)

        try await engine.add(files: [extra, other], to: arc, options: AddOptions(), intoFolder: "src/sub")
        let l = try await engine.list(archive: arc)
        XCTAssertNotNil(l.node(at: "src/sub/extra/inner/e.txt"))
        XCTAssertNotNil(l.node(at: "src/sub/other.txt"))
        XCTAssertEqual(l.node(at: "src/sub/other.txt")?.size, 1)

        // Different parent directories at root level.
        let arc2 = dir.appendingPathComponent("multi.7z")
        try await engine.add(files: [src.appendingPathComponent("a.txt"), other], to: arc2, options: AddOptions())
        let l2 = try await engine.list(archive: arc2)
        XCTAssertEqual(Set(l2.root.children.map(\.name)), ["a.txt", "other.txt"])
    }

    // MARK: "./" paths (tar cf x.tar .)

    private func makeDotTar() throws -> URL {
        let tar = dir.appendingPathComponent("dot.tar")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        // Without xattrs: 7zz can't update tars with macOS pax xattr headers.
        p.arguments = ["--no-xattrs", "-cf", tar.path, "."]
        p.currentDirectoryURL = src
        p.environment = ["COPYFILE_DISABLE": "1"]
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        return tar
    }

    func testDotSlashPaths() async throws {
        let tar = try makeDotTar()
        var l = try await engine.list(archive: tar)
        XCTAssertNil(l.root.child(named: "."))
        XCTAssertEqual(Set(l.root.children.map(\.name)), ["a.txt", "sub"])
        let b = try XCTUnwrap(l.node(at: "sub/b.txt"))
        XCTAssertEqual(b.archivePath, "./sub/b.txt")
        XCTAssertEqual(l.node(at: "sub")?.archivePath, "./sub")

        let out = dir.appendingPathComponent("out")
        try await engine.extract(archive: tar, items: [b.archivePath], to: out)
        XCTAssertEqual(read(out.appendingPathComponent("sub/b.txt")), "world")

        let rel = dir.appendingPathComponent("rel")
        try await engine.extractRelative(archive: tar, items: [b.archivePath], baseFolder: "sub", to: rel)
        XCTAssertEqual(read(rel.appendingPathComponent("b.txt")), "world")

        // Write back an edited file: one entry, raw name kept.
        let root = dir.appendingPathComponent("edit", isDirectory: true)
        try fm.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try "edited".write(to: root.appendingPathComponent("sub/b.txt"), atomically: true, encoding: .utf8)
        try await engine.update(archive: tar, root: root, relativePaths: ["sub/b.txt"], archivePaths: ["./sub/b.txt"])
        l = try await engine.list(archive: tar)
        XCTAssertEqual(l.entries.filter { $0.path == "sub/b.txt" }.map(\.archivePath), ["./sub/b.txt"])
        let check = dir.appendingPathComponent("check")
        try await engine.extract(archive: tar, items: ["./sub/b.txt"], to: check)
        XCTAssertEqual(read(check.appendingPathComponent("sub/b.txt")), "edited")

        try await engine.rename(item: "./a.txt", to: "./renamed.txt", in: tar)
        l = try await engine.list(archive: tar)
        XCTAssertNil(l.node(at: "a.txt"))
        XCTAssertEqual(l.node(at: "renamed.txt")?.archivePath, "./renamed.txt")

        try await engine.delete(items: ["./renamed.txt", "./sub/deeper"], from: tar)
        l = try await engine.list(archive: tar)
        XCTAssertNil(l.node(at: "renamed.txt"))
        XCTAssertNil(l.node(at: "sub/deeper"))
        XCTAssertNotNil(l.node(at: "sub/b.txt"))
    }

    func testStoredSourcesAfterFreshen() async throws {
        let arc = try await makeArchive()
        let extra = dir.appendingPathComponent("extra.txt")
        try "extra".write(to: extra, atomically: true, encoding: .utf8)
        var o = AddOptions()
        o.updateMode = .freshen
        try await engine.add(files: [src, extra], to: arc, options: o)
        var l = try await engine.list(archive: arc)
        XCTAssertEqual(l.storedSources([src, extra], pathMode: .relative), [src])

        // A new file in the folder is skipped by Freshen: the folder is not fully stored.
        try "new".write(to: src.appendingPathComponent("sub/new.txt"), atomically: true, encoding: .utf8)
        try await engine.add(files: [src], to: arc, options: o)
        l = try await engine.list(archive: arc)
        XCTAssertNil(l.node(at: "src/sub/new.txt"))
        XCTAssertEqual(l.storedSources([src], pathMode: .relative), [])

        var abs = AddOptions()
        abs.pathMode = .absolute
        let arc2 = dir.appendingPathComponent("abs.7z")
        try await engine.add(files: [src, extra], to: arc2, options: abs)
        l = try await engine.list(archive: arc2)
        XCTAssertEqual(l.storedSources([src, extra], pathMode: .absolute), [src, extra])

        var full = AddOptions()
        full.pathMode = .full
        let arc3 = dir.appendingPathComponent("full.7z")
        try await engine.add(files: [src, extra], to: arc3, options: full)
        l = try await engine.list(archive: arc3)
        XCTAssertEqual(l.storedSources([src, extra], pathMode: .full), [src, extra])
    }

    func testZipComment() async throws {
        try XCTSkipUnless(ZipComment.isAvailable)
        let zip = try await makeArchive("comment.zip", options: AddOptions(format: .zip))
        try await ZipComment.write("First line\r\nSecond line ąę\n", to: zip)
        var l = try await engine.list(archive: zip)
        XCTAssertEqual(l.property("Comment"), "First line\nSecond line ąę")
        XCTAssertNotNil(l.node(at: "src/sub/b.txt"))

        // Replace an existing comment, then clear it.
        try await ZipComment.write("Short", to: zip)
        l = try await engine.list(archive: zip)
        XCTAssertEqual(l.property("Comment"), "Short")
        try await ZipComment.write("", to: zip)
        l = try await engine.list(archive: zip)
        XCTAssertNil(l.property("Comment").flatMap { $0.isEmpty ? nil : $0 })

        // An AES-256 zip stays encrypted and intact.
        var o = AddOptions(format: .zip)
        o.password = "pw"
        o.encryptionMethod = .aes256
        let aes = try await makeArchive("aes-comment.zip", options: o)
        try await ZipComment.write("Encrypted", to: aes)
        l = try await engine.list(archive: aes, password: "pw")
        XCTAssertEqual(l.property("Comment"), "Encrypted")
        XCTAssertTrue(l.entries.filter { !$0.isDirectory }.allSatisfy { $0.method?.contains("AES-256") == true })
        let r = try await engine.test(archive: aes, password: "pw")
        XCTAssertEqual(r.exitCode, 0)

        let long = String(repeating: "x", count: ZipComment.maxLength + 1)
        do {
            try await ZipComment.write(long, to: zip)
            XCTFail("expected failure")
        } catch {}
    }

    func testZipKeepsAESOnUpdate() async throws {
        var o = AddOptions(format: .zip)
        o.password = "pw"
        o.encryptionMethod = .aes256
        let zip = try await makeArchive("aes.zip", options: o)
        var l = try await engine.list(archive: zip)
        XCTAssertEqual(l.zipEncryption, .aes256)

        // Adding files the way the archive window does: last Add dialog options, ZipCrypto by default.
        let extra = dir.appendingPathComponent("extra.txt")
        try "extra".write(to: extra, atomically: true, encoding: .utf8)
        var add = AddOptions(format: .zip)
        XCTAssertEqual(add.encryptionMethod, .zipCrypto)
        add.password = "pw"
        add.encryptionMethod = l.zipEncryption ?? add.encryptionMethod
        try await engine.add(files: [extra], to: zip, options: add)

        let root = dir.appendingPathComponent("edit", isDirectory: true)
        try await engine.extract(archive: zip, items: ["src/a.txt"], to: root, password: "pw")
        try "edited".write(to: root.appendingPathComponent("src/a.txt"), atomically: true, encoding: .utf8)
        try await engine.update(archive: zip, root: root, relativePaths: ["src/a.txt"],
                                context: UpdateContext(password: "pw", zipEncryption: l.zipEncryption))
        l = try await engine.list(archive: zip, password: "pw")
        let methods = l.entries.filter { !$0.isDirectory }.map { $0.method ?? "" }
        XCTAssertFalse(methods.isEmpty)
        XCTAssertTrue(methods.allSatisfy { $0.contains("AES-256") }, "\(methods)")

        var zc = AddOptions(format: .zip)
        let plain = try await engine.list(archive: try await makeArchive("plain.zip", options: zc))
        XCTAssertNil(plain.zipEncryption)
        zc.password = "pw"
        let crypto = try await engine.list(archive: try await makeArchive("zc.zip", options: zc))
        XCTAssertEqual(crypto.zipEncryption, .zipCrypto)
        XCTAssertEqual(UpdateContext(password: "pw", zipEncryption: .aes256).switches, ["-p", "-mem=AES256"])
        XCTAssertEqual(UpdateContext(zipEncryption: .aes256).switches, [])
    }

    func testPasswordNotOnCommandLine() async throws {
        XCTAssertEqual(UpdateContext(password: "pw", encryptHeaders: true).switches, ["-p", "-mhe=on"])
        var o = AddOptions()
        o.password = "s3cret"
        o.encryptFileNames = true
        XCTAssertFalse(o.switches().contains { $0.contains("s3cret") })
        let arc = try await makeArchive("pw.7z", options: o)
        // Known password, no interaction: answered on the prompt.
        let ctx = UpdateContext(password: "s3cret", encryptHeaders: true)
        try await engine.rename(item: "src/a.txt", to: "src/z.txt", in: arc, context: ctx)
        try await engine.delete(items: ["src/sub/deeper"], from: arc, context: ctx)
        let l = try await engine.list(archive: arc, password: "s3cret")
        XCTAssertNotNil(l.node(at: "src/z.txt"))
        XCTAssertNil(l.node(at: "src/sub/deeper"))
        let r = try await engine.test(archive: arc, password: "s3cret")
        XCTAssertEqual(r.exitCode, 0)
        do {
            _ = try await engine.test(archive: arc, password: "wrong")
            XCTFail("expected wrongPassword")
        } catch let e as SevenZipError {
            if case .wrongPassword = e {} else { XCTFail("unexpected \(e)") }
        }
        // With an interaction too, a wrong known password ends as wrongPassword
        // (the caller asks again), not as a second prompt.
        let stub = StubInteraction(passwords: ["s3cret"])
        do {
            try await engine.extract(archive: arc, to: dir.appendingPathComponent("pwout"), overwrite: .overwrite,
                                     password: "wrong", job: JobController(interaction: stub))
            XCTFail("expected wrongPassword")
        } catch let e as SevenZipError {
            if case .wrongPassword = e {} else { XCTFail("unexpected \(e)") }
        }
        XCTAssertEqual(stub.passwordRequests, 0)
    }

    func testAddWithFullPathnames() async throws {
        let file = src.appendingPathComponent("a.txt")
        let arc = dir.appendingPathComponent("full.7z")
        var o = AddOptions()
        o.pathMode = .full
        try await engine.add(files: [file], to: arc, options: o)
        let l = try await engine.list(archive: arc)
        XCTAssertNotNil(l.node(at: String(file.path.drop { $0 == "/" })))
    }

    func testAddSkipsMacJunk() async throws {
        let folder = dir.appendingPathComponent("junk", isDirectory: true)
        try fm.createDirectory(at: folder.appendingPathComponent("__MACOSX"), withIntermediateDirectories: true)
        try fm.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        for name in ["keep.txt", ".DS_Store", "._keep.txt", "Icon\r", "sub/.DS_Store", "sub/.hidden", "__MACOSX/x"] {
            try "j".write(to: folder.appendingPathComponent(name), atomically: false, encoding: .utf8)
        }
        for format in [ArchiveFormat.sevenZip, .zip] {
            let arc = dir.appendingPathComponent("junk.\(format.fileExtension)")
            var o = AddOptions(format: format)
            o.excludedJunk = MacJunk.allCases
            try await engine.add(files: [folder], to: arc, options: o)
            let names = Set(try await engine.list(archive: arc).entries.map(\.path))
            XCTAssertEqual(names, ["junk", "junk/keep.txt", "junk/sub", "junk/sub/.hidden"], format.rawValue)
        }
        // Nothing skipped without the option.
        let all = dir.appendingPathComponent("all.7z")
        try await engine.add(files: [folder], to: all, options: AddOptions())
        let allCount = try await engine.list(archive: all).entries.count
        XCTAssertEqual(allCount, 10)
    }

    // MARK: Modify

    func testDeleteRenameCreateFolderUpdate() async throws {
        let arc = try await makeArchive()
        try await engine.delete(items: ["src/sub/deeper"], from: arc)
        var l = try await engine.list(archive: arc)
        XCTAssertNil(l.node(at: "src/sub/deeper"))
        XCTAssertNotNil(l.node(at: "src/sub/b.txt"))

        try await engine.rename(item: "src/sub", to: "src/renamed", in: arc)
        l = try await engine.list(archive: arc)
        XCTAssertNil(l.node(at: "src/sub"))
        XCTAssertNotNil(l.node(at: "src/renamed/b.txt"))

        try await engine.createFolder(named: "src/New Folder", in: arc)
        l = try await engine.list(archive: arc)
        XCTAssertTrue(l.node(at: "src/New Folder")?.isDirectory ?? false)

        // Write back an edited file.
        let root = dir.appendingPathComponent("edit", isDirectory: true)
        try await engine.extract(archive: arc, items: ["src/a.txt"], to: root)
        try "edited!".write(to: root.appendingPathComponent("src/a.txt"), atomically: true, encoding: .utf8)
        try await engine.update(archive: arc, root: root, relativePaths: ["src/a.txt"])
        let out = dir.appendingPathComponent("check")
        try await engine.extract(archive: arc, items: ["src/a.txt"], to: out)
        XCTAssertEqual(read(out.appendingPathComponent("src/a.txt")), "edited!")
    }

    func testModifyEncryptedHeaderArchiveKeepsEncryption() async throws {
        var o = AddOptions()
        o.password = "pw"
        o.encryptFileNames = true
        let arc = try await makeArchive("ench.7z", options: o)
        let ctx = UpdateContext(password: "pw", encryptHeaders: true)
        try await engine.delete(items: ["src/a.txt"], from: arc, context: ctx)
        do {
            _ = try await engine.list(archive: arc)
            XCTFail("headers should still be encrypted")
        } catch let e as SevenZipError {
            XCTAssertEqual(e, .passwordRequired)
        }
        let l = try await engine.list(archive: arc, password: "pw")
        XCTAssertNil(l.node(at: "src/a.txt"))
        XCTAssertNotNil(l.node(at: "src/sub/b.txt"))
    }

    func testTestDetectsCorruption() async throws {
        let big = src.appendingPathComponent("big.txt")
        try String(repeating: "lorem ipsum dolor sit amet ", count: 20000).write(to: big, atomically: true, encoding: .utf8)
        var o = AddOptions(format: .zip)
        o.level = 1
        let arc = try await makeArchive("c.zip", options: o)
        let ok = try await engine.test(archive: arc)
        XCTAssertEqual(ok.exitCode, 0)
        // Corrupt a byte in the middle of the data.
        var data = try Data(contentsOf: arc)
        let mid = data.count / 2
        data[mid] ^= 0xFF
        data[mid + 1] ^= 0xFF
        try data.write(to: arc)
        do {
            _ = try await engine.test(archive: arc)
            XCTFail("expected failure")
        } catch is SevenZipError {
            // ok
        }
    }

    // MARK: Progress / cancel / pause

    private func makeBigSource() throws -> URL {
        let bigDir = dir.appendingPathComponent("bigsrc", isDirectory: true)
        try fm.createDirectory(at: bigDir, withIntermediateDirectories: true)
        let f = bigDir.appendingPathComponent("random.bin")
        fm.createFile(atPath: f.path, contents: nil)
        let out = try FileHandle(forWritingTo: f)
        let rnd = try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/urandom"))
        for _ in 0..<64 { out.write(rnd.readData(ofLength: 1 << 20)) }
        try out.close()
        try rnd.close()
        return bigDir
    }

    func testProgressIsReported() async throws {
        let big = try makeBigSource()
        var o = AddOptions()
        o.level = 5
        o.threads = 1
        let url = dir.appendingPathComponent("big.7z")
        let collector = ProgressCollector()
        let job = JobController(onProgress: { collector.add($0) })
        try await engine.add(files: [big], to: url, options: o, job: job)
        try await Task.sleep(nanoseconds: 200_000_000)
        let values = await MainActor.run { collector.values }
        XCTAssertFalse(values.isEmpty)
        XCTAssertTrue(values.contains { $0.percent > 0 && $0.percent < 100 }, "\(values.map(\.percent))")
        XCTAssertTrue(values.contains { $0.currentFile?.contains("random.bin") == true })
    }

    func testCancel() async throws {
        let big = try makeBigSource()
        var o = AddOptions()
        o.level = 9
        o.threads = 1
        let url = dir.appendingPathComponent("cancel.7z")
        let job = JobController()
        Task {
            try await Task.sleep(nanoseconds: 300_000_000)
            job.cancel()
        }
        let start = Date()
        do {
            try await engine.add(files: [big], to: url, options: o, job: job)
            XCTFail("expected cancel")
        } catch let e as SevenZipError {
            XCTAssertEqual(e, .cancelled)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }

    func testPauseResume() async throws {
        let big = try makeBigSource()
        var o = AddOptions()
        o.level = 1
        o.threads = 1
        let url = dir.appendingPathComponent("pause.7z")
        let collector = ProgressCollector()
        let job = JobController(onProgress: { collector.add($0) })
        Task {
            try await Task.sleep(nanoseconds: 100_000_000)
            job.pause()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            collector.markPausedCheck()
            job.resume()
        }
        try await engine.add(files: [big], to: url, options: o, job: job)
        let r = try await engine.test(archive: url)
        XCTAssertEqual(r.exitCode, 0)
    }
}

final class ProgressCollector: @unchecked Sendable {
    var values: [JobProgress] = []
    var pausedCount = 0
    func add(_ p: JobProgress) { values.append(p) }
    func markPausedCheck() { DispatchQueue.main.async { self.pausedCount = self.values.count } }
}
