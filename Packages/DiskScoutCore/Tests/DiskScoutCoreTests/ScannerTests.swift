import Foundation
import Testing
@testable import DiskScoutCore

private func scan(_ root: URL, reader: any DirectoryReader = BulkAttributeReader(), threads: Int = 4) async throws -> FileTree {
    try await Scanner(reader: reader, options: ScanOptions(threadCount: threads)).scan(root)
}

private func child(_ tree: FileTree, of parent: Int = FileTree.root, named name: String) -> Int? {
    tree.children(of: parent).first { tree.name(of: $0) == name }
}

@Suite("Scanner")
struct ScannerTests {
    @Test func totalsCountHardLinksAndClonesOnce() async throws {
        let fixture = try FixtureTree()
        defer { fixture.cleanup() }
        let tree = try await scan(fixture.root)

        let distinct = ["a.txt", "sub/b.jpg", "sub/deeper/c.mp4", "hard1.bin", "orig.bin",
                        "Foo.app/Contents/MacOS/foo", "Foo.app/Contents/Info.plist", "sparse.img", "link_to_sub"]
        let expected = distinct.map(fixture.allocated).reduce(0, +)

        #expect(tree.stats.hardLinkDuplicates == 1)
        #expect(tree.stats.cloneFiles == 2, "APFS clone attributes should be reported on the internal disk")
        #expect(tree.stats.cloneSharedBytes == fixture.allocated("orig.bin"))
        #expect(tree.totalSize == expected)
        // Sparse file: huge logical size, tiny allocation.
        #expect(tree.totalLogicalSize > 100 * 1_048_576)
    }

    @Test func structureFollowsTheRules() async throws {
        let fixture = try FixtureTree()
        defer { fixture.cleanup() }
        let tree = try await scan(fixture.root)

        let names = Set(tree.children(of: FileTree.root).map { tree.name(of: $0) })
        #expect(names == ["a.txt", "sub", "hard1.bin", "hard2.bin", "orig.bin", "clone.bin",
                          "link_to_sub", "Foo.app", "sparse.img"])

        // Package: single item, contents not stored, but sized and counted.
        let app = try #require(child(tree, named: "Foo.app"))
        #expect(tree[app].kind == .package)
        #expect(tree[app].category == .apps)
        #expect(tree[app].childCount == 0)
        #expect(tree[app].itemCount == 2)
        #expect(tree[app].size == fixture.allocated("Foo.app/Contents/MacOS/foo") + fixture.allocated("Foo.app/Contents/Info.plist"))

        // Symlink: recorded, never followed.
        let link = try #require(child(tree, named: "link_to_sub"))
        #expect(tree[link].kind == .symlink)
        #expect(tree.children(of: link).isEmpty)

        // Exactly one of each hard-link / clone pair carries the size.
        let hardFlags = ["hard1.bin", "hard2.bin"].compactMap { child(tree, named: $0) }.map { tree[$0].flags }
        #expect(hardFlags.filter { $0.contains(.hardLinkDuplicate) }.count == 1)
        let cloneFlags = ["orig.bin", "clone.bin"].compactMap { child(tree, named: $0) }.map { tree[$0].flags }
        #expect(cloneFlags.filter { $0.contains(.cloneShared) }.count == 1)

        // Nested folders aggregate.
        let sub = try #require(child(tree, named: "sub"))
        #expect(tree[sub].kind == .directory)
        #expect(tree[sub].itemCount == 2)
        #expect(tree[sub].size == fixture.allocated("sub/b.jpg") + fixture.allocated("sub/deeper/c.mp4"))
        // 8 regular files outside the package (incl. both hard links and both clones) + 2 inside Foo.app.
        #expect(tree[FileTree.root].itemCount == 10)
    }

    @Test func categoriesAndDates() async throws {
        let fixture = try FixtureTree()
        defer { fixture.cleanup() }
        let tree = try await scan(fixture.root)

        let sub = try #require(child(tree, named: "sub"))
        let jpg = try #require(child(tree, of: sub, named: "b.jpg"))
        #expect(tree[jpg].category == .images)
        let deeper = try #require(child(tree, of: sub, named: "deeper"))
        let mp4 = try #require(child(tree, of: deeper, named: "c.mp4"))
        #expect(tree[mp4].category == .videos)
        let txt = try #require(child(tree, named: "a.txt"))
        #expect(tree[txt].category == .documents)

        #expect(tree.categoryTotals[.apps]?.count == 1)
        #expect(tree.categoryTotals[.images]?.bytes == fixture.allocated("sub/b.jpg"))

        let created = try #require(tree[txt].createdDate)
        #expect(abs(created.timeIntervalSinceNow) < 120)
        #expect(tree[txt].addedDate != nil)
        #expect(tree[txt].modifiedDate != nil)
    }

    @Test func unreadableFoldersAreSkippedAndCounted() async throws {
        guard getuid() != 0 else { return } // root can read anything
        let fixture = try FixtureTree(includeLocked: true)
        defer { fixture.cleanup() }
        let tree = try await scan(fixture.root)

        #expect(tree.stats.skippedDirectoryCount == 1)
        #expect(tree.stats.skippedDirectories.first?.path.hasSuffix("/locked") == true)
        #expect(tree.stats.skippedDirectories.first?.isPermissionDenied == true)
        let locked = try #require(child(tree, named: "locked"))
        #expect(tree[locked].flags.contains(.unreadable))
        #expect(tree[locked].size == 0)
    }

    @Test func bulkReaderMatchesFileManagerReader() async throws {
        // No clone here: only the bulk reader can see clone sharing.
        let fixture = try FixtureTree(includeClone: false)
        defer { fixture.cleanup() }
        let bulk = try await scan(fixture.root)
        let reference = try await scan(fixture.root, reader: FileManagerReader())

        func summary(_ tree: FileTree) -> [String: Int64] {
            var result: [String: Int64] = [:]
            for i in tree.nodes.indices { result[tree.path(of: i)] = tree[i].size }
            return result
        }
        #expect(summary(bulk) == summary(reference))
        #expect(bulk.stats.files == reference.stats.files)
        #expect(bulk.stats.directories == reference.stats.directories)
        #expect(bulk.stats.packages == reference.stats.packages)
        #expect(bulk.totalSize == reference.totalSize)
    }

    @Test(arguments: [1, 2, 8])
    func resultIsIndependentOfThreadCount(threads: Int) async throws {
        let fixture = try FixtureTree()
        defer { fixture.cleanup() }
        let single = try await scan(fixture.root, threads: 1)
        let multi = try await scan(fixture.root, threads: threads)
        #expect(single.totalSize == multi.totalSize)
        #expect(single.count == multi.count)
        #expect(Set(single.nodes.indices.map { single.path(of: $0) }) == Set(multi.nodes.indices.map { multi.path(of: $0) }))
    }

    @Test func rootErrors() async throws {
        await #expect(throws: ScanError.self) {
            try await scan(URL(fileURLWithPath: "/definitely/not/here-\(UUID().uuidString)"))
        }
        let fixture = try FixtureTree(includeClone: false)
        defer { fixture.cleanup() }
        await #expect(throws: ScanError.rootNotADirectory(fixture.url("a.txt").path)) {
            try await scan(fixture.url("a.txt"))
        }
    }

    @Test func cancellationStopsTheScan() async throws {
        let task = Task { try await scan(URL(fileURLWithPath: "/System"), threads: 4) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func progressIsReported() async throws {
        let fixture = try FixtureTree()
        defer { fixture.cleanup() }
        let progress = ScanProgress()
        let tree = try await Scanner(options: ScanOptions(threadCount: 2)).scan(fixture.root, progress: progress)
        let snapshot = progress.snapshot
        #expect(snapshot.isFinished)
        #expect(snapshot.files == tree.stats.files)
        #expect(snapshot.bytes == tree.totalSize)
        #expect(snapshot.directories > 0)
    }

    @Test func treeQueries() async throws {
        let fixture = try FixtureTree()
        defer { fixture.cleanup() }
        let tree = try await scan(fixture.root)

        for i in tree.nodes.indices {
            #expect(tree.index(forPath: tree.path(of: i)) == i)
        }
        let sub = try #require(child(tree, named: "sub"))
        let deeper = try #require(child(tree, of: sub, named: "deeper"))
        #expect(tree.lineage(of: deeper) == [FileTree.root, sub, deeper])
        #expect(tree.path(of: deeper) == fixture.url("sub/deeper").path)

        let large = tree.largeItems(minimumSize: 1_000_000)
        #expect(large.count == 1) // orig/clone: only one carries the shared size
        #expect(tree.largestChildren(of: FileTree.root).first.map { tree[$0].size } == tree.largestChildren(of: FileTree.root).map { tree[$0].size }.max())
    }
}

@Suite("Scanner + mounted volumes", .enabled(if: integrationTestsEnabled), .serialized)
struct ScannerMountTests {
    @Test func doesNotDescendIntoMountedVolumes() async throws {
        let fixture = try FixtureTree(includeClone: false)
        defer { fixture.cleanup() }
        let mountPoint = fixture.url("mnt")
        let image = try DiskImageFixture.make(name: "DSScanMount", sizeMB: 16, mountPoint: mountPoint)
        defer { image.cleanup() }
        try Data(count: 2_000_000).write(to: mountPoint.appendingPathComponent("big.bin"))

        let tree = try await scan(fixture.root)
        let mnt = try #require(child(tree, named: "mnt"))
        #expect(tree[mnt].flags.contains(.mountPoint))
        #expect(tree[mnt].size == 0)
        #expect(tree.children(of: mnt).isEmpty)
        #expect(tree.stats.mountPointsSkipped == 1)
        #expect(tree.totalSize < 2_000_000)
    }
}
