import Foundation
import Testing
@testable import DiskScoutCore

@Suite("Scan cache")
struct ScanStoreTests {
    private func tempStore() -> ScanStore {
        ScanStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskScoutStore-\(UUID().uuidString)", isDirectory: true))
    }

    @Test func roundTripPreservesEverything() async throws {
        let fixture = try FixtureTree()
        defer { fixture.cleanup() }
        let tree = try await Scanner(options: ScanOptions(threadCount: 2, volumeID: "VOL-123")).scan(fixture.root)

        let store = tempStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try store.save(tree, key: "VOL-123")
        let loaded = try #require(try store.load(key: "VOL-123"))

        #expect(loaded.nodes == tree.nodes)
        #expect(loaded.rootPath == tree.rootPath)
        #expect(loaded.volumeID == "VOL-123")
        #expect(loaded.stats == tree.stats)
        #expect(loaded.categoryTotals == tree.categoryTotals)
        #expect(abs(loaded.scannedAt.timeIntervalSince(tree.scannedAt)) < 0.001)
        for i in tree.nodes.indices {
            #expect(loaded.path(of: i) == tree.path(of: i))
        }
    }

    @Test func missingKeyReturnsNil() throws {
        #expect(try tempStore().load(key: "nothing") == nil)
    }

    @Test func rejectsGarbageAndTruncatedFiles() async throws {
        let store = tempStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)

        try Data("hello world".utf8).write(to: store.fileURL(forKey: "junk"))
        #expect(throws: ScanStore.StoreError.notAScanFile) { try store.load(key: "junk") }

        let fixture = try FixtureTree(includeClone: false)
        defer { fixture.cleanup() }
        let tree = try await Scanner().scan(fixture.root)
        try store.save(tree, key: "good")
        let full = try Data(contentsOf: store.fileURL(forKey: "good"))
        try full.prefix(full.count - 7).write(to: store.fileURL(forKey: "truncated"))
        #expect(throws: ScanStore.StoreError.self) { try store.load(key: "truncated") }
    }

    @Test func keysAreSanitisedIntoFileNames() {
        let url = tempStore().fileURL(forKey: "../../etc/passwd")
        #expect(url.lastPathComponent == "______etc_passwd.dscan")
    }
}
