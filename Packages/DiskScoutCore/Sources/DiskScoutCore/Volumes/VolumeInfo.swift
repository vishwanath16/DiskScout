import Foundation

/// A mounted volume as DiskScout presents it.
public struct VolumeInfo: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case internalDisk
        case external
        case diskImage
        case network

        /// Sort order on the dashboard and in the sidebar.
        var sortRank: Int {
            switch self {
            case .internalDisk: 0
            case .external: 1
            case .diskImage: 2
            case .network: 3
            }
        }
    }

    /// Stable identifier: the volume UUID when available (survives renames and
    /// remounts at a different path), otherwise the mount path.
    public let id: String
    public let url: URL
    public let name: String
    public let kind: Kind
    /// Human-readable format, e.g. "APFS", "ExFAT", "MS-DOS (FAT32)".
    public let fileSystem: String
    public let totalBytes: Int64
    /// Finder-style free space: includes purgeable space macOS can reclaim on demand.
    public let availableBytes: Int64
    /// Strictly unused bytes right now (excludes purgeable).
    public let strictlyFreeBytes: Int64
    public let isRoot: Bool
    public let isReadOnly: Bool
    /// IORegistry path of the physical device. Volumes that share it live on the
    /// same physical disk, so ejecting one ejects them all.
    public let physicalDeviceID: String?

    public init(
        id: String, url: URL, name: String, kind: Kind, fileSystem: String,
        totalBytes: Int64, availableBytes: Int64, strictlyFreeBytes: Int64,
        isRoot: Bool, isReadOnly: Bool, physicalDeviceID: String?
    ) {
        self.id = id
        self.url = url
        self.name = name
        self.kind = kind
        self.fileSystem = fileSystem
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
        self.strictlyFreeBytes = strictlyFreeBytes
        self.isRoot = isRoot
        self.isReadOnly = isReadOnly
        self.physicalDeviceID = physicalDeviceID
    }

    public var usedBytes: Int64 { max(0, totalBytes - availableBytes) }

    /// Space counted as free that macOS would have to purge first (caches, iCloud
    /// evictable files, some snapshots).
    public var purgeableBytes: Int64 { max(0, availableBytes - strictlyFreeBytes) }

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(usedBytes) / Double(totalBytes)))
    }

    /// The boot volume and internal volumes can't be ejected from here.
    /// Note: USB NVMe/SSD enclosures report `ejectable = false` even though Finder
    /// can eject them, so we deliberately don't rely on that flag.
    public var canEject: Bool { !isRoot && kind != .internalDisk }
}
