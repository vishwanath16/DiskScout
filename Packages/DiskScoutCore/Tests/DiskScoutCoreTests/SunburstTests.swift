import Foundation
import Testing
@testable import DiskScoutCore

@Suite("Storage map layout")
struct SunburstTests {
    private func tree() async throws -> (FixtureTree, FileTree) {
        let fixture = try FixtureTree(includeClone: false)
        return (fixture, try await Scanner().scan(fixture.root))
    }

    @Test func ringOneIsProportionalAndLargestFirst() async throws {
        let (fixture, tree) = try await tree()
        defer { fixture.cleanup() }
        let layout = Sunburst.layout(tree: tree, center: FileTree.root, minimumAngle: 0)
        let ring1 = layout.arcs.filter { $0.depth == 1 }
        #expect(ring1.first?.startAngle == 0)
        #expect(abs((ring1.last?.endAngle ?? 0) - 2 * .pi) < 1e-9)
        #expect(ring1.map(\.bytes) == ring1.map(\.bytes).sorted(by: >))
        for arc in ring1 {
            let expected = 2 * Double.pi * Double(arc.bytes) / Double(layout.totalBytes)
            #expect(abs(arc.span - expected) < 1e-9)
        }
        // Consecutive, no gaps or overlaps.
        for (a, b) in zip(ring1, ring1.dropFirst()) { #expect(abs(a.endAngle - b.startAngle) < 1e-9) }
    }

    @Test func foldersExpandFilesAndPackagesDont() async throws {
        let (fixture, tree) = try await tree()
        defer { fixture.cleanup() }
        let layout = Sunburst.layout(tree: tree, center: FileTree.root, minimumAngle: 0)
        let sub = try #require(tree.index(forPath: fixture.url("sub").path))
        let subArc = try #require(layout.arcs.first { $0.index == sub })
        #expect(subArc.isFolder)
        // sub's children sit in ring 2 within sub's angular range.
        let inner = layout.arcs.filter { $0.depth == 2 }
        #expect(!inner.isEmpty)
        #expect(inner.allSatisfy { $0.startAngle >= subArc.startAngle - 1e-9 && $0.endAngle <= subArc.endAngle + 1e-9 })
        #expect(inner.allSatisfy { $0.colorIndex == subArc.colorIndex })
        // Foo.app is a package: a leaf.
        let app = try #require(tree.index(forPath: fixture.url("Foo.app").path))
        #expect(layout.arcs.first { $0.index == app }?.isFolder == false)
    }

    @Test func maxDepthIsRespected() async throws {
        let (fixture, tree) = try await tree()
        defer { fixture.cleanup() }
        let shallow = Sunburst.layout(tree: tree, center: FileTree.root, maxDepth: 1, minimumAngle: 0)
        #expect(shallow.arcs.allSatisfy { $0.depth == 1 })
        let deep = Sunburst.layout(tree: tree, center: FileTree.root, maxDepth: 5, minimumAngle: 0)
        #expect(deep.arcs.contains { $0.depth == 3 }) // sub/deeper/c.mp4
    }

    @Test func tinyItemsAreMerged() async throws {
        let (fixture, tree) = try await tree()
        defer { fixture.cleanup() }
        // A huge minimum angle forces everything but the biggest items into "smaller items".
        let layout = Sunburst.layout(tree: tree, center: FileTree.root, minimumAngle: 1.0)
        let aggregate = try #require(layout.arcs.first { if case .aggregate = $0.kind { $0.depth == 1 } else { false } })
        if case let .aggregate(parent, count) = aggregate.kind {
            #expect(parent == FileTree.root)
            #expect(count >= 3)
        }
        let ring1Bytes = layout.arcs.filter { $0.depth == 1 }.reduce(0) { $0 + $1.bytes }
        #expect(ring1Bytes == layout.totalBytes)
    }

    @Test func zoomingRecentres() async throws {
        let (fixture, tree) = try await tree()
        defer { fixture.cleanup() }
        let sub = try #require(tree.index(forPath: fixture.url("sub").path))
        let layout = Sunburst.layout(tree: tree, center: sub, minimumAngle: 0)
        #expect(layout.totalBytes == tree[sub].size)
        let names = Set(layout.arcs.filter { $0.depth == 1 }.compactMap(\.index).map { tree.name(of: $0) })
        #expect(names == ["b.jpg", "deeper"])
    }

    @Test func removedItemsDisappear() async throws {
        let (fixture, tree) = try await tree()
        defer { fixture.cleanup() }
        let sub = try #require(tree.index(forPath: fixture.url("sub").path))
        var edits = TreeEdits()
        edits.remove(sub, in: tree)
        let layout = Sunburst.layout(tree: tree, edits: edits, center: FileTree.root, minimumAngle: 0)
        #expect(!layout.arcs.contains { $0.index == sub })
        #expect(layout.totalBytes == tree.totalSize - tree[sub].size)
        #expect(abs((layout.arcs.filter { $0.depth == 1 }.last?.endAngle ?? 0) - 2 * .pi) < 1e-9)
    }

    @Test func hitTesting() async throws {
        let (fixture, tree) = try await tree()
        defer { fixture.cleanup() }
        let layout = Sunburst.layout(tree: tree, center: FileTree.root, minimumAngle: 0)
        for arc in layout.arcs {
            #expect(layout.arc(atAngle: arc.midAngle, depth: arc.depth)?.id == arc.id)
        }
        #expect(layout.arc(atAngle: 1, depth: 0) == nil)
        #expect(layout.arc(atAngle: 1, depth: 9) == nil)
        // Angle convention: 12 o'clock = 0, 3 o'clock = π/2, 6 o'clock = π.
        #expect(abs(Sunburst.angle(dx: 0, dy: -10)) < 1e-9)
        #expect(abs(Sunburst.angle(dx: 10, dy: 0) - .pi / 2) < 1e-9)
        #expect(abs(Sunburst.angle(dx: 0, dy: 10) - .pi) < 1e-9)
        #expect(abs(Sunburst.angle(dx: -10, dy: 0) - 3 * .pi / 2) < 1e-9)
    }

    @Test func largeRealTreeStaysBounded() async throws {
        // ~/Library-sized trees must stay drawable: arcs bounded by the minimum angle.
        let tree = try await Scanner().scan(URL(fileURLWithPath: "/usr"))
        let started = Date()
        let layout = Sunburst.layout(tree: tree, center: FileTree.root)
        #expect(Date().timeIntervalSince(started) < 1)
        #expect(layout.arcs.count < 6_000)
    }
}
