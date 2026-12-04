// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Controls a (possibly multi-step) engine operation: progress reporting,
/// cancellation, pause/resume, and interactive prompts.
public final class JobController: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
    private var _paused = false
    private var _background = false
    private var currentRunner: ProcessRunner?

    /// Called on the main queue.
    public var onProgress: ((JobProgress) -> Void)?
    /// Prompt handler (password / overwrite). If nil, prompts receive EOF.
    public weak var interaction: SevenZipInteraction?

    public init(interaction: SevenZipInteraction? = nil, onProgress: ((JobProgress) -> Void)? = nil) {
        self.interaction = interaction
        self.onProgress = onProgress
    }

    public var isCancelled: Bool { lock.withLock { _cancelled } }
    public var isPaused: Bool { lock.withLock { _paused } }
    public var isBackground: Bool { lock.withLock { _background } }

    /// Runs 7zz at background priority (Windows 7-Zip's "Background" button).
    public func setBackground(_ on: Bool) {
        let runner: ProcessRunner? = lock.withLock {
            _background = on
            return currentRunner
        }
        runner?.setBackground(on)
    }

    public func cancel() {
        let runner: ProcessRunner? = lock.withLock {
            _cancelled = true
            _paused = false
            return currentRunner
        }
        runner?.terminate()
    }

    public func pause() {
        let runner: ProcessRunner? = lock.withLock {
            _paused = true
            return currentRunner
        }
        runner?.suspend()
    }

    public func resume() {
        let runner: ProcessRunner? = lock.withLock {
            _paused = false
            return currentRunner
        }
        runner?.resume()
    }

    func attach(_ runner: ProcessRunner) throws {
        let (cancelled, paused, background): (Bool, Bool, Bool) = lock.withLock {
            currentRunner = runner
            return (_cancelled, _paused, _background)
        }
        if cancelled { throw SevenZipError.cancelled }
        runner.background = background
        if paused { runner.startSuspended = true }
    }

    func detach(_ runner: ProcessRunner) {
        lock.withLock {
            if currentRunner === runner { currentRunner = nil }
        }
    }

    func reportProgress(_ progress: JobProgress) {
        guard let handler = onProgress else { return }
        DispatchQueue.main.async { handler(progress) }
    }

    /// Throws if canceled; blocks (asynchronously) while paused.
    func checkpoint() async throws {
        while isPaused && !isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if isCancelled { throw SevenZipError.cancelled }
    }
}
