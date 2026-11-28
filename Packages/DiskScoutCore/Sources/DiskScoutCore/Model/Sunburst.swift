import Foundation

/// One ring segment of a sunburst chart.
public struct SunburstArc: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        /// A real item in the tree.
        case item(Int)
        /// Several items too small to draw, merged ("23 smaller items").
        case aggregate(parent: Int, count: Int)
    }

    public let kind: Kind
    /// Ring number: 1 = children of the center folder.
    public let depth: Int
    /// Radians, 0 at 12 o'clock, increasing clockwise.
    public let startAngle: Double
    public let endAngle: Double
    public let bytes: Int64
    /// Position of the ring-1 ancestor among its siblings (drives the colour).
    public let colorIndex: Int
    /// The arc's item is a folder that can be zoomed into.
    public let isFolder: Bool

    public var id: String {
        switch kind {
        case let .item(index): "i\(index)"
        case let .aggregate(parent, _): "a\(parent)-\(depth)"
        }
    }

    public var span: Double { endAngle - startAngle }
    public var midAngle: Double { (startAngle + endAngle) / 2 }

    public var index: Int? {
        if case let .item(index) = kind { return index }
        return nil
    }
}

public struct SunburstLayout: Sendable {
    public let center: Int
    public let totalBytes: Int64
    public let maxDepth: Int
    public let arcs: [SunburstArc]

    /// Arc under a point given in polar form (angle as in `SunburstArc`, ring number).
    public func arc(atAngle angle: Double, depth: Int) -> SunburstArc? {
        guard depth >= 1 else { return nil }
        let normalized = Sunburst.normalize(angle)
        return arcs.first { $0.depth == depth && normalized >= $0.startAngle && normalized < $0.endAngle }
    }
}

public enum Sunburst {
    /// Lays out `center`'s contents as rings, largest first, clockwise from 12
    /// o'clock. Folders expand up to `maxDepth` rings; files and packages are
    /// leaves. Siblings narrower than `minimumAngle` radians are merged into
    /// one "smaller items" arc. Items removed via `edits` are left out.
    public static func layout(tree: FileTree, edits: TreeEdits = TreeEdits(), center: Int,
                              maxDepth: Int = 5, minimumAngle: Double = 0.006) -> SunburstLayout {
        var arcs: [SunburstArc] = []
        let total = edits.size(of: center, in: tree)

        func place(_ parent: Int, depth: Int, start: Double, end: Double, colorIndex: Int?) {
            let parentBytes = edits.size(of: parent, in: tree)
            guard parentBytes > 0, end > start else { return }
            let children = tree.children(of: parent)
                .filter { !edits.removed.contains($0) }
                .map { (index: $0, bytes: edits.size(of: $0, in: tree)) }
                .filter { $0.bytes > 0 }
                .sorted { $0.bytes > $1.bytes }

            var cursor = start
            var smallBytes: Int64 = 0
            var smallCount = 0
            for (position, child) in children.enumerated() {
                let span = (end - start) * Double(child.bytes) / Double(parentBytes)
                if span < minimumAngle {
                    smallBytes += child.bytes
                    smallCount += 1
                    continue
                }
                let color = colorIndex ?? position
                let isFolder = tree[child.index].kind == .directory
                arcs.append(SunburstArc(kind: .item(child.index), depth: depth, startAngle: cursor,
                                        endAngle: cursor + span, bytes: child.bytes, colorIndex: color,
                                        isFolder: isFolder))
                if isFolder, depth < maxDepth {
                    place(child.index, depth: depth + 1, start: cursor, end: cursor + span, colorIndex: color)
                }
                cursor += span
            }
            // Always draw the remainder, however thin, so every ring adds up to its parent.
            if smallCount > 0 {
                let span = (end - start) * Double(smallBytes) / Double(parentBytes)
                arcs.append(SunburstArc(kind: .aggregate(parent: parent, count: smallCount), depth: depth,
                                        startAngle: cursor, endAngle: min(end, cursor + span), bytes: smallBytes,
                                        colorIndex: colorIndex ?? -1, isFolder: false))
            }
        }

        place(center, depth: 1, start: 0, end: 2 * .pi, colorIndex: nil)
        return SunburstLayout(center: center, totalBytes: total, maxDepth: maxDepth, arcs: arcs)
    }

    static func normalize(_ angle: Double) -> Double {
        let full = 2 * Double.pi
        let value = angle.truncatingRemainder(dividingBy: full)
        return value < 0 ? value + full : value
    }

    /// Converts a point (relative to the chart's center, y pointing down) to
    /// a clockwise-from-12-o'clock angle.
    public static func angle(dx: Double, dy: Double) -> Double {
        normalize(atan2(dx, -dy))
    }
}
