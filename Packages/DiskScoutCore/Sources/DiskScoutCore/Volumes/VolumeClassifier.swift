import Foundation

/// Raw facts about a mount point, gathered from URL resource values and
/// DiskArbitration. Kept as plain data so classification is unit-testable.
public struct RawVolumeAttributes: Sendable, Equatable {
    public var url: URL
    public var name: String?
    public var uuid: String?
    public var totalCapacity: Int64?
    public var availableCapacity: Int64?
    public var availableForImportantUsage: Int64?
    public var isInternal: Bool?
    public var isLocal: Bool?
    public var isRoot: Bool?
    public var isBrowsable: Bool?
    public var isReadOnly: Bool?
    public var formatDescription: String?
    public var typeName: String?
    public var deviceProtocol: String?
    public var deviceModel: String?
    public var devicePath: String?

    public init(url: URL) { self.url = url }
}

public enum VolumeClassifier {
    /// Pseudo file systems that never hold user data.
    static let ignoredTypeNames: Set<String> = ["autofs", "devfs", "nullfs", "lifs"]

    /// Turns raw attributes into a `VolumeInfo`, or `nil` if the mount point is
    /// something the user shouldn't see (APFS helper volumes, autofs, empty media).
    public static func classify(_ raw: RawVolumeAttributes) -> VolumeInfo? {
        let path = raw.url.standardizedFileURL.path
        let isRoot = raw.isRoot ?? (path == "/")

        guard let total = raw.totalCapacity, total > 0 else { return nil }
        if let type = raw.typeName?.lowercased(), ignoredTypeNames.contains(type) { return nil }
        // APFS system helper volumes (VM, Preboot, Update, xarts, Hardware, …) and
        // the firmlinked Data volume. The boot volume "/" already represents them.
        if !isRoot, path.hasPrefix("/System/Volumes/") { return nil }
        if !isRoot, raw.isBrowsable == false { return nil }

        let kind: VolumeInfo.Kind
        let proto = raw.deviceProtocol?.lowercased() ?? ""
        let model = raw.deviceModel?.lowercased() ?? ""
        if raw.isLocal == false {
            kind = .network
        } else if proto == "disk image" || model.contains("disk image") {
            kind = .diskImage
        } else if raw.isInternal == true || isRoot {
            kind = .internalDisk
        } else {
            kind = .external
        }

        let strict = clamp(raw.availableCapacity ?? 0, total)
        // "Important usage" is what Finder shows. Some volumes (non-APFS, or
        // helper volumes) report 0 or nothing; fall back to the strict number.
        let important = raw.availableForImportantUsage.map { clamp($0, total) } ?? 0
        let available = important > 0 ? max(important, strict) : strict

        let name = raw.name?.isEmpty == false ? raw.name! : (raw.url.lastPathComponent.isEmpty ? path : raw.url.lastPathComponent)

        return VolumeInfo(
            id: raw.uuid ?? path,
            url: raw.url,
            name: name,
            kind: kind,
            fileSystem: raw.formatDescription ?? raw.typeName?.uppercased() ?? "Unknown",
            totalBytes: total,
            availableBytes: available,
            strictlyFreeBytes: strict,
            isRoot: isRoot,
            isReadOnly: raw.isReadOnly ?? false,
            physicalDeviceID: raw.devicePath
        )
    }

    private static func clamp(_ value: Int64, _ total: Int64) -> Int64 { min(max(0, value), total) }
}

public enum VolumeFilter {
    /// Volumes to show, in display order: boot volume, internal, external,
    /// disk images, network; then by name.
    public static func visible(
        _ volumes: [VolumeInfo], showDiskImages: Bool, showNetworkVolumes: Bool
    ) -> [VolumeInfo] {
        volumes
            .filter { v in
                switch v.kind {
                case .internalDisk, .external: true
                case .diskImage: showDiskImages
                case .network: showNetworkVolumes
                }
            }
            .sorted(by: displayOrder)
    }

    public static func displayOrder(_ a: VolumeInfo, _ b: VolumeInfo) -> Bool {
        if a.isRoot != b.isRoot { return a.isRoot }
        if a.kind.sortRank != b.kind.sortRank { return a.kind.sortRank < b.kind.sortRank }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }

    /// Other mounted volumes on the same physical disk as `volume`. Ejecting
    /// `volume` ejects these too.
    public static func siblings(of volume: VolumeInfo, in all: [VolumeInfo]) -> [VolumeInfo] {
        guard let device = volume.physicalDeviceID else { return [] }
        return all
            .filter { $0.id != volume.id && $0.physicalDeviceID == device }
            .sorted(by: displayOrder)
    }
}
