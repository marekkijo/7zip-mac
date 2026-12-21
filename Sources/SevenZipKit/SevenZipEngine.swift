// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Context needed to modify an existing (possibly encrypted) archive.
public struct UpdateContext: Sendable {
    public var password: String?
    public var encryptHeaders: Bool
    /// Zip only: the archive's encryption, kept for new and updated items.
    public var zipEncryption: EncryptionMethod?
    public init(password: String? = nil, encryptHeaders: Bool = false, zipEncryption: EncryptionMethod? = nil) {
        self.password = password
        self.encryptHeaders = encryptHeaders
        self.zipEncryption = zipEncryption
    }

    /// The password itself goes to 7zz's prompt (stdin), not the command line.
    var switches: [String] {
        var a: [String] = []
        if let p = password, !p.isEmpty {
            a.append("-p")
            if encryptHeaders { a.append("-mhe=on") }
            switch zipEncryption {
            case .aes256?: a.append("-mem=AES256")
            case .zipCrypto?: a.append("-mem=ZipCrypto")
            case nil: break
            }
        }
        return a
    }
}

/// Wrapper around the `7zz` command line tool.
public final class SevenZipEngine: @unchecked Sendable {
    public let executableURL: URL

    /// Common switches: UTF-8 console, progress to stdout, errors to stderr.
    static let commonSwitches = ["-sccUTF-8", "-bso1", "-bse2", "-bsp1"]

    public init(executableURL: URL) {
        self.executableURL = executableURL
    }

    /// Creates an engine using the first 7zz found, or throws `.executableNotFound`.
    public static func located() throws -> SevenZipEngine {
        guard let url = SevenZipLocator.locate() else { throw SevenZipError.executableNotFound }
        return SevenZipEngine(executableURL: url)
    }

    /// Version banner, e.g. "7-Zip (z) 25.00 (arm64)".
    public func version() async -> String? {
        let runner = ProcessRunner(executable: executableURL, arguments: ["i", "-sccUTF-8"], currentDirectory: nil, job: nil)
        guard let r = try? await runner.run() else { return nil }
        return r.output.split(whereSeparator: \.isNewline).first { $0.hasPrefix("7-Zip") }.map(String.init)
    }

    // MARK: Global options (Settings)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _openTypes: [String: String] = [:]
    nonisolated(unsafe) private static var _workingFolder: (@Sendable (URL) -> URL?)?
    nonisolated(unsafe) private static var _extractMemoryGB = 0

    /// Opens `archive` as the given type (`-t7z`, `-t*`, `-t#`, …) for listing,
    /// extracting and testing ("Open archive ›" / "Open Inside *" / "Open Inside #").
    public static func setOpenType(_ type: String?, for archive: URL) {
        lock.withLock { _openTypes[archive.standardizedFileURL.path] = type }
    }

    public static func openType(for archive: URL) -> String? {
        lock.withLock { _openTypes[archive.standardizedFileURL.path] }
    }

    /// Working folder for updating archives (7-Zip's -w), per archive; nil = 7-Zip's default.
    public static var workingFolder: (@Sendable (URL) -> URL?)? {
        get { lock.withLock { _workingFolder } }
        set { lock.withLock { _workingFolder = newValue } }
    }

    /// Memory limit for extraction in GB (-smemx); 0 = 7-Zip's default.
    public static var extractMemoryGB: Int {
        get { lock.withLock { _extractMemoryGB } }
        set { lock.withLock { _extractMemoryGB = newValue } }
    }

    func typeSwitch(_ archive: URL) -> [String] {
        Self.openType(for: archive).map { ["-t\($0)"] } ?? []
    }

    func readSwitches(_ archive: URL) -> [String] {
        typeSwitch(archive) + (Self.extractMemoryGB > 0 ? ["-smemx\(Self.extractMemoryGB)g"] : [])
    }

    func workSwitch(_ archive: URL) -> [String] {
        Self.workingFolder?(archive).map { ["-w\($0.path)"] } ?? []
    }

    // MARK: Low level

    @discardableResult
    func run(_ args: [String], cwd: URL? = nil, job: JobController?, acceptsDataErrors: Bool = false,
             password: String? = nil) async throws -> CommandResult {
        let runner = ProcessRunner(executable: executableURL, arguments: args, currentDirectory: cwd, job: job)
        runner.acceptsDataErrors = acceptsDataErrors
        runner.password = password?.isEmpty == false ? password : nil
        return try await runner.run()
    }

    /// Makes a tar written by macOS tar updatable first (see `TarPaxRepair`).
    func prepareForUpdate(_ archive: URL) throws {
        if TarPaxRepair.needsRepair(archive) { try TarPaxRepair.repair(archive) }
    }

    // MARK: RAR

    /// Where reads of `archive` go: this 7zz, or — for a RAR archive this 7zz
    /// cannot decode (Homebrew's sevenzip has no RAR codecs) — a tool the user installed.
    enum ReadRoute {
        case this
        case sevenZip(SevenZipEngine)
        case unar(UnarBackend)
    }

    /// Whether reading `archive` goes through unar/lsar, which only take the
    /// password as a command line argument.
    public func passesPasswordOnCommandLine(_ archive: URL) -> Bool {
        if case .unar? = try? readRoute(archive) { return true }
        return false
    }

    func readRoute(_ archive: URL) throws -> ReadRoute {
        if let t = Self.openType(for: archive), !t.lowercased().hasPrefix("rar") { return .this }
        guard RarSupport.isRarArchive(archive), !SevenZipProbe.supportsRar(executableURL) else { return .this }
        switch RarSupport.tool(for: executableURL) {
        case .sevenZip(let url)?: return .sevenZip(SevenZipEngine(executableURL: url))
        case .unar(let unar, let lsar)?: return .unar(UnarBackend(unar: unar, lsar: lsar))
        case nil: throw SevenZipError.rarToolMissing
        }
    }

    // MARK: List

    /// The name 7-Zip gives the unnamed item of a single-stream archive (bz2, xz, ...):
    /// the archive name without its extension, ".tar" for txz, tbz2 and the like.
    /// Updates only accept the item under this name.
    static func streamName(for archive: URL) -> String {
        let base = archive.deletingPathExtension().lastPathComponent
        guard !base.isEmpty else { return "[Content]" }
        let tarExtensions = ["tgz", "tpz", "tbz", "tbz2", "txz", "tzst", "taz"]
        return tarExtensions.contains(archive.pathExtension.lowercased()) ? base + ".tar" : base
    }

    /// Lists the archive. If `password` is nil and the archive needs one,
    /// the job's interaction is asked; without interaction `.passwordRequired` is thrown.
    public func list(archive: URL, password: String? = nil, job: JobController? = nil) async throws -> ArchiveListing {
        switch try readRoute(archive) {
        case .sevenZip(let e): return try await e.list(archive: archive, password: password, job: job)
        case .unar(let u): return try await u.list(archive: archive, password: password, job: job)
        case .this: break
        }
        var args = ["l", "-slt", "-sccUTF-8", "-bse2"] + typeSwitch(archive)
        args += ["--", archive.path]
        let result = try await run(args, job: job, password: password)
        var listing = ListingParser.parse(result.output, defaultName: Self.streamName(for: archive))
        if !result.errorOutput.isEmpty {
            listing.warnings += result.errorOutput.split(whereSeparator: \.isNewline).map(String.init)
                .filter { $0.hasPrefix("WARNING") || $0.hasPrefix("ERROR") }
        }
        return listing
    }

    // MARK: Test

    public func test(archive: URL, items: [String] = [], password: String? = nil, job: JobController? = nil) async throws -> CommandResult {
        switch try readRoute(archive) {
        case .sevenZip(let e): return try await e.test(archive: archive, items: items, password: password, job: job)
        case .unar(let u):
            let r = try await u.testReport(archive: archive, items: items, password: password, job: job)
            return CommandResult(exitCode: r.isOK ? 0 : 2, output: "", errorOutput: r.errors.joined(separator: "\n"))
        case .this: break
        }
        var args = ["t"] + Self.commonSwitches + ["-spd"] + readSwitches(archive)
        args += ["--", archive.path] + items
        return try await run(args, job: job, password: password)
    }

    /// Tests an archive and reports its errors instead of throwing on them
    /// (Windows 7-Zip lists them in the progress window).
    public func testReport(archive: URL, items: [String] = [], password: String? = nil,
                           job: JobController? = nil) async throws -> ArchiveTestResult {
        switch try readRoute(archive) {
        case .sevenZip(let e): return try await e.testReport(archive: archive, items: items, password: password, job: job)
        case .unar(let u): return try await u.testReport(archive: archive, items: items, password: password, job: job)
        case .this: break
        }
        var args = ["t"] + Self.commonSwitches + ["-spd"] + readSwitches(archive)
        args += ["--", archive.path] + items
        let r = try await run(args, job: job, acceptsDataErrors: true, password: password)
        if r.exitCode == 2, (r.errorOutput + r.output).lowercased().contains("can not open encrypted archive") {
            throw SevenZipError.wrongPassword("")
        }
        return ArchiveTestResult.parse(r, archive: archive.path)
    }

    // MARK: Extract

    /// Extracts `items` (archive paths; empty = everything) to `destination`,
    /// preserving the full archive paths (or none with `.noPaths`).
    @discardableResult
    public func extract(archive: URL, items: [String] = [], to destination: URL,
                        pathMode: PathMode = .fullPaths, overwrite: OverwriteMode = .ask,
                        password: String? = nil, job: JobController? = nil) async throws -> CommandResult {
        switch try readRoute(archive) {
        case .sevenZip(let e):
            return try await e.extract(archive: archive, items: items, to: destination, pathMode: pathMode,
                                       overwrite: overwrite, password: password, job: job)
        case .unar(let u):
            return try await u.extract(archive: archive, items: items, to: destination, pathMode: pathMode,
                                       overwrite: overwrite, password: password, job: job)
        case .this: break
        }
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        // -bb1 lists the extracted files ("- path").
        var args = [pathMode == .fullPaths ? "x" : "e"] + Self.commonSwitches + ["-bb1", "-spd", "-o\(destination.path)"]
            + readSwitches(archive)
        if let s = overwrite.switchArgument { args.append(s) }
        else if job?.interaction == nil { args.append("-aoa") }
        args += ["--", archive.path] + items
        return try await run(args, job: job, password: password)
    }

    /// Extracts items that live inside `baseFolder` (an archive path, "" = root),
    /// placing them relative to that folder in `destination` — like extracting a
    /// selection from inside a folder in the 7-Zip File Manager.
    @discardableResult
    public func extractRelative(archive: URL, items: [String], baseFolder: String, to destination: URL,
                                overwrite: OverwriteMode = .ask, password: String? = nil,
                                job: JobController? = nil) async throws -> CommandResult {
        let base = baseFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if base.isEmpty {
            return try await extract(archive: archive, items: items, to: destination, pathMode: .fullPaths,
                                     overwrite: overwrite, password: password, job: job)
        }
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        // Stage next to the destination so the final move is a cheap rename.
        let staging = destination.appendingPathComponent(".7zm-staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        let result = try await extract(archive: archive, items: items, to: staging, pathMode: .fullPaths,
                                       overwrite: .overwrite, password: password, job: job)
        let stagedBase = staging.appendingPathComponent(base, isDirectory: true)
        let merger = FileMerger(mode: overwrite, interaction: job?.interaction)
        let tops = (try? fm.contentsOfDirectory(at: stagedBase, includingPropertiesForKeys: nil)) ?? []
        for top in tops {
            try await job?.checkpoint()
            try await merger.move(top, into: destination)
        }
        return result
    }

    // MARK: Add

    /// Adds files (absolute URLs) to `archive`, stored relative to their parent
    /// folder (or with absolute paths per options). If `intoFolder` is non-empty
    /// the files are stored under that archive folder.
    @discardableResult
    public func add(files: [URL], to archive: URL, options: AddOptions, intoFolder: String = "",
                    job: JobController? = nil) async throws -> CommandResult {
        guard !files.isEmpty else { return CommandResult(exitCode: 0, output: "", errorOutput: "") }
        if let problem = options.zipPasswordProblem { throw SevenZipError.failed(code: 7, message: problem.message) }
        try prepareForUpdate(archive)
        let folder = intoFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var args = ["a"] + Self.commonSwitches + ["-spd"] + workSwitch(archive) + options.switches()
        if options.excludedJunk.contains(.appleDouble) {
            args += MacJunk.appleDoubleSwitches(in: files)
        }

        if folder.isEmpty || options.pathMode != .relative {
            // Group by parent directory: 7-Zip stores a relative path for each
            // argument, so run from the common parent when possible.
            let parents = Set(files.map { $0.deletingLastPathComponent().standardizedFileURL.path })
            if parents.count == 1, let p = parents.first, options.pathMode == .relative {
                args += ["--", archive.path] + files.map { $0.lastPathComponent }
                return try await run(args, cwd: URL(fileURLWithPath: p, isDirectory: true), job: job, password: options.password)
            }
            args += ["--", archive.path] + files.map { $0.path }
            return try await run(args, job: job, password: options.password)
        }

        // Stage symlinks under <tmp>/<folder>/name; 7-Zip follows them (unless -snl).
        let fm = FileManager.default
        let stage = fm.temporaryDirectory.appendingPathComponent("7zm-add-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stage) }
        let target = stage.appendingPathComponent(folder, isDirectory: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        for f in files {
            try fm.createSymbolicLink(at: target.appendingPathComponent(f.lastPathComponent), withDestinationURL: f)
        }
        // Symlinks must be followed here, and -sdel would only delete the links.
        args.removeAll { $0 == "-snl" }
        let relativeItems = files.map { folder + "/" + $0.lastPathComponent }
        args += ["--", archive.path] + relativeItems
        let result = try await run(args, cwd: stage, job: job, password: options.password)
        if options.deleteAfterCompression {
            for f in files { try? fm.removeItem(at: f) }
        }
        return result
    }

    /// Adds/updates a file that sits at `root/<relativePath>` into the archive at
    /// the same relative path (used to write back files edited from a temp copy).
    /// `archivePaths` are the items' paths as 7zz lists them, when they differ
    /// ("./a/b"): 7zz `a` cannot store those, so the item is renamed to the plain
    /// path, updated and renamed back.
    @discardableResult
    public func update(archive: URL, root: URL, relativePaths: [String], archivePaths: [String]? = nil,
                       context: UpdateContext = UpdateContext(), job: JobController? = nil) async throws -> CommandResult {
        if context.zipEncryption != nil, let pw = context.password, !pw.isEmpty,
           let problem = ZipPasswordProblem.check(pw, method: context.zipEncryption) {
            throw SevenZipError.failed(code: 7, message: problem.message)
        }
        try prepareForUpdate(archive)
        let renamed = zip(archivePaths ?? relativePaths, relativePaths).filter { $0 != $1 }
        if !renamed.isEmpty {
            try await renameItems(renamed, in: archive, context: context, job: job)
        }
        var args = ["a"] + Self.commonSwitches + ["-spd"] + workSwitch(archive) + context.switches
        args += ["--", archive.path] + relativePaths
        let result = try await run(args, cwd: root, job: job, password: context.password)
        if !renamed.isEmpty {
            try await renameItems(renamed.map { ($1, $0) }, in: archive, context: context, job: job)
        }
        return result
    }

    /// Replaces (or adds) the item at `pathInArchive` with the contents of `file`.
    /// Used to write a modified nested archive back into its parent archive: the
    /// caller repeats this level by level for deeper nesting.
    @discardableResult
    public func replaceItem(at pathInArchive: String, archivePath: String? = nil, in archive: URL, with file: URL,
                            context: UpdateContext = UpdateContext(), job: JobController? = nil) async throws -> CommandResult {
        let fm = FileManager.default
        let clean = pathInArchive.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let stage = fm.temporaryDirectory.appendingPathComponent("7zm-replace-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stage) }
        let target = stage.appendingPathComponent(clean)
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: file, to: target)
        return try await update(archive: archive, root: stage, relativePaths: [clean],
                                archivePaths: archivePath.map { [$0] }, context: context, job: job)
    }

    // MARK: Delete / Rename

    /// Deletes items (paths as 7zz lists them).
    @discardableResult
    public func delete(items: [String], from archive: URL, context: UpdateContext = UpdateContext(),
                       job: JobController? = nil) async throws -> CommandResult {
        guard !items.isEmpty else { return CommandResult(exitCode: 0, output: "", errorOutput: "") }
        try prepareForUpdate(archive)
        // `d` drops "./" from its arguments and then matches nothing: rename such items first.
        let plain = items.map(ListingParser.normalize)
        let renamed = zip(items, plain).filter { $0 != $1 }
        if !renamed.isEmpty {
            try await renameItems(renamed, in: archive, context: context, job: job)
        }
        let args = ["d"] + Self.commonSwitches + ["-spd"] + workSwitch(archive) + context.switches + ["--", archive.path] + plain
        return try await run(args, job: job, password: context.password)
    }

    /// One `rn` for several (old, new) pairs.
    @discardableResult
    private func renameItems(_ pairs: [(String, String)], in archive: URL, context: UpdateContext,
                             job: JobController?) async throws -> CommandResult {
        let args = ["rn"] + Self.commonSwitches + ["-spd"] + workSwitch(archive) + context.switches
            + ["--", archive.path] + pairs.flatMap { [$0.0, $0.1] }
        return try await run(args, job: job, password: context.password)
    }

    /// Renames an item (files or folders; folder contents follow).
    @discardableResult
    public func rename(item: String, to newPath: String, in archive: URL, context: UpdateContext = UpdateContext(),
                       job: JobController? = nil) async throws -> CommandResult {
        try prepareForUpdate(archive)
        let args = ["rn"] + Self.commonSwitches + ["-spd"] + workSwitch(archive) + context.switches + ["--", archive.path, item, newPath]
        return try await run(args, job: job, password: context.password)
    }

    /// Creates an empty folder inside an archive.
    @discardableResult
    public func createFolder(named path: String, in archive: URL, context: UpdateContext = UpdateContext(),
                             job: JobController? = nil) async throws -> CommandResult {
        let fm = FileManager.default
        let stage = fm.temporaryDirectory.appendingPathComponent("7zm-mkdir-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stage) }
        let clean = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        try fm.createDirectory(at: stage.appendingPathComponent(clean, isDirectory: true), withIntermediateDirectories: true)
        return try await update(archive: archive, root: stage, relativePaths: [clean], context: context, job: job)
    }
}

/// Locates the 7zz binary.
public enum SevenZipLocator {
    /// UserDefaults key of the 7zz chosen in Settings.
    public static let overrideKey = "SevenZipExecutablePath"

    public static var candidatePaths: [String] {
        var paths = ["/opt/homebrew/bin/7zz", "/usr/local/bin/7zz"]
        // Full variant: the official 7zz (with RAR) inside the app bundle.
        if let bundled = bundledPath { paths.insert(bundled, at: 0) }
        if let override = overridePath { paths.insert(override, at: 0) }
        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in envPath.split(separator: ":") {
            paths.append(String(dir) + "/7zz")
        }
        return paths
    }

    /// The 7zz chosen in Settings, if any. Ignored when the app bundles its own 7zz
    /// (Full): that one always reads RAR, a Homebrew 7zz would not.
    public static var overridePath: String? {
        guard bundledPath == nil,
              let p = UserDefaults.standard.string(forKey: overrideKey), !p.isEmpty else { return nil }
        return p
    }

    /// Contents/MacOS/7zz of the running app, if present.
    public static var bundledPath: String? {
        Bundle.main.url(forAuxiliaryExecutable: "7zz")?.path
    }

    private struct Cache {
        let override: String?
        let url: URL?
        let modified: Date?
    }
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: Cache?

    /// The chosen or bundled 7zz; otherwise the first one found (Homebrew), unless
    /// the user installed the official 7zz (with RAR) of the same or a newer
    /// version: that one then does everything.
    ///
    /// Cached (Lite looks through /Applications): found again when the 7zz chosen
    /// in Settings or the found binary changes, or after `invalidateCache()`.
    public static func locate() -> URL? {
        let override = overridePath
        if let c = cacheLock.withLock({ cache }), c.override == override, modified(c.url) == c.modified {
            return c.url
        }
        let url = locateUncached()
        cacheLock.withLock { cache = Cache(override: override, url: url, modified: modified(url)) }
        return url
    }

    /// Looks for 7zz again on the next `locate()` (e.g. when the app becomes active:
    /// one may have been installed meanwhile).
    public static func invalidateCache() {
        cacheLock.withLock { cache = nil }
    }

    private static func modified(_ url: URL?) -> Date? {
        guard let url else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path))?[.modificationDate] as? Date
    }

    private static func locateUncached() -> URL? {
        let fm = FileManager.default
        if let p = overridePath, fm.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        if let p = bundledPath, fm.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        let first = candidatePaths.first { fm.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
        if let first, SevenZipProbe.supportsRar(first) { return first }
        if let rar = RarSupport.findRarCapableSevenZip(excluding: first) {
            guard let first else { return rar.url }
            let firstVersion = SevenZipProbe.info(for: first)?.version
            if SevenZipInfo.compare(rar.info.version, firstVersion) != .orderedAscending { return rar.url }
        }
        return first
    }
}
