import Foundation
import Testing
@testable import DiskScoutCore

private let GB: Int64 = 1_000_000_000

private func raw(
    _ path: String,
    name: String? = nil,
    uuid: String? = nil,
    total: Int64? = 500 * GB,
    available: Int64? = 100 * GB,
    important: Int64? = nil,
    onInternalBus: Bool? = false,
    local: Bool? = true,
    root: Bool? = false,
    browsable: Bool? = true,
    type: String? = "apfs",
    proto: String? = "USB",
    model: String? = "Some SSD",
    devicePath: String? = nil
) -> RawVolumeAttributes {
    var r = RawVolumeAttributes(url: URL(fileURLWithPath: path, isDirectory: true))
    r.name = name ?? URL(fileURLWithPath: path).lastPathComponent
    r.uuid = uuid
    r.totalCapacity = total
    r.availableCapacity = available
    r.availableForImportantUsage = important
    r.isInternal = onInternalBus
    r.isLocal = local
    r.isRoot = root
    r.isBrowsable = browsable
    r.formatDescription = type?.uppercased()
    r.typeName = type
    r.deviceProtocol = proto
    r.deviceModel = model
    r.devicePath = devicePath
    return r
}

@Suite("Volume classification")
struct VolumeClassifierTests {
    @Test func bootVolumeIsInternalAndNotEjectable() throws {
        let v = try #require(VolumeClassifier.classify(
            raw("/", name: "Macintosh HD", uuid: "ROOT", total: 245 * GB, available: 27 * GB,
                important: 32 * GB, onInternalBus: true, root: true, proto: "Apple Fabric")))
        #expect(v.kind == .internalDisk)
        #expect(v.isRoot)
        #expect(!v.canEject)
        #expect(v.id == "ROOT")
        // Finder-style free space includes purgeable.
        #expect(v.availableBytes == 32 * GB)
        #expect(v.strictlyFreeBytes == 27 * GB)
        #expect(v.purgeableBytes == 5 * GB)
        #expect(v.usedBytes == 213 * GB)
    }

    @Test func usbSSDThatClaimsNotEjectableIsStillEjectable() throws {
        // Real-world: USB NVMe enclosures report ejectable=false/removable=false.
        let v = try #require(VolumeClassifier.classify(raw("/Volumes/Files", onInternalBus: false)))
        #expect(v.kind == .external)
        #expect(v.canEject)
    }

    @Test func diskImageDetectedFromProtocol() throws {
        let v = try #require(VolumeClassifier.classify(
            raw("/Volumes/Installer", onInternalBus: false, proto: "Disk Image", model: "Disk Image")))
        #expect(v.kind == .diskImage)
        #expect(v.canEject)

        // What a real `hdiutil attach` reports on macOS 26/27.
        let real = try #require(VolumeClassifier.classify(
            raw("/Volumes/DSProbeImage", proto: "Virtual Interface", model: "Disk Image")))
        #expect(real.kind == .diskImage)
    }

    @Test func networkVolumeDetectedFromIsLocal() throws {
        let v = try #require(VolumeClassifier.classify(
            raw("/Volumes/share", local: false, type: "smbfs", proto: nil, model: nil)))
        #expect(v.kind == .network)
    }

    @Test(arguments: [
        "/System/Volumes/VM", "/System/Volumes/Preboot", "/System/Volumes/Data",
    ])
    func apfsHelperVolumesAreHidden(path: String) {
        #expect(VolumeClassifier.classify(raw(path, onInternalBus: true, browsable: false)) == nil)
        // Even if a helper volume claims to be browsable, it's still hidden.
        #expect(VolumeClassifier.classify(raw(path, onInternalBus: true, browsable: true)) == nil)
    }

    @Test func zeroCapacityAndAutofsAreHidden() {
        #expect(VolumeClassifier.classify(raw("/Volumes/Empty", total: 0)) == nil)
        #expect(VolumeClassifier.classify(raw("/Volumes/Nothing", total: nil)) == nil)
        #expect(VolumeClassifier.classify(raw("/System/Volumes/Data/home", type: "autofs")) == nil)
        #expect(VolumeClassifier.classify(raw("/net", type: "autofs")) == nil)
    }

    @Test func nonBrowsableVolumesAreHidden() {
        #expect(VolumeClassifier.classify(raw("/Volumes/Recovery", onInternalBus: true, browsable: false)) == nil)
    }

    @Test func importantUsageFallsBackToStrictWhenMissingOrZero() throws {
        let missing = try #require(VolumeClassifier.classify(raw("/Volumes/A", available: 40 * GB, important: nil)))
        #expect(missing.availableBytes == 40 * GB)
        #expect(missing.purgeableBytes == 0)

        let zero = try #require(VolumeClassifier.classify(raw("/Volumes/B", available: 40 * GB, important: 0)))
        #expect(zero.availableBytes == 40 * GB)
    }

    @Test func capacitiesAreClampedToTotal() throws {
        let v = try #require(VolumeClassifier.classify(
            raw("/Volumes/Weird", total: 100 * GB, available: 150 * GB, important: 200 * GB)))
        #expect(v.availableBytes == 100 * GB)
        #expect(v.usedBytes == 0)
        #expect(v.usedFraction == 0)
    }

    @Test func idFallsBackToPathWithoutUUID() throws {
        let v = try #require(VolumeClassifier.classify(raw("/Volumes/USB STICK", uuid: nil, type: "msdos")))
        #expect(v.id == "/Volumes/USB STICK")
        #expect(v.name == "USB STICK")
    }
}

@Suite("Volume filtering and grouping")
struct VolumeFilterTests {
    let all: [VolumeInfo] = [
        raw("/Volumes/Zeta", uuid: "Z", devicePath: "usb-1"),
        raw("/Volumes/Share", uuid: "N", local: false, type: "smbfs"),
        raw("/Volumes/Alpha", uuid: "A", devicePath: "usb-1"),
        raw("/", name: "Macintosh HD", uuid: "R", onInternalBus: true, root: true, devicePath: "nvme"),
        raw("/Volumes/Image", uuid: "D", proto: "Disk Image", devicePath: "img-1"),
        raw("/Volumes/Other", uuid: "O", devicePath: "usb-2"),
    ].compactMap(VolumeClassifier.classify)

    @Test func defaultHidesDiskImagesAndNetwork() {
        let names = VolumeFilter.visible(all, showDiskImages: false, showNetworkVolumes: false).map(\.name)
        #expect(names == ["Macintosh HD", "Alpha", "Other", "Zeta"])
    }

    @Test func togglesRevealDiskImagesAndNetworkInOrder() {
        let names = VolumeFilter.visible(all, showDiskImages: true, showNetworkVolumes: true).map(\.name)
        #expect(names == ["Macintosh HD", "Alpha", "Other", "Zeta", "Image", "Share"])
    }

    @Test func siblingsShareAPhysicalDisk() throws {
        let zeta = try #require(all.first { $0.name == "Zeta" })
        #expect(VolumeFilter.siblings(of: zeta, in: all).map(\.name) == ["Alpha"])

        let other = try #require(all.first { $0.name == "Other" })
        #expect(VolumeFilter.siblings(of: other, in: all).isEmpty)

        let share = try #require(all.first { $0.name == "Share" })
        #expect(VolumeFilter.siblings(of: share, in: all).isEmpty) // no device path
    }
}

@Suite("Live system")
struct VolumeServiceSmokeTests {
    @Test func bootVolumeIsListed() throws {
        let volumes = VolumeService().currentVolumes()
        let root = try #require(volumes.first { $0.isRoot })
        #expect(root.totalBytes > 0)
        #expect(root.kind == .internalDisk)
        #expect(!volumes.contains { $0.url.path.hasPrefix("/System/Volumes/") })
    }
}
