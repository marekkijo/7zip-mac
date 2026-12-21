// SPDX-License-Identifier: GPL-3.0-or-later

#if DEBUG
import AppKit
import SevenZipKit

/// Debug-only test of modifying encrypted archives through the archive window:
/// `SEVENZIPMANAGER_ENCTEST=1` creates 7z (with and without encrypted names) and
/// zip (AES, ZipCrypto) archives, opens each like a user would, adds, replaces and
/// deletes files, then checks with 7zz that every file is still encrypted with
/// the original password. Prints "ENCTEST PASS" or "ENCTEST FAIL" and quits.
@MainActor
enum EncryptionSelfTest {
    /// 7zz accepts only ASCII passwords for zip.
    static func password(for format: ArchiveFormat) -> String {
        format == .zip ? "Zip pass 7" : "Zażółć gęślą jaźń 7"
    }

    static func runIfRequested() {
        guard ProcessInfo.processInfo.environment["SEVENZIPMANAGER_ENCTEST"] != nil else { return }
        Task { @MainActor in
            let ok = await run()
            out(ok ? "PASS" : "FAIL")
            exit(ok ? 0 : 1)
        }
    }

    private static func out(_ s: String) { FileHandle.standardError.write(Data(("ENCTEST " + s + "\n").utf8)) }

    private struct Case {
        let name: String
        let format: ArchiveFormat
        var encryptNames = false
        var zipMethod: EncryptionMethod? = nil
        var firstAnswerWrong = false
    }

    private static func run() async -> Bool {
        guard let engine = try? SevenZipEngine.located() else { out("no 7zz"); return false }
        ArchiveViewModel.debugAutoWriteBack = true
        Prompts.debugConfirm = true
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("7zm-enctest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        let src = dir.appendingPathComponent("src", isDirectory: true)
        try? fm.createDirectory(at: src, withIntermediateDirectories: true)
        for (n, text) in [("a.txt", "alpha"), ("b.txt", "bravo"), ("c.txt", String(repeating: "charlie ", count: 5000))] {
            try? text.write(to: src.appendingPathComponent(n), atomically: true, encoding: .utf8)
        }
        let added = dir.appendingPathComponent("added.txt")
        try? "added".write(to: added, atomically: true, encoding: .utf8)
        let replaced = dir.appendingPathComponent("replace", isDirectory: true)
        try? fm.createDirectory(at: replaced, withIntermediateDirectories: true)
        try? "alpha v2".write(to: replaced.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)

        let cases = [
            Case(name: "names-visible.7z", format: .sevenZip),
            Case(name: "names-visible-wrong-first.7z", format: .sevenZip, firstAnswerWrong: true),
            Case(name: "names-encrypted.7z", format: .sevenZip, encryptNames: true),
            Case(name: "aes.zip", format: .zip, zipMethod: .aes256),
            Case(name: "zipcrypto.zip", format: .zip, zipMethod: .zipCrypto),
        ]
        var allOK = true
        for c in cases {
            let arc = dir.appendingPathComponent(c.name)
            var o = AddOptions(format: c.format)
            o.password = Self.password(for: c.format)
            o.encryptFileNames = c.encryptNames
            if let m = c.zipMethod { o.encryptionMethod = m }
            if c.format == .sevenZip { o.solidBlock = .solid }
            do {
                try await engine.add(files: ["a.txt", "b.txt", "c.txt"].map { src.appendingPathComponent($0) }, to: arc, options: o)
            } catch {
                out("\(c.name): create failed \(error)"); allOK = false; continue
            }
            let ok = await exercise(c, arc: arc, added: added, replacement: replaced.appendingPathComponent("a.txt"), engine: engine)
            out("\(c.name): \(ok ? "ok" : "FAILED")")
            allOK = allOK && ok
        }
        return allOK
    }

    private static func exercise(_ c: Case, arc: URL, added: URL, replacement: URL, engine: SevenZipEngine) async -> Bool {
        func wait(_ what: String, until cond: () -> Bool) async -> Bool {
            for _ in 0..<600 where !cond() { try? await Task.sleep(nanoseconds: 50_000_000) }
            if !cond() { out("\(c.name): timeout waiting for \(what)") }
            return cond()
        }
        let password = Self.password(for: c.format)
        // Answers for every password prompt in this case (opening, then adding).
        Prompts.debugPasswords = (c.firstAnswerWrong ? ["wrong"] : []) + Array(repeating: password, count: 4)
        defer { Prompts.debugPasswords = nil }

        let doc: NSDocument? = await withCheckedContinuation { cont in
            NSDocumentController.shared.openDocument(withContentsOf: arc, display: true) { d, _, e in
                if let e { out("\(c.name): open error \(e.localizedDescription)") }
                cont.resume(returning: d)
            }
        }
        guard let model = (doc as? ArchiveDocument)?.model else { return false }
        defer { doc?.close() }
        guard await wait("listing", until: { model.listing != nil && !model.isBusy }) else { return false }

        func names() -> Set<String> { Set(model.listing?.entries.filter { !$0.isDirectory }.map(\.path) ?? []) }

        // Add a new file, replace an existing one (repacks the solid block), delete one.
        model.addFiles([added], confirm: false)
        guard await wait("add", until: { names().contains("added.txt") && !model.isBusy }) else { return false }
        let before = model.listing?.node(at: "a.txt")?.size
        model.addFiles([replacement], confirm: false)
        guard await wait("replace", until: { model.listing?.node(at: "a.txt")?.size != before && !model.isBusy }) else { return false }
        model.selection = ["b.txt"]
        model.deleteSelection()
        guard await wait("delete", until: { !names().contains("b.txt") && !model.isBusy }) else { return false }
        out("\(c.name): items after edits \(names().sorted())")

        // Check with 7zz directly: the original password opens everything, all files encrypted.
        var ok = true
        do {
            let l = try await engine.list(archive: arc, password: password)
            let files = l.entries.filter { !$0.isDirectory }
            let plain = files.filter { !$0.encrypted }.map(\.path)
            if !plain.isEmpty { out("\(c.name): NOT encrypted: \(plain)"); ok = false }
            if Set(files.map(\.path)) != ["a.txt", "c.txt", "added.txt"] { out("\(c.name): unexpected items \(files.map(\.path))"); ok = false }
            let t = try await engine.test(archive: arc, password: password)
            if t.exitCode != 0 { out("\(c.name): test exit \(t.exitCode)"); ok = false }
            let outDir = arc.deletingLastPathComponent().appendingPathComponent(c.name + "-out", isDirectory: true)
            try await engine.extract(archive: arc, to: outDir, overwrite: .overwrite, password: password)
            for (n, text) in [("a.txt", "alpha v2"), ("added.txt", "added")] {
                let got = try? String(contentsOf: outDir.appendingPathComponent(n), encoding: .utf8)
                if got != text { out("\(c.name): \(n) = \(got ?? "missing")"); ok = false }
            }
        } catch {
            out("\(c.name): check with the password failed: \(error)"); ok = false
        }
        do {
            _ = try await engine.test(archive: arc, password: "wrong")
            out("\(c.name): a wrong password was accepted"); ok = false
        } catch {}
        if c.encryptNames {
            if (try? await engine.list(archive: arc)) != nil { out("\(c.name): names readable without the password"); ok = false }
        }
        return ok
    }
}
#endif
