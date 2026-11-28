import Foundation
import Testing
@testable import DiskScoutCore

/// These tests never touch the real Trash: a fake mover moves items into a
/// ".Trash" folder inside the temp fixture.
@Suite("Trash service")
struct TrashServiceTests {
    private func makeService(fixture: FixtureTree, trash: URL) -> TrashService {
        let pathGuard = PathGuard(configuration: .init(
            homeDirectory: "/Users/nobody-\(UUID())", appBundlePath: nil, volumeRoots: ["/"],
            // Fixtures live in /private/var/folders, which the real guard blocks.
            blockedPrefixes: ["/System", "/usr"]))
        return TrashService(pathGuard: pathGuard) { url in
            let destination = trash.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
    }

    @Test func movesItemsAndSkipsNestedSelections() throws {
        let fixture = try FixtureTree(includeClone: false)
        defer { fixture.cleanup() }
        let trash = fixture.url(".Trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let service = makeService(fixture: fixture, trash: trash)

        let outcome = service.moveToTrash([
            .init(url: fixture.url("sub/b.jpg"), bytes: 10), // inside "sub", which is also selected
            .init(url: fixture.url("sub"), bytes: 100),
            .init(url: fixture.url("a.txt"), bytes: 5),
        ])
        #expect(outcome.trashed.map(\.url.lastPathComponent).sorted() == ["a.txt", "sub"])
        #expect(outcome.bytesMoved == 105)
        #expect(outcome.failed.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fixture.url("sub").path))
        #expect(FileManager.default.fileExists(atPath: trash.appendingPathComponent("sub/b.jpg").path))
    }

    @Test func protectedItemsAreNeverMoved() throws {
        let fixture = try FixtureTree(includeClone: false)
        defer { fixture.cleanup() }
        let trash = fixture.url(".Trash")
        let service = makeService(fixture: fixture, trash: trash)
        let outcome = service.moveToTrash([.init(url: URL(fileURLWithPath: "/System/Library"), bytes: 1)])
        #expect(outcome.trashed.isEmpty)
        #expect(outcome.blocked.count == 1)
    }

    @Test func failuresAreReported() throws {
        let fixture = try FixtureTree(includeClone: false)
        defer { fixture.cleanup() }
        let service = makeService(fixture: fixture, trash: fixture.url(".Trash")) // folder doesn't exist → move fails
        let outcome = service.moveToTrash([.init(url: fixture.url("a.txt"), bytes: 1)])
        #expect(outcome.trashed.isEmpty)
        #expect(outcome.failed.count == 1)
        #expect(FileManager.default.fileExists(atPath: fixture.url("a.txt").path))
    }

    @Test func emptyTrashOnlyWorksOnTrashFolders() async throws {
        let fixture = try FixtureTree(includeClone: false)
        defer { fixture.cleanup() }
        let service = makeService(fixture: fixture, trash: fixture.url(".Trash"))

        // Refuses anything that isn't a Trash folder.
        #expect(throws: TrashService.TrashError.self) { try service.emptyTrash(at: fixture.url("sub")) }
        #expect(FileManager.default.fileExists(atPath: fixture.url("sub/b.jpg").path))

        let trash = fixture.url(".Trash")
        try FileManager.default.createDirectory(at: trash.appendingPathComponent("folder"), withIntermediateDirectories: true)
        try Data(count: 50_000).write(to: trash.appendingPathComponent("folder/x.bin"))
        try Data(count: 10).write(to: trash.appendingPathComponent("y.txt"))

        let measured = try #require(await TrashService.measure(trash))
        #expect(measured.items == 2)
        #expect(measured.bytes >= 50_000)

        let outcome = try service.emptyTrash(at: trash)
        #expect(outcome.removedItems == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path).isEmpty)
    }

    @Test func trashFolderLocations() {
        let home = URL(fileURLWithPath: "/Users/alex")
        #expect(TrashService.trashFolder(forVolumeRoot: "/", isBootVolume: true, homeDirectory: home).path == "/Users/alex/.Trash")
        #expect(TrashService.trashFolder(forVolumeRoot: "/Volumes/USB", isBootVolume: false, homeDirectory: home, uid: 501).path
                == "/Volumes/USB/.Trashes/501")
        #expect(TrashService.isTrashFolder(URL(fileURLWithPath: "/Volumes/USB/.Trashes/501")))
        #expect(!TrashService.isTrashFolder(URL(fileURLWithPath: "/Volumes/USB/.Trashes")))
        #expect(!TrashService.isTrashFolder(URL(fileURLWithPath: "/Volumes/USB/Documents")))
    }
}
