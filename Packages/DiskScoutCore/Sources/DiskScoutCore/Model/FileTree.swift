import Foundation

public struct SkippedDirectory: Sendable, Codable, Hashable {
    public let path: String
    public let errorCode: Int32
    public var isPermissionDenied: Bool { errorCode == EACCES || errorCode == EPERM }
    public var reason: String { String(cString: strerror(errorCode)) }
}

public struct ScanStats: Sendable, Codable, Equatable {
    public var files = 0
    public var directories = 0
    public var packages = 0
    public var symlinks = 0
    /// Folders that couldn't be listed (permission denied, vanished mid-scan…).
    public var skippedDirectoryCount = 0
    /// The first `ScanOptions.maxRecordedSkippedPaths` of them.
    public var skippedDirectories: [SkippedDirectory] = []
    public var mountPointsSkipped = 0
    public var datalessDirectoriesSkipped = 0
    public var hardLinkDuplicates = 0
    public var cloneFiles = 0
    /// Bytes not double-counted because APFS clones share them.
    public var cloneSharedBytes: Int64 = 0
    public var duration: TimeInterval = 0
    public var threadCount = 0
    public var readerName = ""

    public init() {}
}

public struct CategoryTotal: Sendable, Codable, Equatable {
    public var count: Int = 0
    public var bytes: Int64 = 0

    public init(count: Int = 0, bytes: Int64 = 0) {
        self.count = count
        self.bytes = bytes
    }
}

/// An immutable snapshot of a scanned folder hierarchy.
///
/// Items are addressed by `Int` index; index 0 is the scan root. Children of a
/// directory are contiguous (`children(of:)`). Unsorted: sort for display.
public final class FileTree: Sendable {
    public let rootPath: String
    public let scannedAt: Date
    public let stats: ScanStats
    /// The volume this scan belongs to, when known.
    public let volumeID: String?
    public let categoryTotals: [FileCategory: CategoryTotal]
    public let nodes: [FileNode]
    let names: [UInt8]
    /// FSEvents event ID when the scan started. Replaying events since this ID
    /// catches changes made after the scan without rescanning.
    public let eventID: UInt64?

    public static let root = 0

    init(rootPath: String, scannedAt: Date, stats: ScanStats, volumeID: String?,
         categoryTotals: [FileCategory: CategoryTotal], nodes: [FileNode], names: [UInt8], eventID: UInt64? = nil) {
        self.eventID = eventID
        self.rootPath = rootPath
        self.scannedAt = scannedAt
        self.stats = stats
        self.volumeID = volumeID
        self.categoryTotals = categoryTotals
        self.nodes = nodes
        self.names = names
    }

    public var count: Int { nodes.count }
    public var totalSize: Int64 { nodes.first?.size ?? 0 }
    public var totalLogicalSize: Int64 { nodes.first?.logicalSize ?? 0 }

    public subscript(index: Int) -> FileNode { nodes[index] }

    public func name(of index: Int) -> String {
        let node = nodes[index]
        let start = Int(node.nameOffset)
        return names.withUnsafeBufferPointer { buffer in
            String(decoding: UnsafeBufferPointer(rebasing: buffer[start..<(start + Int(node.nameLength))]), as: UTF8.self)
        }
    }

    public func path(of index: Int) -> String {
        if index == Self.root { return rootPath }
        var components: [String] = []
        var current = index
        while current > Self.root {
            components.append(name(of: current))
            current = Int(nodes[current].parent)
        }
        let base = rootPath.hasSuffix("/") ? String(rootPath.dropLast()) : rootPath
        return base + "/" + components.reversed().joined(separator: "/")
    }

    public func url(of index: Int) -> URL {
        let node = nodes[index]
        return URL(fileURLWithPath: path(of: index), isDirectory: node.kind == .directory || node.kind == .package)
    }

    public func children(of index: Int) -> Range<Int> {
        let node = nodes[index]
        guard node.firstChild >= 0 else { return 0..<0 }
        return Int(node.firstChild)..<Int(node.firstChild + node.childCount)
    }

    /// Ancestors from the root down to (and including) `index`. For breadcrumbs.
    public func lineage(of index: Int) -> [Int] {
        var chain: [Int] = []
        var current = index
        while current >= 0 {
            chain.append(current)
            current = Int(nodes[current].parent)
        }
        return chain.reversed()
    }

    /// Children sorted largest first.
    public func largestChildren(of index: Int, limit: Int = .max) -> [Int] {
        let range = children(of: index)
        return Array(range.sorted { nodes[$0].size > nodes[$1].size }.prefix(limit))
    }

    /// Files and packages of at least `minimumSize` bytes, largest first.
    public func largeItems(minimumSize: Int64, limit: Int = .max) -> [Int] {
        var result: [Int] = []
        for i in nodes.indices {
            let node = nodes[i]
            if node.size >= minimumSize, node.kind == .file || node.kind == .package {
                result.append(i)
            }
        }
        result.sort { nodes[$0].size > nodes[$1].size }
        return limit < result.count ? Array(result.prefix(limit)) : result
    }

    /// Index of the item at `path` (absolute, inside this tree), if present.
    public func index(forPath path: String) -> Int? {
        let base = rootPath.hasSuffix("/") ? String(rootPath.dropLast()) : rootPath
        if path == rootPath || path == base { return Self.root }
        guard path.hasPrefix(base + "/") else { return nil }
        let relative = path.dropFirst(base.count + 1)
        var current = Self.root
        for component in relative.split(separator: "/") {
            guard let next = children(of: current).first(where: { name(of: $0) == component }) else { return nil }
            current = next
        }
        return current
    }
}
