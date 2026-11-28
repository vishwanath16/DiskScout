import Foundation

public enum SortKey: String, Sendable, CaseIterable, Codable {
    case name, size, kind, created, modified
}

public enum DateField: String, Sendable, CaseIterable, Codable {
    case created, modified, added
}

public struct FileFilter: Sendable, Equatable {
    /// Empty = any category.
    public var categories: Set<FileCategory> = []
    public var minSize: Int64?
    public var maxSize: Int64?
    public var dateField: DateField = .created
    public var since: Date?
    public var until: Date?
    /// Case- and diacritic-insensitive substring match on the name.
    public var nameContains = ""

    public init() {}

    public var isActive: Bool {
        !categories.isEmpty || minSize != nil || maxSize != nil || since != nil || until != nil
            || !nameContains.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

public struct QueryResult: Sendable, Equatable {
    /// Matching item indices, sorted, at most `limit` of them.
    public var indices: [Int] = []
    /// Total matches before the limit.
    public var matchCount = 0
    public var matchBytes: Int64 = 0

    public init() {}
    public var isTruncated: Bool { matchCount > indices.count }
}

/// Filters and sorts items of a `FileTree`. Pure and `Sendable`: run it off the
/// main actor. Linear in the number of items visited (~1–2M/s).
public struct FileQuery: Sendable {
    public enum Source: Sendable, Equatable {
        /// Direct children of a folder (folders included). For browsing.
        case children(of: Int)
        /// Every file and package anywhere below a folder (no folders). For flat lists.
        case subtree(of: Int)
    }

    public var source: Source
    public var filter: FileFilter
    public var sort: SortKey
    public var ascending: Bool
    public var limit: Int

    public init(source: Source, filter: FileFilter = FileFilter(), sort: SortKey = .size,
                ascending: Bool = false, limit: Int = 10_000) {
        self.source = source
        self.filter = filter
        self.sort = sort
        self.ascending = ascending
        self.limit = limit
    }

    public func run(on tree: FileTree, edits: TreeEdits = TreeEdits()) -> QueryResult {
        let matcher = NameMatcher(filter.nameContains)
        let since = filter.since.map { Int32(clamping: Int64($0.timeIntervalSinceReferenceDate.rounded(.down))) }
        let until = filter.until.map { Int32(clamping: Int64($0.timeIntervalSinceReferenceDate.rounded(.up))) }
        let checkRemoved = !edits.isEmpty

        var matches: [Int] = []
        var bytes: Int64 = 0

        func consider(_ index: Int, node: FileNode) {
            if !filter.categories.isEmpty {
                guard node.kind == .file || node.kind == .package, filter.categories.contains(node.category) else { return }
            }
            let size = checkRemoved ? edits.size(of: index, in: tree) : node.size
            if let min = filter.minSize, size < min { return }
            if let max = filter.maxSize, size > max { return }
            if since != nil || until != nil {
                let date: Int32
                switch filter.dateField {
                case .created: date = node.created
                case .modified: date = node.modified
                case .added: date = node.added == FileNode.unknownDate ? node.created : node.added
                }
                if date == FileNode.unknownDate { return }
                if let since, date < since { return }
                if let until, date > until { return }
            }
            if let matcher, !matcher.matches(tree, node) { return }
            matches.append(index)
            bytes += size
        }

        tree.nodes.withUnsafeBufferPointer { nodes in
            switch source {
            case let .children(parent):
                for index in tree.children(of: parent) {
                    if checkRemoved, edits.removed.contains(index) { continue }
                    consider(index, node: nodes[index])
                }
            case let .subtree(root):
                if checkRemoved, edits.isRemoved(root, in: tree) { return }
                if root == FileTree.root, !checkRemoved {
                    // Whole tree: a straight scan beats walking it.
                    for index in 1..<nodes.count {
                        let node = nodes[index]
                        if node.kind == .file || node.kind == .package { consider(index, node: node) }
                    }
                } else {
                    var stack = [root]
                    while let current = stack.popLast() {
                        for index in tree.children(of: current) {
                            if checkRemoved, edits.removed.contains(index) { continue }
                            let node = nodes[index]
                            switch node.kind {
                            case .directory: stack.append(index)
                            case .file, .package: consider(index, node: node)
                            case .symlink, .other: break
                            }
                        }
                    }
                }
            }
        }

        sortIndices(&matches, tree: tree, edits: edits)
        var result = QueryResult()
        result.matchCount = matches.count
        result.matchBytes = bytes
        result.indices = matches.count > limit ? Array(matches.prefix(limit)) : matches
        return result
    }

    private func sortIndices(_ indices: inout [Int], tree: FileTree, edits: TreeEdits) {
        let nodes = tree.nodes
        let ascending = ascending
        switch sort {
        case .size:
            if edits.isEmpty {
                indices.sort { ascending ? nodes[$0].size < nodes[$1].size : nodes[$0].size > nodes[$1].size }
            } else {
                var keyed = indices.map { (size: edits.size(of: $0, in: tree), index: $0) }
                keyed.sort { ascending ? $0.size < $1.size : $0.size > $1.size }
                indices = keyed.map(\.index)
            }
        case .created:
            indices.sort { ascending ? nodes[$0].created < nodes[$1].created : nodes[$0].created > nodes[$1].created }
        case .modified:
            indices.sort { ascending ? nodes[$0].modified < nodes[$1].modified : nodes[$0].modified > nodes[$1].modified }
        case .name, .kind:
            // Precompute keys once; comparing Strings repeatedly is the slow part.
            // Finder-style ordering ("file2" < "file10") is ~20× slower, so big
            // lists use a plain case-insensitive order instead.
            let natural = indices.count <= Self.naturalSortLimit
            let names = indices.map { natural ? tree.name(of: $0) : tree.name(of: $0).lowercased() }
            var order = Array(indices.indices)
            let kindKeys: [String]? = sort == .kind ? indices.map { Self.kindKey(nodes[$0], name: tree.name(of: $0)) } : nil
            order.sort { a, b in
                if let kindKeys, kindKeys[a] != kindKeys[b] {
                    return ascending ? kindKeys[a] < kindKeys[b] : kindKeys[a] > kindKeys[b]
                }
                if natural {
                    let result = names[a].localizedStandardCompare(names[b])
                    return ascending ? result == .orderedAscending : result == .orderedDescending
                }
                return ascending ? names[a] < names[b] : names[a] > names[b]
            }
            indices = order.map { indices[$0] }
        }
    }

    static let naturalSortLimit = 50_000

    /// Folders first, then packages, then files grouped by category and extension.
    static func kindKey(_ node: FileNode, name: String) -> String {
        switch node.kind {
        case .directory: return "0"
        case .package: return "1\(node.category.index)"
        case .symlink: return "3"
        case .other: return "4"
        case .file:
            let ext = (name as NSString).pathExtension.lowercased()
            return "2\(node.category.index)\(ext)"
        }
    }
}

/// Fast case-insensitive substring matcher: byte comparison for ASCII needles,
/// Foundation comparison otherwise.
struct NameMatcher {
    private let asciiNeedle: [UInt8]?
    private let needle: String

    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        needle = trimmed
        asciiNeedle = trimmed.utf8.allSatisfy { $0 < 0x80 } ? trimmed.utf8.map(Self.fold) : nil
    }

    @inline(__always)
    static func fold(_ byte: UInt8) -> UInt8 {
        (byte >= 0x41 && byte <= 0x5A) ? byte | 0x20 : byte
    }

    func matches(_ tree: FileTree, _ node: FileNode) -> Bool {
        let start = Int(node.nameOffset)
        let length = Int(node.nameLength)
        if let asciiNeedle {
            return tree.names.withUnsafeBufferPointer { buffer in
                let haystack = UnsafeBufferPointer(rebasing: buffer[start..<(start + length)])
                if asciiNeedle.count > haystack.count { return false }
                var i = 0
                outer: while i <= haystack.count - asciiNeedle.count {
                    for j in 0..<asciiNeedle.count where Self.fold(haystack[i + j]) != asciiNeedle[j] {
                        i += 1
                        continue outer
                    }
                    return true
                }
                return false
            }
        }
        let name = tree.names.withUnsafeBufferPointer {
            String(decoding: UnsafeBufferPointer(rebasing: $0[start..<(start + length)]), as: UTF8.self)
        }
        return name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}
