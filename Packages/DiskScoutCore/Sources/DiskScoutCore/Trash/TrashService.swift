import Foundation

/// Moves items to the Trash (never deletes them directly) and empties a
/// volume's Trash on explicit request.
///
/// Everything here is synchronous file-system work: call it off the main actor.
public struct TrashService: Sendable {
    /// Moves one item to the Trash and returns where it ended up.
    public typealias Mover = @Sendable (URL) throws -> URL?

    public struct Item: Sendable, Hashable {
        public let url: URL
        public let bytes: Int64
        public init(url: URL, bytes: Int64) {
            self.url = url
            self.bytes = bytes
        }
    }

    public struct Failure: Sendable, Hashable {
        public let url: URL
        public let message: String
    }

    public struct MoveOutcome: Sendable {
        public var trashed: [Item] = []
        public var blocked: [Failure] = []
        public var failed: [Failure] = []
        public var bytesMoved: Int64 { trashed.reduce(0) { $0 + $1.bytes } }
    }

    public struct EmptyOutcome: Sendable {
        public var removedItems = 0
        public var failed: [Failure] = []
    }

    public enum TrashError: Error, Equatable, LocalizedError {
        case notATrashFolder(String)
        public var errorDescription: String? {
            switch self {
            case let .notATrashFolder(path): "“\(path)” isn’t a Trash folder."
            }
        }
    }

    public let pathGuard: PathGuard
    private let mover: Mover

    public init(pathGuard: PathGuard, mover: @escaping Mover = TrashService.systemTrash) {
        self.pathGuard = pathGuard
        self.mover = mover
    }

    public static let systemTrash: Mover = { url in
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return resulting as URL?
    }

    /// Moves `items` to the Trash. Blocked items are skipped. Items inside
    /// another selected folder are skipped too (they go with the folder).
    public func moveToTrash(_ items: [Item]) -> MoveOutcome {
        var outcome = MoveOutcome()
        var accepted: [String] = []
        // Shortest paths first so a selected folder is handled before its contents.
        for item in items.sorted(by: { $0.url.path.count < $1.url.path.count }) {
            let path = item.url.path
            if accepted.contains(where: { PathGuard.isSame(path, orInside: $0) }) { continue }
            if case let .blocked(reason) = pathGuard.verdict(forPath: path) {
                outcome.blocked.append(Failure(url: item.url, message: reason))
                continue
            }
            do {
                _ = try mover(item.url)
                accepted.append(path)
                outcome.trashed.append(item)
            } catch {
                outcome.failed.append(Failure(url: item.url, message: Self.describe(error)))
            }
        }
        return outcome
    }

    // MARK: Trash locations

    /// Where items from a volume go when moved to the Trash: `~/.Trash` for the
    /// boot volume, `<volume>/.Trashes/<uid>` for other volumes.
    public static func trashFolder(forVolumeRoot root: String, isBootVolume: Bool,
                                   homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
                                   uid: uid_t = getuid()) -> URL {
        if isBootVolume {
            return homeDirectory.appendingPathComponent(".Trash", isDirectory: true)
        }
        return URL(fileURLWithPath: root, isDirectory: true)
            .appendingPathComponent(".Trashes", isDirectory: true)
            .appendingPathComponent(String(uid), isDirectory: true)
    }

    static func isTrashFolder(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let name = url.lastPathComponent
        if name == ".Trash" { return true }
        return url.deletingLastPathComponent().lastPathComponent == ".Trashes" && UInt32(name) != nil && !path.isEmpty
    }

    /// Size of a Trash folder (allocated bytes, top-level item count); nil if
    /// it doesn't exist or can't be read.
    public static func measure(_ folder: URL) async -> (bytes: Int64, items: Int)? {
        guard let tree = try? await Scanner(options: ScanOptions(threadCount: 4)).scan(folder) else { return nil }
        return (tree.totalSize, tree.children(of: FileTree.root).count)
    }

    /// Permanently deletes everything inside `folder`, which must be a Trash
    /// folder (`.Trash` or `.Trashes/<uid>`). This cannot be undone.
    public func emptyTrash(at folder: URL) throws -> EmptyOutcome {
        guard Self.isTrashFolder(folder) else { throw TrashError.notATrashFolder(folder.path) }
        var outcome = EmptyOutcome()
        let contents: [URL]
        do {
            contents = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [])
        } catch {
            if (error as NSError).code == NSFileReadNoSuchFileError { return outcome }
            throw error
        }
        for url in contents {
            do {
                try FileManager.default.removeItem(at: url)
                outcome.removedItems += 1
            } catch {
                outcome.failed.append(Failure(url: url, message: Self.describe(error)))
            }
        }
        return outcome
    }

    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain {
            return String(cString: strerror(Int32(underlying.code)))
        }
        return ns.localizedDescription
    }
}
