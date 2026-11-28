import CoreServices
import Foundation

/// File-level FSEvents for a set of folders. Can replay history from a past
/// event ID (e.g. the moment a cached scan was taken), so changes made while
/// DiskScout wasn't running are picked up without rescanning.
///
/// Call `stop()` when done; events are delivered on a private queue.
public final class FileEventWatcher: @unchecked Sendable {
    public struct Event: Sendable, Hashable {
        public let path: String
        public let flags: UInt32
        public let id: UInt64

        private func has(_ flag: Int) -> Bool { flags & UInt32(flag) != 0 }
        public var isCreated: Bool { has(kFSEventStreamEventFlagItemCreated) }
        public var isRemoved: Bool { has(kFSEventStreamEventFlagItemRemoved) }
        public var isRenamed: Bool { has(kFSEventStreamEventFlagItemRenamed) }
        public var isModified: Bool { has(kFSEventStreamEventFlagItemModified) }
        public var isFile: Bool { has(kFSEventStreamEventFlagItemIsFile) }
        public var isDirectory: Bool { has(kFSEventStreamEventFlagItemIsDir) }
        /// Events were coalesced or dropped: rescan this folder.
        public var mustScanSubDirs: Bool { has(kFSEventStreamEventFlagMustScanSubDirs) }
        /// Marks the end of replayed history.
        public var isHistoryDone: Bool { has(kFSEventStreamEventFlagHistoryDone) }
    }

    public typealias Handler = @Sendable ([Event]) -> Void

    public let paths: [String]
    public let since: UInt64?
    private let latency: TimeInterval
    private let handler: Handler
    private let queue = DispatchQueue(label: "DiskScout.FileEventWatcher")
    private var stream: FSEventStreamRef?

    public init(paths: [String], since: UInt64? = nil, latency: TimeInterval = 0.5, handler: @escaping Handler) {
        self.paths = paths
        self.since = since
        self.latency = latency
        self.handler = handler
    }

    deinit { stop() }

    public static var currentEventID: UInt64 { FSEventsGetCurrentEventId() }

    @discardableResult
    public func start() -> Bool {
        guard stream == nil, !paths.isEmpty else { return false }
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault, fileEventCallback, &context, paths as CFArray,
            since ?? FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, FSEventStreamCreateFlags(flags)
        ) else { return false }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return false
        }
        self.stream = stream
        return true
    }

    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    fileprivate func deliver(_ events: [Event]) {
        handler(events)
    }
}

private let fileEventCallback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, eventIDs in
    guard let info else { return }
    let watcher = Unmanaged<FileEventWatcher>.fromOpaque(info).takeUnretainedValue()
    let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
    var events: [FileEventWatcher.Event] = []
    events.reserveCapacity(count)
    for i in 0..<min(count, paths.count) {
        events.append(FileEventWatcher.Event(path: paths[i], flags: eventFlags[i], id: eventIDs[i]))
    }
    watcher.deliver(events)
}
