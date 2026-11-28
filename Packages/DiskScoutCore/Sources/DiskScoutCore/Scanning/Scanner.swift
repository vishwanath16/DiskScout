import CoreServices
import Darwin
import Foundation

public struct ScanOptions: Sendable {
    /// Directory-reading threads. Parallelism helps on SSDs; spinning disks and
    /// network volumes prefer fewer.
    public var threadCount: Int
    /// Treat .app/.bundle/.photoslibrary etc. as single items.
    public var packagesAsItems = true
    public var maxRecordedSkippedPaths = 1000
    /// Stored with the result so caches can be matched to volumes.
    public var volumeID: String?

    public init(threadCount: Int? = nil, volumeID: String? = nil) {
        self.threadCount = max(1, threadCount ?? Self.defaultThreadCount)
        self.volumeID = volumeID
    }

    public static var defaultThreadCount: Int {
        min(8, max(2, ProcessInfo.processInfo.activeProcessorCount))
    }
}

public enum ScanError: Error, Equatable, LocalizedError {
    case rootNotFound(String)
    case rootNotADirectory(String)
    case rootUnreadable(String, code: Int32)

    public var errorDescription: String? {
        switch self {
        case let .rootNotFound(path): "“\(path)” doesn’t exist."
        case let .rootNotADirectory(path): "“\(path)” isn’t a folder."
        case let .rootUnreadable(path, code): "Can’t read “\(path)”: \(String(cString: strerror(code)))."
        }
    }
}

/// Scans a folder hierarchy into a `FileTree`.
///
/// Rules: never follows symlinks; never descends into other mounted volumes;
/// never opens cloud placeholder (dataless) folders and never triggers
/// downloads; counts hard links and APFS clone-shared blocks once; treats
/// packages as single items.
public struct Scanner: Sendable {
    public let reader: any DirectoryReader
    public let options: ScanOptions

    public init(reader: any DirectoryReader = BulkAttributeReader(), options: ScanOptions = ScanOptions()) {
        self.reader = reader
        self.options = options
    }

    public func scan(_ root: URL, progress: ScanProgress = ScanProgress()) async throws -> FileTree {
        let rootPath = try Self.resolveRoot(root)
        let engine = ScanEngine(reader: reader, options: options, progress: progress, rootPath: rootPath)
        return try await engine.run()
    }

    /// Canonical, symlink-free absolute path of an existing directory.
    static func resolveRoot(_ url: URL) throws -> String {
        let path = url.standardizedFileURL.path
        guard let resolved = realpath(path, nil) else {
            throw errno == ENOENT ? ScanError.rootNotFound(path) : ScanError.rootUnreadable(path, code: errno)
        }
        defer { free(resolved) }
        let canonical = String(cString: resolved)
        var info = stat()
        guard stat(canonical, &info) == 0 else { throw ScanError.rootUnreadable(canonical, code: errno) }
        guard info.st_mode & S_IFMT == S_IFDIR else { throw ScanError.rootNotADirectory(canonical) }
        return canonical
    }
}

// MARK: - Engine

/// Worker threads pull directories from a shared LIFO stack, read them without
/// holding any lock, then commit results under one lock. Children of each
/// directory are appended contiguously, so parents always precede children and
/// sizes can be summed in one reverse pass at the end.
final class ScanEngine: @unchecked Sendable {
    private enum Mode {
        case store
        /// Inside a package: only accumulate totals into `target`.
        case sizeOnly(target: Int32)
    }

    private struct WorkItem {
        let node: Int32
        let path: String
        let mode: Mode
    }

    private struct HardLinkKey: Hashable {
        let device: Int32
        let inode: UInt64
    }

    /// Per-directory results built by a worker without locking.
    private struct Batch {
        var nodes: [FileNode] = []
        var names: [UInt8] = []
        var storeDirectories: [(local: Int, path: String)] = []
        var packageDirectories: [(local: Int, path: String)] = []
        var sizeOnlyDirectories: [String] = []
        var hardLinks: [(local: Int, key: HardLinkKey, size: Int64, logical: Int64)] = []
        var clones: [(local: Int, cloneID: UInt64, size: Int64, privateSize: Int64)] = []
        var bytes: Int64 = 0
        var logicalBytes: Int64 = 0
        var files = 0
        var directories = 0
        var packages = 0
        var symlinks = 0
        var mountPoints = 0
        var dataless = 0

        mutating func reset() {
            nodes.removeAll(keepingCapacity: true)
            names.removeAll(keepingCapacity: true)
            storeDirectories.removeAll(keepingCapacity: true)
            packageDirectories.removeAll(keepingCapacity: true)
            sizeOnlyDirectories.removeAll(keepingCapacity: true)
            hardLinks.removeAll(keepingCapacity: true)
            clones.removeAll(keepingCapacity: true)
            bytes = 0; logicalBytes = 0
            files = 0; directories = 0; packages = 0; symlinks = 0; mountPoints = 0; dataless = 0
        }
    }

    private let reader: any DirectoryReader
    private let options: ScanOptions
    private let progress: ScanProgress
    private let rootPath: String
    private let threadCount: Int

    // Everything below is guarded by `condition`.
    private let condition = NSCondition()
    private var nodes: [FileNode] = []
    private var names: [UInt8] = []
    private var stack: [WorkItem] = []
    private var activeWorkers = 0
    private var finishedWorkers = 0
    private var cancelled = false
    private var rootError: Int32?
    private var hardLinksSeen = Set<HardLinkKey>()
    private var clonesSeen = Set<UInt64>()
    private var stats = ScanStats()
    private var continuation: CheckedContinuation<Void, Error>?

    init(reader: any DirectoryReader, options: ScanOptions, progress: ScanProgress, rootPath: String) {
        self.reader = reader
        self.options = options
        self.progress = progress
        self.rootPath = rootPath
        self.threadCount = options.threadCount
    }

    private var startEventID: UInt64 = 0

    func run() async throws -> FileTree {
        let started = Date()
        startEventID = FSEventsGetCurrentEventId()
        progress.start()

        var root = FileNode(kind: .directory)
        root.nameLength = UInt16(clamping: rootPath.utf8.count)
        names.append(contentsOf: rootPath.utf8.prefix(Int(root.nameLength)))
        nodes.reserveCapacity(1 << 16)
        nodes.append(root)
        stack.append(WorkItem(node: 0, path: rootPath, mode: .store))

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                condition.lock()
                self.continuation = continuation
                condition.unlock()
                for i in 0..<threadCount {
                    let thread = Thread { [self] in workerLoop() }
                    thread.name = "DiskScout.scan.\(i)"
                    thread.qualityOfService = .userInitiated
                    thread.start()
                }
            }
        } onCancel: {
            cancel()
        }

        if let failure = readRootError() { throw ScanError.rootUnreadable(rootPath, code: failure) }

        stats.duration = Date().timeIntervalSince(started)
        stats.threadCount = threadCount
        stats.readerName = String(describing: type(of: reader))
        let tree = finalize()
        progress.finish()
        return tree
    }

    private func readRootError() -> Int32? {
        condition.lock()
        defer { condition.unlock() }
        return rootError
    }

    private func cancel() {
        condition.lock()
        cancelled = true
        condition.broadcast()
        condition.unlock()
    }

    // MARK: Workers

    private func workerLoop() {
        // Never make iCloud/File Provider download anything while we look around.
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)

        let session = reader.makeSession()
        let classifier = FileClassifier()
        var batch = Batch()

        while true {
            condition.lock()
            while stack.isEmpty && activeWorkers > 0 && !cancelled {
                condition.wait()
            }
            if cancelled || stack.isEmpty {
                finishedWorkers += 1
                let isLast = finishedWorkers == threadCount
                let wasCancelled = cancelled
                let continuation = isLast ? self.continuation : nil
                if isLast { self.continuation = nil }
                condition.broadcast()
                condition.unlock()
                if let continuation {
                    if wasCancelled { continuation.resume(throwing: CancellationError()) } else { continuation.resume() }
                }
                return
            }
            let item = stack.removeLast()
            activeWorkers += 1
            condition.unlock()

            batch.reset()
            var readError: Int32?
            do {
                try session.readDirectory(atPath: item.path) { entry in
                    self.collect(entry, item: item, classifier: classifier, into: &batch)
                }
            } catch {
                readError = error.code
            }

            condition.lock()
            let added = commit(item, batch: batch, readError: readError)
            activeWorkers -= 1
            condition.broadcast()
            condition.unlock()

            progress.record(
                files: batch.files, directories: 1, bytes: added,
                skipped: readError == nil ? 0 : 1,
                path: { if case .store = item.mode { return item.path } else { return nil } }()
            )
        }
    }

    /// Runs on a worker thread, no lock held.
    private func collect(_ entry: RawEntry, item: WorkItem, classifier: FileClassifier, into batch: inout Batch) {
        if entry.error != 0 || entry.nameBytes.isEmpty { return }

        let storing: Bool
        if case .store = item.mode { storing = true } else { storing = false }

        var node = FileNode(kind: .file)
        if storing {
            node.inode = entry.inode
            node.device = entry.device
            node.created = FileNode.compactDate(unix: entry.created)
            node.modified = FileNode.compactDate(unix: entry.modified)
            node.added = FileNode.compactDate(unix: entry.added)
            if entry.isHidden { node.flags.insert(.hidden) }
        }

        switch entry.kind {
        case .directory:
            let childPath = Self.join(item.path, entry.nameBytes)
            if entry.isMountPoint {
                batch.mountPoints += 1
                guard storing else { return }
                node.kindRaw = NodeKind.directory.rawValue
                node.flags.insert(.mountPoint)
            } else {
                let ext = FileClassifier.fileExtension(entry.nameBytes)
                let verdict = options.packagesAsItems && !ext.isEmpty
                    ? classifier.directoryVerdict(forExtension: ext) : (isPackage: false, category: FileCategory.other)
                if verdict.isPackage { batch.packages += 1 } else { batch.directories += 1 }

                if entry.isDataless {
                    batch.dataless += 1
                    guard storing else { return }
                    node.flags.insert(.dataless)
                    node.kindRaw = (verdict.isPackage ? NodeKind.package : .directory).rawValue
                    node.categoryRaw = verdict.category.index
                } else if !storing {
                    batch.sizeOnlyDirectories.append(childPath)
                    return
                } else if verdict.isPackage {
                    node.kindRaw = NodeKind.package.rawValue
                    node.categoryRaw = verdict.category.index
                    batch.packageDirectories.append((batch.nodes.count, childPath))
                } else {
                    node.kindRaw = NodeKind.directory.rawValue
                    batch.storeDirectories.append((batch.nodes.count, childPath))
                }
            }

        case .file:
            batch.files += 1
            let size = entry.allocatedSize
            batch.bytes += size
            batch.logicalBytes += entry.logicalSize
            if entry.linkCount > 1 {
                batch.hardLinks.append((batch.nodes.count, HardLinkKey(device: entry.device, inode: entry.inode),
                                        size, entry.logicalSize))
            } else if entry.cloneRefCount > 1, entry.cloneID != 0, entry.privateSize >= 0, entry.privateSize < size {
                batch.clones.append((batch.nodes.count, entry.cloneID, size, entry.privateSize))
            }
            guard storing else { return }
            node.size = size
            node.logicalSize = entry.logicalSize
            node.itemCount = 1
            let ext = FileClassifier.fileExtension(entry.nameBytes)
            node.categoryRaw = classifier.category(forFileExtension: ext).index

        case .symlink, .other:
            if entry.kind == .symlink { batch.symlinks += 1 }
            batch.bytes += entry.allocatedSize
            guard storing else { return }
            node.kindRaw = (entry.kind == .symlink ? NodeKind.symlink : .other).rawValue
            node.size = entry.allocatedSize
            node.logicalSize = entry.logicalSize
        }

        // Only reached when storing.
        let nameCount = min(entry.nameBytes.count, Int(UInt16.max))
        node.nameOffset = UInt32(batch.names.count) // rebased at commit
        node.nameLength = UInt16(nameCount)
        batch.names.append(contentsOf: UnsafeRawBufferPointer(rebasing: entry.nameBytes.prefix(nameCount)))
        batch.nodes.append(node)
    }

    /// Merges a batch into the shared tree. Caller holds `condition`.
    /// Returns the bytes added (after de-duplication).
    private func commit(_ item: WorkItem, batch: Batch, readError: Int32?) -> Int64 {
        stats.mountPointsSkipped += batch.mountPoints
        stats.datalessDirectoriesSkipped += batch.dataless

        if let readError {
            stats.skippedDirectoryCount += 1
            if stats.skippedDirectories.count < options.maxRecordedSkippedPaths {
                stats.skippedDirectories.append(SkippedDirectory(path: item.path, errorCode: readError))
            }
            switch item.mode {
            case .store:
                if item.node == 0 { rootError = readError }
                nodes[Int(item.node)].flags.insert(.unreadable)
            case let .sizeOnly(target):
                nodes[Int(target)].flags.insert(.partiallyUnreadable)
            }
            return 0
        }

        stats.files += batch.files
        stats.directories += batch.directories
        stats.packages += batch.packages
        stats.symlinks += batch.symlinks

        var deducted: Int64 = 0
        var deductedLogical: Int64 = 0

        switch item.mode {
        case .store:
            let base = nodes.count
            let nameBase = UInt32(names.count)
            nodes[Int(item.node)].firstChild = batch.nodes.isEmpty ? -1 : Int32(base)
            nodes[Int(item.node)].childCount = Int32(batch.nodes.count)
            nodes.reserveCapacity(base + batch.nodes.count)
            for var node in batch.nodes {
                node.parent = item.node
                node.nameOffset += nameBase
                nodes.append(node)
            }
            names.append(contentsOf: batch.names)

            for link in batch.hardLinks where !hardLinksSeen.insert(link.key).inserted {
                let index = base + link.local
                nodes[index].size = 0
                nodes[index].logicalSize = 0
                nodes[index].flags.insert(.hardLinkDuplicate)
                deducted += link.size
                deductedLogical += link.logical
                stats.hardLinkDuplicates += 1
            }
            for clone in batch.clones {
                stats.cloneFiles += 1
                if !clonesSeen.insert(clone.cloneID).inserted {
                    let index = base + clone.local
                    nodes[index].size = clone.privateSize
                    nodes[index].flags.insert(.cloneShared)
                    deducted += clone.size - clone.privateSize
                    stats.cloneSharedBytes += clone.size - clone.privateSize
                }
            }
            for directory in batch.storeDirectories {
                stack.append(WorkItem(node: Int32(base + directory.local), path: directory.path, mode: .store))
            }
            for package in batch.packageDirectories {
                stack.append(WorkItem(node: Int32(base + package.local), path: package.path,
                                      mode: .sizeOnly(target: Int32(base + package.local))))
            }

        case let .sizeOnly(target):
            for link in batch.hardLinks where !hardLinksSeen.insert(link.key).inserted {
                deducted += link.size
                deductedLogical += link.logical
                stats.hardLinkDuplicates += 1
            }
            for clone in batch.clones {
                stats.cloneFiles += 1
                if !clonesSeen.insert(clone.cloneID).inserted {
                    deducted += clone.size - clone.privateSize
                    stats.cloneSharedBytes += clone.size - clone.privateSize
                }
            }
            let t = Int(target)
            nodes[t].size += batch.bytes - deducted
            nodes[t].logicalSize += batch.logicalBytes - deductedLogical
            nodes[t].itemCount += Int32(clamping: batch.files)
            for path in batch.sizeOnlyDirectories {
                stack.append(WorkItem(node: target, path: path, mode: .sizeOnly(target: target)))
            }
        }
        return batch.bytes - deducted
    }

    // MARK: Finalize

    /// Sums sizes bottom-up (children always have larger indices than parents)
    /// and totals categories. Runs once, after all workers have exited.
    private func finalize() -> FileTree {
        var totals: [FileCategory: CategoryTotal] = [:]
        nodes.withUnsafeMutableBufferPointer { buffer in
            for i in stride(from: buffer.count - 1, to: 0, by: -1) {
                let node = buffer[i]
                let parent = Int(node.parent)
                buffer[parent].size += node.size
                buffer[parent].logicalSize += node.logicalSize
                buffer[parent].itemCount &+= node.itemCount
                if node.kind == .file || node.kind == .package {
                    totals[node.category, default: CategoryTotal()].count += 1
                    totals[node.category, default: CategoryTotal()].bytes += node.size
                }
            }
        }
        let tree = FileTree(
            rootPath: rootPath, scannedAt: Date(), stats: stats, volumeID: options.volumeID,
            categoryTotals: totals, nodes: nodes, names: names, eventID: startEventID
        )
        nodes = []
        names = []
        return tree
    }

    @inline(__always)
    private static func join(_ base: String, _ name: UnsafeRawBufferPointer) -> String {
        let nameString = String(decoding: name, as: UTF8.self)
        return base.hasSuffix("/") ? base + nameString : base + "/" + nameString
    }
}
