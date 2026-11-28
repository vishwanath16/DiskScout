import DiskArbitration
import Foundation
import Testing
@testable import DiskScoutCore

@Suite("Eject (disk image integration)", .enabled(if: integrationTestsEnabled), .serialized)
struct EjectIntegrationTests {
    @Test func ejectsATemporaryDiskImage() async throws {
        let image = try DiskImageFixture.make(name: "DSEjectTest")
        defer { image.cleanup() }
        #expect(image.isMounted)

        let service = VolumeService()
        var raw = try #require(service.rawAttributes(for: image.mountPoint, session: DASessionCreate(kCFAllocatorDefault)))

        // Safety guard: refuse to continue unless DiskArbitration confirms this
        // mount is a disk image at our private mount point. This test must never
        // be able to eject a real drive.
        try #require(raw.deviceModel == "Disk Image", "not a disk image: \(raw.deviceModel ?? "nil")")
        try #require(canonicalURL(raw.url).path == image.mountPoint.path)

        raw.isBrowsable = true // attached with -nobrowse
        let volume = try #require(VolumeClassifier.classify(raw))
        #expect(volume.kind == .diskImage)
        #expect(volume.canEject)
        #expect(volume.name == "DSEjectTest")

        try await service.eject(volume)
        #expect(!image.isMounted)
    }

    @Test func ejectingAMissingVolumeThrowsEjectFailure() async throws {
        let bogus = VolumeInfo(
            id: "bogus", url: URL(fileURLWithPath: "/Volumes/DiskScout-Does-Not-Exist-\(UUID().uuidString)"),
            name: "Ghost", kind: .external, fileSystem: "APFS", totalBytes: 1, availableBytes: 0,
            strictlyFreeBytes: 0, isRoot: false, isReadOnly: false, physicalDeviceID: nil
        )
        await #expect(throws: EjectFailure.self) {
            try await VolumeService().eject(bogus)
        }
    }
}
