import Foundation
import Testing
@testable import DiskScoutCore

private func fixtureTree() async throws -> (FixtureTree, FileTree) {
    let fixture = try FixtureTree()
    let tree = try await Scanner(options: ScanOptions(threadCount: 2)).scan(fixture.root)
    return (fixture, tree)
}

private func names(_ tree: FileTree, _ result: QueryResult) -> [String] {
    result.indices.map { tree.name(of: $0) }
}

@Suite("File queries")
struct FileQueryTests {
    @Test func childrenSortedBySize() async throws {
        let (fixture, tree) = try await fixtureTree()
        defer { fixture.cleanup() }
        let result = FileQuery(source: .children(of: FileTree.root), sort: .size).run(on: tree)
        #expect(result.matchCount == 9)
        let sizes = result.indices.map { tree[$0].size }
        #expect(sizes == sizes.sorted(by: >))
        #expect(result.matchBytes == tree.totalSize)

        let ascending = FileQuery(source: .children(of: FileTree.root), sort: .size, ascending: true).run(on: tree)
        #expect(ascending.indices == result.indices.reversed() || ascending.indices.map { tree[$0].size } == sizes.reversed())
    }

    @Test func subtreeListsFilesAndPackagesOnly() async throws {
        let (fixture, tree) = try await fixtureTree()
        defer { fixture.cleanup() }
        let result = FileQuery(source: .subtree(of: FileTree.root), sort: .name, ascending: true).run(on: tree)
        #expect(names(tree, result) == ["a.txt", "b.jpg", "c.mp4", "clone.bin", "Foo.app", "hard1.bin", "hard2.bin", "orig.bin", "sparse.img"])
    }

    @Test func subtreeOfAFolder() async throws {
        let (fixture, tree) = try await fixtureTree()
        defer { fixture.cleanup() }
        let sub = try #require(tree.index(forPath: fixture.url("sub").path))
        let result = FileQuery(source: .subtree(of: sub), sort: .name, ascending: true).run(on: tree)
        #expect(names(tree, result) == ["b.jpg", "c.mp4"])
    }

    @Test func filters() async throws {
        let (fixture, tree) = try await fixtureTree()
        defer { fixture.cleanup() }
        var filter = FileFilter()

        filter.categories = [.images, .videos]
        #expect(Set(names(tree, FileQuery(source: .subtree(of: 0), filter: filter).run(on: tree))) == ["b.jpg", "c.mp4"])

        filter = FileFilter()
        filter.minSize = 500_000
        #expect(FileQuery(source: .subtree(of: 0), filter: filter).run(on: tree).matchCount == 1)

        filter = FileFilter()
        filter.nameContains = "HARD"
        #expect(Set(names(tree, FileQuery(source: .subtree(of: 0), filter: filter).run(on: tree))) == ["hard1.bin", "hard2.bin"])

        filter.nameContains = "  "
        #expect(!filter.isActive)

        filter = FileFilter()
        filter.since = Date().addingTimeInterval(-3600)
        #expect(FileQuery(source: .subtree(of: 0), filter: filter).run(on: tree).matchCount == 9)
        filter.since = Date().addingTimeInterval(3600)
        #expect(FileQuery(source: .subtree(of: 0), filter: filter).run(on: tree).matchCount == 0)
    }

    @Test func nonASCIISearch() async throws {
        let fixture = try FixtureTree(includeClone: false)
        defer { fixture.cleanup() }
        try Data([1, 2, 3]).write(to: fixture.url("Résumé Café.pdf"))
        let tree = try await Scanner().scan(fixture.root)
        var filter = FileFilter()
        filter.nameContains = "résumé"
        #expect(names(tree, FileQuery(source: .subtree(of: 0), filter: filter).run(on: tree)) == ["Résumé Café.pdf"])
        filter.nameContains = "cafe" // diacritic-insensitive
        #expect(FileQuery(source: .subtree(of: 0), filter: filter).run(on: tree).matchCount == 1)
    }

    @Test func limitTruncatesButCountsEverything() async throws {
        let (fixture, tree) = try await fixtureTree()
        defer { fixture.cleanup() }
        let result = FileQuery(source: .subtree(of: 0), limit: 3).run(on: tree)
        #expect(result.indices.count == 3)
        #expect(result.matchCount == 9)
        #expect(result.isTruncated)
    }

    @Test func sortByKindPutsFoldersFirst() async throws {
        let (fixture, tree) = try await fixtureTree()
        defer { fixture.cleanup() }
        let result = FileQuery(source: .children(of: 0), sort: .kind, ascending: true).run(on: tree)
        #expect(tree[result.indices[0]].kind == .directory)
    }
}

@Suite("Tree edits")
struct TreeEditsTests {
    @Test func removingAFileShrinksAncestorsAndCategories() async throws {
        let (fixture, tree) = try await fixtureTree()
        defer { fixture.cleanup() }
        let sub = try #require(tree.index(forPath: fixture.url("sub").path))
        let jpg = try #require(tree.index(forPath: fixture.url("sub/b.jpg").path))
        let jpgSize = tree[jpg].size

        var edits = TreeEdits()
        edits.remove(jpg, in: tree)
        #expect(edits.isRemoved(jpg, in: tree))
        #expect(edits.size(of: sub, in: tree) == tree[sub].size - jpgSize)
        #expect(edits.size(of: FileTree.root, in: tree) == tree.totalSize - jpgSize)
        #expect(edits.itemCount(of: sub, in: tree) == tree[sub].itemCount - 1)
        #expect(edits.categoryTotals(in: tree)[.images]?.count == (tree.categoryTotals[.images]?.count ?? 0) - 1)

        let query = FileQuery(source: .subtree(of: 0)).run(on: tree, edits: edits)
        #expect(!query.indices.contains(jpg))
        #expect(query.matchCount == 8)
    }

    @Test func removingAFolderHidesEverythingInside() async throws {
        let (fixture, tree) = try await fixtureTree()
        defer { fixture.cleanup() }
        let sub = try #require(tree.index(forPath: fixture.url("sub").path))
        let mp4 = try #require(tree.index(forPath: fixture.url("sub/deeper/c.mp4").path))

        var edits = TreeEdits()
        edits.remove(sub, in: tree)
        #expect(edits.isRemoved(mp4, in: tree))
        #expect(edits.size(of: FileTree.root, in: tree) == tree.totalSize - tree[sub].size)
        #expect(edits.categoryTotals(in: tree)[.videos]?.count == 0)
        #expect(edits.categoryTotals(in: tree)[.images]?.count == 0)

        // Removing something already inside a removed folder changes nothing.
        let before = edits
        edits.remove(mp4, in: tree)
        #expect(edits == before)

        let result = FileQuery(source: .children(of: 0)).run(on: tree, edits: edits)
        #expect(!result.indices.contains(sub))
        #expect(FileQuery(source: .subtree(of: sub)).run(on: tree, edits: edits).matchCount == 0)
    }

    @Test func childThenParentIsNotDoubleCounted() async throws {
        let (fixture, tree) = try await fixtureTree()
        defer { fixture.cleanup() }
        let sub = try #require(tree.index(forPath: fixture.url("sub").path))
        let jpg = try #require(tree.index(forPath: fixture.url("sub/b.jpg").path))
        var edits = TreeEdits()
        edits.remove(jpg, in: tree)
        edits.remove(sub, in: tree)
        #expect(edits.size(of: FileTree.root, in: tree) == tree.totalSize - tree[sub].size)
        #expect(edits.categoryTotals(in: tree)[.images]?.count == 0)
    }

    @Test func editsPersistNextToTheScan() async throws {
        let (fixture, tree) = try await fixtureTree()
        defer { fixture.cleanup() }
        let store = ScanStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("DSEdits-\(UUID())"))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try store.save(tree, key: "v")
        var edits = TreeEdits()
        edits.remove(try #require(tree.index(forPath: fixture.url("a.txt").path)), in: tree)
        try store.saveEdits(edits, key: "v")
        #expect(store.loadEdits(key: "v") == edits)

        // A new scan clears old edits.
        try store.save(tree, key: "v")
        #expect(store.loadEdits(key: "v").isEmpty)
    }
}
