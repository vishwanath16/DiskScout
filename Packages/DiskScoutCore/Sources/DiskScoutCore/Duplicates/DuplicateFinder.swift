import Foundation
import os

/// A file that might have duplicates.
public struct DuplicateCandidate: Sendable, Hashable {
    public let path: String
    /// Exact content length; duplicates must match it.
    public let logicalSize: Int64
    public let allocatedSize: Int64
    public let modified: Date?
    public let created: Date?
    public let device: Int32
    public let inode: UInt64

    public init(path: String, logicalSize: Int64, allocatedSize: Int64, modified: Date?, created: Date?,
                device: Int32 = 0, inode: UInt64 = 0) {
        self.path = path
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.modified = modified
        self.created = created
        self.device = device
        self.inode = inode
    }
}

public struct DuplicateFile: Sendable, Hashable, Identifiable {
    public let path: String
    public let allocatedSize: Int64
    /// Space actually freed by deleting this copy. Less than `allocatedSize`
    /// for APFS clones, which share their data with other files.
    public let reclaimableBytes: Int64
    public let modified: Date?
    public let created: Date?
    /// Shares data with another file via APFS cloning.
    public let isClone: Bool
    /// Files with the same non-zero clone ID share their data blocks.
    public let cloneID: UInt64

    public init(path: String, allocatedSize: Int64, reclaimableBytes: Int64, modified: Date?, created: Date?,
                isClone: Bool, cloneID: UInt64 = 0) {
        self.path = path
        self.allocatedSize = allocatedSize
        self.reclaimableBytes = reclaimableBytes
        self.modified = modified
        self.created = created
        self.isClone = isClone
        self.cloneID = cloneID
    }

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    public var parentPath: String { (path as NSString).deletingLastPathComponent }
    public var url: URL { URL(fileURLWithPath: path) }
    /// Best available date for "newest/oldest".
    public var date: Date { modified ?? created ?? .distantPast }
}

/// Files with byte-for-byte identical contents.
public struct DuplicateGroup: Sendable, Hashable, Identifiable {
    /// Hex SHA-256 of the contents.
    public let id: String
    /// Size of each copy.
    public let size: Int64
    public var files: [DuplicateFile]

    /// Space freed by keeping just one copy.
    public var wastedBytes: Int64 {
        max(0, Self.storage(of: files) - (files.map(\.allocatedSize).max() ?? 0))
    }

    /// Space freed by deleting `paths` from this group.
    public func freedBytes(removing paths: Set<String>) -> Int64 {
        let remaining = files.filter { !paths.contains($0.path) }
        guard remaining.count < files.count else { return 0 }
        return max(0, Self.storage(of: files) - Self.storage(of: remaining))
    }

    /// Disk space a set of identical files really occupies. Identical files that
    /// are APFS clones almost always share their blocks (often with a cache
    /// copy elsewhere), so their data is counted once — erring on the side of
    /// promising less space than deleting might free.
    static func storage(of files: [DuplicateFile]) -> Int64 {
        var total: Int64 = 0
        var countedSharedData = false
        for file in files {
            if file.isClone {
                total += countedSharedData ? file.reclaimableBytes : file.allocatedSize
                countedSharedData = true
            } else {
                total += file.allocatedSize
            }
        }
        return total
    }
}

public struct DuplicateReport: Sendable {
    /// Largest waste first.
    public var groups: [DuplicateGroup]
    public var candidatesConsidered: Int
    public var filesHashed: Int
    public var bytesHashed: Int64
    public var unreadableFiles: Int
    public var duration: TimeInterval

    public var wastedBytes: Int64 { groups.reduce(0) { $0 + $1.wastedBytes } }
    public var duplicateFileCount: Int { groups.reduce(0) { $0 + $1.files.count - 1 } }
}

public final class DuplicateProgress: Sendable {
    public enum Stage: Sendable, Equatable {
        case preparing
        /// Hashing samples from the start, middle and end of same-sized files.
        case quickCompare
        /// Hashing complete contents of files whose samples matched.
        case fullCompare
        case finished
    }

    public struct Snapshot: Sendable, Equatable {
        public var stage = Stage.preparing
        public var filesDone = 0
        public var filesTotal = 0
        public var bytesDone: Int64 = 0
        public var bytesTotal: Int64 = 0

        public var fraction: Double {
            switch stage {
            case .preparing: 0
            case .quickCompare: filesTotal > 0 ? Double(filesDone) / Double(filesTotal) : 0
            case .fullCompare: bytesTotal > 0 ? Double(bytesDone) / Double(bytesTotal) : 0
            case .finished: 1
            }
        }
    }

    private let state = OSAllocatedUnfairLock(initialState: Snapshot())
    public init() {}
    public var snapshot: Snapshot { state.withLock { $0 } }

    func begin(_ stage: Stage, files: Int, bytes: Int64 = 0) {
        state.withLock { $0 = Snapshot(stage: stage, filesDone: 0, filesTotal: files, bytesDone: 0, bytesTotal: bytes) }
    }
    func fileDone() { state.withLock { $0.filesDone += 1 } }
    func bytesDone(_ count: Int) { state.withLock { $0.bytesDone += Int64(count) } }
}

public struct DuplicateOptions: Sendable {
    public var minimumSize: Int64
    /// Also look in ~/Library (app data, caches). Off by default: deleting
    /// copies there can break apps.
    public var includeLibraryFolders: Bool
    /// Also look inside hidden folders (~/.cache, .git…) and developer folders
    /// (node_modules, site-packages, venv…). Off by default: those copies are
    /// usually load-bearing.
    public var includeHiddenAndDeveloperFolders: Bool
    public var homeDirectory: String
    /// System locations never compared (macOS files, temp folders).
    public var excludedPrefixes: [String]

    public init(minimumSize: Int64 = 1_000_000, includeLibraryFolders: Bool = false,
                includeHiddenAndDeveloperFolders: Bool = false,
                homeDirectory: String = PathGuard.canonical(FileManager.default.homeDirectoryForCurrentUser.path),
                excludedPrefixes: [String] = PathGuard.systemPrefixes) {
        self.minimumSize = minimumSize
        self.includeLibraryFolders = includeLibraryFolders
        self.includeHiddenAndDeveloperFolders = includeHiddenAndDeveloperFolders
        self.homeDirectory = homeDirectory
        self.excludedPrefixes = excludedPrefixes
    }

    /// Whether files at `path` should be compared at all.
    public func considers(_ path: String) -> Bool {
        let home = homeDirectory
        // Never read cloud-backed files (reading could download them).
        if PathGuard.isSame(path, orInside: home + "/Library/Mobile Documents")
            || PathGuard.isSame(path, orInside: home + "/Library/CloudStorage") { return false }
        if path.contains("/.Trash/") || path.contains("/.Trashes/") { return false }
        if excludedPrefixes.contains(where: { PathGuard.isSame(path, orInside: $0) }) { return false }
        if !includeHiddenAndDeveloperFolders {
            for component in path.split(separator: "/").dropLast() {
                if component.hasPrefix(".") || FeedRules.developerFolders.contains(String(component)) { return false }
            }
        }
        if !includeLibraryFolders {
            if PathGuard.isSame(path, orInside: home + "/Library") || PathGuard.isSame(path, orInside: "/Library") {
                return false
            }
        }
        return true
    }
}

public struct DuplicateFinder: Sendable {
    public let concurrency: Int

    public init(concurrency: Int = 4) {
        self.concurrency = max(1, concurrency)
    }

    /// Files from a scan that could have duplicates: regular files at least
    /// `minimumSize` long, not cloud placeholders, not already-counted hard
    /// links, inside `folder`, accepted by `options.considers`.
    public static func candidates(in tree: FileTree, edits: TreeEdits = TreeEdits(), under folder: Int = FileTree.root,
                                  options: DuplicateOptions) -> [DuplicateCandidate] {
        // No size filter here: a clone's on-disk size can be 0 (its blocks are
        // counted on the original), so only the logical size below matters.
        let result = FileQuery(source: .subtree(of: folder), limit: .max).run(on: tree, edits: edits)
        // Group by logical size first so paths are only built for real contenders.
        var bySize: [Int64: [Int]] = [:]
        for index in result.indices {
            let node = tree[index]
            guard node.kind == .file, node.logicalSize >= options.minimumSize,
                  !node.flags.contains(.dataless), !node.flags.contains(.hardLinkDuplicate) else { continue }
            bySize[node.logicalSize, default: []].append(index)
        }
        var candidates: [DuplicateCandidate] = []
        for indices in bySize.values where indices.count > 1 {
            for index in indices {
                let path = tree.path(of: index)
                guard options.considers(path) else { continue }
                let node = tree[index]
                candidates.append(DuplicateCandidate(
                    path: path, logicalSize: node.logicalSize, allocatedSize: tree[index].size,
                    modified: node.modifiedDate, created: node.createdDate, device: node.device, inode: node.inode
                ))
            }
        }
        return candidates
    }

    public func findDuplicates(in candidates: [DuplicateCandidate],
                               progress: DuplicateProgress = DuplicateProgress()) async throws -> DuplicateReport {
        let started = Date()
        progress.begin(.preparing, files: candidates.count)

        // 1. Same size, distinct files (hard links to one file aren't duplicates).
        var bySize: [Int64: [DuplicateCandidate]] = [:]
        var seenInodes = Set<String>()
        for candidate in candidates where candidate.logicalSize > 0 {
            if candidate.inode != 0, !seenInodes.insert("\(candidate.device):\(candidate.inode)").inserted { continue }
            bySize[candidate.logicalSize, default: []].append(candidate)
        }
        let sizeGroups = bySize.values.filter { $0.count > 1 }

        // 2. Quick hash of samples.
        let quickInputs = sizeGroups.flatMap { $0 }
        progress.begin(.quickCompare, files: quickInputs.count)
        let unreadable = UnreadableCounter()
        let quickHashes = try await concurrentMap(quickInputs) { candidate -> Data? in
            defer { progress.fileDone() }
            do { return try FileHasher.quickHash(path: candidate.path, size: candidate.logicalSize) } catch {
                unreadable.increment()
                return nil
            }
        }
        var byQuick: [QuickKey: [DuplicateCandidate]] = [:]
        for (candidate, hash) in zip(quickInputs, quickHashes) {
            guard let hash else { continue }
            byQuick[QuickKey(size: candidate.logicalSize, hash: hash), default: []].append(candidate)
        }
        let quickGroups = byQuick.filter { $0.value.count > 1 }

        // 3. Full hash where samples don't already cover the whole file.
        var finalGroups: [(hash: Data, size: Int64, files: [DuplicateCandidate])] = []
        var needFull: [DuplicateCandidate] = []
        for (key, files) in quickGroups {
            if key.size <= FileHasher.quickHashCoversWholeFile {
                finalGroups.append((key.hash, key.size, files))
            } else {
                needFull.append(contentsOf: files)
            }
        }
        let fullBytes = needFull.reduce(Int64(0)) { $0 + $1.logicalSize }
        progress.begin(.fullCompare, files: needFull.count, bytes: fullBytes)
        let fullHashes = try await concurrentMap(needFull) { candidate -> Data? in
            defer { progress.fileDone() }
            do {
                return try FileHasher.fullHash(path: candidate.path) { progress.bytesDone($0) }
            } catch is CancellationError {
                return nil
            } catch {
                unreadable.increment()
                return nil
            }
        }
        try Task.checkCancellation()
        var byFull: [QuickKey: [DuplicateCandidate]] = [:]
        for (candidate, hash) in zip(needFull, fullHashes) {
            guard let hash else { continue }
            byFull[QuickKey(size: candidate.logicalSize, hash: hash), default: []].append(candidate)
        }
        for (key, files) in byFull where files.count > 1 {
            finalGroups.append((key.hash, key.size, files))
        }

        // 4. Clone information decides how much space deleting a copy frees.
        let groups = finalGroups.map { group -> DuplicateGroup in
            let files = group.files.map { candidate -> DuplicateFile in
                let clone = FileHasher.cloneInfo(path: candidate.path)
                let isClone = (clone?.referenceCount ?? 0) > 1
                let reclaim = isClone && (clone?.privateSize ?? -1) >= 0
                    ? min(clone!.privateSize, candidate.allocatedSize) : candidate.allocatedSize
                return DuplicateFile(path: candidate.path, allocatedSize: candidate.allocatedSize,
                                     reclaimableBytes: reclaim, modified: candidate.modified,
                                     created: candidate.created, isClone: isClone,
                                     cloneID: isClone ? clone?.cloneID ?? 0 : 0)
            }
            .sorted { $0.date > $1.date }
            return DuplicateGroup(id: group.hash.map { String(format: "%02x", $0) }.joined(), size: group.size, files: files)
        }
        .sorted { $0.wastedBytes != $1.wastedBytes ? $0.wastedBytes > $1.wastedBytes : $0.size > $1.size }

        progress.begin(.finished, files: 0)
        return DuplicateReport(
            groups: groups, candidatesConsidered: candidates.count,
            filesHashed: quickInputs.count, bytesHashed: fullBytes,
            unreadableFiles: unreadable.value, duration: Date().timeIntervalSince(started)
        )
    }

    private struct QuickKey: Hashable {
        let size: Int64
        let hash: Data
    }

    /// Runs blocking `transform` on up to `concurrency` items at a time,
    /// preserving order.
    private func concurrentMap<T: Sendable, R: Sendable>(
        _ items: [T], _ transform: @escaping @Sendable (T) throws -> R?
    ) async throws -> [R?] {
        var results = [R?](repeating: nil, count: items.count)
        try await withThrowingTaskGroup(of: (Int, R?).self) { group in
            var next = 0
            func addNext() {
                guard next < items.count else { return }
                let index = next
                let item = items[index]
                group.addTask { (index, try transform(item)) }
                next += 1
            }
            for _ in 0..<min(concurrency, items.count) { addNext() }
            while let (index, value) = try await group.next() {
                results[index] = value
                try Task.checkCancellation()
                addNext()
            }
        }
        return results
    }
}

private final class UnreadableCounter: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)
    func increment() { count.withLock { $0 += 1 } }
    var value: Int { count.withLock { $0 } }
}
