import Foundation

/// Items removed (moved to the Trash) since a `FileTree` was scanned. Lets the
/// UI reflect deletions immediately without rescanning: removed items (and
/// everything under them) disappear, and ancestor sizes and category totals
/// shrink. Persisted next to the cached scan.
public struct TreeEdits: Sendable, Equatable, Codable {
    public private(set) var removed: Set<Int> = []
    /// Size change per ancestor directory (negative).
    public private(set) var sizeDelta: [Int: Int64] = [:]
    public private(set) var itemDelta: [Int: Int32] = [:]
    /// Keyed by `FileCategory.rawValue`.
    private var categoryDelta: [String: CategoryTotal] = [:]

    public init() {}

    public var isEmpty: Bool { removed.isEmpty }

    /// Whether `index` or any of its ancestors was removed.
    public func isRemoved(_ index: Int, in tree: FileTree) -> Bool {
        if removed.isEmpty { return false }
        var current = index
        while current >= 0 {
            if removed.contains(current) { return true }
            current = Int(tree.nodes[current].parent)
        }
        return false
    }

    public func size(of index: Int, in tree: FileTree) -> Int64 {
        tree.nodes[index].size + (sizeDelta[index] ?? 0)
    }

    public func itemCount(of index: Int, in tree: FileTree) -> Int32 {
        tree.nodes[index].itemCount + (itemDelta[index] ?? 0)
    }

    public func categoryTotals(in tree: FileTree) -> [FileCategory: CategoryTotal] {
        var totals = tree.categoryTotals
        for (key, delta) in categoryDelta {
            guard let category = FileCategory(rawValue: key) else { continue }
            var total = totals[category] ?? CategoryTotal()
            total.count = max(0, total.count + delta.count)
            total.bytes = max(0, total.bytes + delta.bytes)
            totals[category] = total
        }
        return totals
    }

    /// Records that `index` (and its contents) is gone.
    public mutating func remove(_ index: Int, in tree: FileTree) {
        guard index != FileTree.root, !isRemoved(index, in: tree) else { return }
        let bytes = size(of: index, in: tree)
        let items = itemCount(of: index, in: tree)

        // Category totals: the item itself, or every surviving file below it.
        var stack = [index]
        while let current = stack.popLast() {
            if current != index, removed.contains(current) { continue }
            let node = tree.nodes[current]
            switch node.kind {
            case .file, .package:
                var delta = categoryDelta[node.category.rawValue] ?? CategoryTotal()
                delta.count -= 1
                delta.bytes -= size(of: current, in: tree)
                categoryDelta[node.category.rawValue] = delta
            case .directory:
                stack.append(contentsOf: tree.children(of: current))
            case .symlink, .other:
                break
            }
        }

        removed.insert(index)
        var ancestor = Int(tree.nodes[index].parent)
        while ancestor >= 0 {
            sizeDelta[ancestor, default: 0] -= bytes
            itemDelta[ancestor, default: 0] -= items
            ancestor = Int(tree.nodes[ancestor].parent)
        }
    }
}
