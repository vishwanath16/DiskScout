import DiskArbitration
import Foundation

/// Reads mounted volumes and ejects them. Calls may block briefly (computing
/// purgeable space, slow network mounts), so call them off the main actor.
public struct VolumeService: Sendable {
    public init() {}

    static let resourceKeys: [URLResourceKey] = [
        .volumeNameKey,
        .volumeUUIDStringKey,
        .volumeTotalCapacityKey,
        .volumeAvailableCapacityKey,
        .volumeAvailableCapacityForImportantUsageKey,
        .volumeIsInternalKey,
        .volumeIsLocalKey,
        .volumeIsRootFileSystemKey,
        .volumeIsBrowsableKey,
        .volumeIsReadOnlyKey,
        .volumeLocalizedFormatDescriptionKey,
        .volumeTypeNameKey,
    ]

    /// All user-visible mounted volumes (unfiltered by user preferences).
    public func currentVolumes() -> [VolumeInfo] {
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Self.resourceKeys,
            options: [.skipHiddenVolumes]
        ) ?? []
        let session = DASessionCreate(kCFAllocatorDefault)
        return urls
            .compactMap { rawAttributes(for: $0, session: session) }
            .compactMap(VolumeClassifier.classify)
    }

    func rawAttributes(for url: URL, session: DASession?) -> RawVolumeAttributes? {
        guard let values = try? url.resourceValues(forKeys: Set(Self.resourceKeys)) else { return nil }
        var raw = RawVolumeAttributes(url: url)
        raw.name = values.volumeName
        raw.uuid = values.volumeUUIDString
        raw.totalCapacity = values.volumeTotalCapacity.map(Int64.init)
        raw.availableCapacity = values.volumeAvailableCapacity.map(Int64.init)
        raw.availableForImportantUsage = values.volumeAvailableCapacityForImportantUsage
        raw.isInternal = values.volumeIsInternal
        raw.isLocal = values.volumeIsLocal
        raw.isRoot = values.volumeIsRootFileSystem
        raw.isBrowsable = values.volumeIsBrowsable
        raw.isReadOnly = values.volumeIsReadOnly
        raw.formatDescription = values.volumeLocalizedFormatDescription
        raw.typeName = values.volumeTypeName

        if let session,
           let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
           let desc = DADiskCopyDescription(disk) as? [String: Any] {
            raw.deviceProtocol = desc[kDADiskDescriptionDeviceProtocolKey as String] as? String
            raw.deviceModel = (desc[kDADiskDescriptionDeviceModelKey as String] as? String)?
                .trimmingCharacters(in: .whitespaces)
            raw.devicePath = desc[kDADiskDescriptionDevicePathKey as String] as? String
        }
        return raw
    }

    /// Unmounts every volume on the volume's physical disk and ejects it,
    /// the same as Finder's Eject.
    public func eject(_ volume: VolumeInfo) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            FileManager.default.unmountVolume(
                at: volume.url, options: [.allPartitionsAndEjectDisk]
            ) { error in
                if let error {
                    continuation.resume(throwing: EjectFailure(volumeName: volume.name, underlying: error))
                } else {
                    continuation.resume()
                }
            }
        }
    }
}

public struct EjectFailure: Error, Sendable {
    public let volumeName: String
    public let message: String
    /// Process that's keeping the volume busy, when macOS tells us.
    public let blockingProcessID: pid_t?

    init(volumeName: String, underlying: Error) {
        let nsError = underlying as NSError
        self.volumeName = volumeName
        self.message = nsError.localizedDescription
        self.blockingProcessID = (nsError.userInfo[NSFileManagerUnmountDissentingProcessIdentifierErrorKey] as? NSNumber)?.int32Value
    }
}
