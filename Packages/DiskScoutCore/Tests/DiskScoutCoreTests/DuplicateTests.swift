import Darwin
import Foundation
import Testing
@testable import DiskScoutCore

/// root/
///   a.bin            300 KB random
///   copy/a-copy.bin  identical to a.bin                → duplicate
///   near.bin         a.bin with one byte changed between the sampled chunks
///                    (same quick hash, different full hash) → not a duplicate
///   clone.bin        APFS clone of a.bin               → duplicate, frees ~nothing
///   hardlink.bin     hard link to a.bin                → same file, not a duplicate
///   s1.txt / s2.txt  identical 50 KB (whole file covered by quick hash)
///   tiny1 / tiny2    identical 10 bytes (below minimum size)
///   unique.bin       300 KB other content
///   Library/Mobile Documents/cloud.bin  copy of a.bin  → never read
private struct DuplicateFixture {
    let root: URL
    let home: String

    init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("DSDupes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        root = canonicalURL(base)
        home = root.path
        let fm = FileManager.default
        try fm.createDirectory(at: url("copy"), withIntermediateDirectories: true)
        try fm.createDirectory(at: url("Library/Mobile Documents"), withIntermediateDirectories: true)

        var random = SystemRandomNumberGenerator()
        let a = Data((0..<300_000).map { _ in UInt8.random(in: 0...255, using: &random) })
        try a.write(to: url("a.bin"))
        try a.write(to: url("copy/a-copy.bin"))
        try a.write(to: url("Library/Mobile Documents/cloud.bin"))
        var near = a
        near[100_000] ^= 0xFF // not in the first/middle/last 32 KB samples
        try near.write(to: url("near.bin"))
        guard clonefile(url("a.bin").path, url("clone.bin").path, 0) == 0 else { throw FixtureError("clonefile") }
        try fm.linkItem(at: url("a.bin"), to: url("hardlink.bin"))
        let small = Data((0..<50_000).map { _ in UInt8.random(in: 0...255, using: &random) })
        try small.write(to: url("s1.txt"))
        try small.write(to: url("s2.txt"))
        try Data("0123456789".utf8).write(to: url("tiny1"))
        try Data("0123456789".utf8).write(to: url("tiny2"))
        try Data((0..<300_000).map { _ in UInt8.random(in: 0...255, using: &random) }).write(to: url("unique.bin"))
    }

    func url(_ relative: String) -> URL { root.appendingPathComponent(relative) }
    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

@Suite("Duplicate finder")
struct DuplicateFinderTests {
    private func run(_ fixture: DuplicateFixture, minimumSize: Int64 = 1_000) async throws -> DuplicateReport {
        let tree = try await Scanner().scan(fixture.root)
        // Fixtures live in /private/var/folders, which the real options skip.
        let options = DuplicateOptions(minimumSize: minimumSize, homeDirectory: fixture.home, excludedPrefixes: [])
        let candidates = DuplicateFinder.candidates(in: tree, options: options)
        return try await DuplicateFinder(concurrency: 3).findDuplicates(in: candidates)
    }

    @Test func findsTrueDuplicatesOnly() async throws {
        let fixture = try DuplicateFixture()
        defer { fixture.cleanup() }
        let report = try await run(fixture)

        let sets = Set(report.groups.map { Set($0.files.map(\.name)) })
        #expect(sets.count == 2)
        // hardlink.bin and a.bin are one file: exactly one of them appears.
        let big = try #require(report.groups.first { $0.size == 300_000 })
        let bigNames = Set(big.files.map(\.name))
        #expect(bigNames.contains("a-copy.bin"))
        #expect(bigNames.contains("clone.bin"))
        // The scan records 0 bytes for one member of a clone pair; both must still be compared.
        #expect(big.files.filter(\.isClone).count == 2)
        #expect(bigNames.intersection(["a.bin", "hardlink.bin"]).count == 1)
        #expect(!bigNames.contains("near.bin"))   // caught by the full hash
        #expect(!bigNames.contains("cloud.bin"))  // cloud folders are never read
        #expect(sets.contains(["s1.txt", "s2.txt"]))
        #expect(!sets.contains { $0.contains("tiny1") }) // below minimum
        #expect(!sets.contains { $0.contains("unique.bin") })
    }

    @Test func clonesAreFlaggedAndFreeLittle() async throws {
        let fixture = try DuplicateFixture()
        defer { fixture.cleanup() }
        let report = try await run(fixture)
        let big = try #require(report.groups.first { $0.size == 300_000 })
        let clone = try #require(big.files.first { $0.name == "clone.bin" })
        #expect(clone.isClone)
        #expect(clone.reclaimableBytes < 16_384)
        let copy = try #require(big.files.first { $0.name == "a-copy.bin" })
        #expect(!copy.isClone)
        #expect(copy.reclaimableBytes >= 300_000)
        #expect(big.wastedBytes >= 300_000)
        #expect(big.wastedBytes < 320_000)

        // Deleting just the clone frees ~nothing; deleting the real copy frees it all.
        #expect(big.freedBytes(removing: [clone.path]) < 16_384)
        #expect(big.freedBytes(removing: [copy.path]) >= 300_000)
        // Deleting both clones of a family frees their shared blocks once.
        let original = try #require(big.files.first { $0.isClone && $0.path != clone.path })
        #expect(big.freedBytes(removing: [clone.path, original.path]) >= 300_000)
    }

    @Test func groupsAreSortedByWaste() async throws {
        let fixture = try DuplicateFixture()
        defer { fixture.cleanup() }
        let report = try await run(fixture)
        #expect(report.groups.map(\.wastedBytes) == report.groups.map(\.wastedBytes).sorted(by: >))
        #expect(report.wastedBytes == report.groups.reduce(0) { $0 + $1.wastedBytes })
        #expect(report.unreadableFiles == 0)
    }

    @Test func minimumSizeExcludesSmallFiles() async throws {
        let fixture = try DuplicateFixture()
        defer { fixture.cleanup() }
        let report = try await run(fixture, minimumSize: 100_000)
        #expect(report.groups.count == 1)
        #expect(report.groups.first?.size == 300_000)
    }

    @Test func missingFilesAreCountedAsUnreadable() async throws {
        let candidates = (0..<2).map {
            DuplicateCandidate(path: "/nonexistent/\($0)-\(UUID())", logicalSize: 500, allocatedSize: 4096,
                               modified: nil, created: nil)
        }
        let report = try await DuplicateFinder().findDuplicates(in: candidates)
        #expect(report.groups.isEmpty)
        #expect(report.unreadableFiles == 2)
    }

    @Test func libraryAndSystemFoldersAreSkippedByDefault() {
        let options = DuplicateOptions(homeDirectory: "/Users/alex")
        #expect(!options.considers("/Users/alex/Library/Caches/x.bin"))
        #expect(!options.considers("/Users/alex/Library/Mobile Documents/com~apple~CloudDocs/x.bin"))
        #expect(!options.considers("/System/Library/x"))
        #expect(!options.considers("/Users/alex/.Trash/x"))
        #expect(options.considers("/Users/alex/Pictures/x.jpg"))
        #expect(!options.considers("/Users/alex/.gradle/caches/x.jar"))
        #expect(!options.considers("/Users/alex/Code/app/node_modules/x/y.js"))
        #expect(!options.considers("/Users/alex/Code/env/lib/python3.12/site-packages/torch/lib.dylib"))
        #expect(options.considers("/Users/alex/Pictures/.hidden-name.jpg")) // hidden *file* is fine
        var withDev = options
        withDev.includeHiddenAndDeveloperFolders = true
        #expect(withDev.considers("/Users/alex/.gradle/caches/x.jar"))
        var withLibrary = options
        withLibrary.includeLibraryFolders = true
        #expect(withLibrary.considers("/Users/alex/Library/Caches/x.bin"))
        #expect(!withLibrary.considers("/Users/alex/Library/CloudStorage/Dropbox/x.bin")) // cloud: never
    }

    @Test func cancellation() async throws {
        let fixture = try DuplicateFixture()
        defer { fixture.cleanup() }
        let tree = try await Scanner().scan(fixture.root)
        let candidates = DuplicateFinder.candidates(in: tree, options: DuplicateOptions(minimumSize: 1_000, homeDirectory: fixture.home, excludedPrefixes: []))
        let task = Task { try await DuplicateFinder().findDuplicates(in: candidates) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

@Suite("Duplicate auto-select")
struct DuplicateSelectionTests {
    private func file(_ path: String, daysAgo: Double) -> DuplicateFile {
        DuplicateFile(path: path, allocatedSize: 100, reclaimableBytes: 100,
                      modified: Date().addingTimeInterval(-daysAgo * 86_400), created: nil, isClone: false)
    }

    private var groups: [DuplicateGroup] {
        [
            DuplicateGroup(id: "g1", size: 100, files: [
                file("/Users/a/Downloads/photo.jpg", daysAgo: 1),
                file("/Users/a/Pictures/photo.jpg", daysAgo: 30),
                file("/Users/a/Desktop/photo copy.jpg", daysAgo: 5),
            ]),
            DuplicateGroup(id: "g2", size: 100, files: [
                file("/Users/a/Downloads/doc.pdf", daysAgo: 2),
                file("/Users/a/Desktop/doc.pdf", daysAgo: 3),
            ]),
        ]
    }

    @Test func keepNewest() {
        let selected = DuplicateSelection.filesToRemove(in: groups, keeping: .newest)
        #expect(selected == ["/Users/a/Pictures/photo.jpg", "/Users/a/Desktop/photo copy.jpg", "/Users/a/Desktop/doc.pdf"])
    }

    @Test func keepOldest() {
        let selected = DuplicateSelection.filesToRemove(in: groups, keeping: .oldest)
        #expect(selected == ["/Users/a/Downloads/photo.jpg", "/Users/a/Desktop/photo copy.jpg", "/Users/a/Downloads/doc.pdf"])
    }

    @Test func keepInFolderLeavesOtherGroupsAlone() {
        let selected = DuplicateSelection.filesToRemove(in: groups, keeping: .inFolder("/Users/a/Pictures"))
        #expect(selected == ["/Users/a/Downloads/photo.jpg", "/Users/a/Desktop/photo copy.jpg"])
    }

    @Test func protectedFilesAreNeverSelected() {
        let selected = DuplicateSelection.filesToRemove(in: groups, keeping: .newest) { $0.contains("Desktop") }
        #expect(selected == ["/Users/a/Pictures/photo.jpg"])
    }

    @Test(arguments: [KeepStrategy.newest, .oldest, .inFolder("/Users/a")])
    func everyGroupKeepsACopy(strategy: KeepStrategy) {
        let selected = DuplicateSelection.filesToRemove(in: groups, keeping: strategy)
        for group in groups {
            #expect(group.files.contains { !selected.contains($0.path) })
        }
    }

    @Test func cannotSelectTheLastCopy() {
        let group = groups[1]
        #expect(DuplicateSelection.canSelect("/Users/a/Downloads/doc.pdf", in: group, selection: []))
        #expect(!DuplicateSelection.canSelect("/Users/a/Downloads/doc.pdf", in: group, selection: ["/Users/a/Desktop/doc.pdf"]))
    }
}
