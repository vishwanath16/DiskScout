import Foundation
import os

/// Live counters for a running scan. Thread-safe; poll `snapshot` from the UI
/// (~10×/s) rather than receiving a callback per file.
public final class ScanProgress: Sendable {
    public struct Snapshot: Sendable, Equatable {
        public var files = 0
        public var directories = 0
        public var bytes: Int64 = 0
        public var skippedDirectories = 0
        public var currentPath = ""
        public var startedAt = Date()
        public var isFinished = false

        public var elapsed: TimeInterval { Date().timeIntervalSince(startedAt) }
    }

    private let state = OSAllocatedUnfairLock(initialState: Snapshot())

    public init() {}

    public var snapshot: Snapshot { state.withLock { $0 } }

    func start() {
        state.withLock { $0 = Snapshot(startedAt: Date()) }
    }

    func record(files: Int, directories: Int, bytes: Int64, skipped: Int, path: String?) {
        state.withLock {
            $0.files += files
            $0.directories += directories
            $0.bytes += bytes
            $0.skippedDirectories += skipped
            if let path { $0.currentPath = path }
        }
    }

    func finish() {
        state.withLock { $0.isFinished = true }
    }
}
