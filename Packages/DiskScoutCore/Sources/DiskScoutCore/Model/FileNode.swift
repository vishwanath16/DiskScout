import Foundation

public enum NodeKind: UInt8, Sendable {
    case file
    case directory
    /// A bundle (.app, .bundle, .photoslibrary…) shown as a single item.
    /// Its size covers everything inside; its contents aren't stored.
    case package
    case symlink
    case other
}

public struct NodeFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let hidden = NodeFlags(rawValue: 1 << 0)
    /// Couldn't be listed (usually no permission). Size is incomplete.
    public static let unreadable = NodeFlags(rawValue: 1 << 1)
    /// Another volume is mounted here; not descended into.
    public static let mountPoint = NodeFlags(rawValue: 1 << 2)
    /// Cloud placeholder (iCloud / File Provider). Not opened, so nothing downloads.
    public static let dataless = NodeFlags(rawValue: 1 << 3)
    /// Hard link to a file already counted elsewhere; its size counts as 0.
    public static let hardLinkDuplicate = NodeFlags(rawValue: 1 << 4)
    /// APFS clone sharing blocks with a file counted elsewhere; size = private bytes only.
    public static let cloneShared = NodeFlags(rawValue: 1 << 5)
    /// Something inside a package couldn't be read; its size is a lower bound.
    public static let partiallyUnreadable = NodeFlags(rawValue: 1 << 6)
}

/// One item in a `FileTree`. Plain-old-data (no references), so a whole tree
/// can be written to and read from disk as raw bytes. ~64 bytes per item.
public struct FileNode: Sendable, Equatable {
    /// Allocated bytes on disk, after hard-link/clone de-duplication. For
    /// directories and packages, the total of everything inside.
    public var size: Int64
    /// Logical (apparent) bytes. Sparse files are much larger here than `size`.
    public var logicalSize: Int64
    public var inode: UInt64
    public var device: Int32
    public var parent: Int32
    /// Children of a directory are stored contiguously: firstChild ..< firstChild + childCount.
    public var firstChild: Int32
    public var childCount: Int32
    /// Number of files at or below this node (1 for a file).
    public var itemCount: Int32
    /// Offsets into the tree's name buffer.
    public var nameOffset: UInt32
    /// Dates in whole seconds since 2001-01-01 (`Date.timeIntervalSinceReferenceDate`);
    /// `FileNode.unknownDate` if unavailable.
    public var created: Int32
    public var modified: Int32
    public var added: Int32
    public var nameLength: UInt16
    public var kindRaw: UInt8
    public var categoryRaw: UInt8
    public var flagsRaw: UInt16

    public static let unknownDate = Int32.min

    public var kind: NodeKind { NodeKind(rawValue: kindRaw) ?? .other }
    public var category: FileCategory { FileCategory(index: categoryRaw) }
    public var flags: NodeFlags {
        get { NodeFlags(rawValue: flagsRaw) }
        set { flagsRaw = newValue.rawValue }
    }

    public var isContainer: Bool { kind == .directory }

    public var createdDate: Date? { Self.date(created) }
    public var modifiedDate: Date? { Self.date(modified) }
    public var addedDate: Date? { Self.date(added) }

    static func date(_ value: Int32) -> Date? {
        value == unknownDate ? nil : Date(timeIntervalSinceReferenceDate: TimeInterval(value))
    }

    /// Converts Unix-epoch seconds to the compact representation.
    static func compactDate(unix: Double?) -> Int32 {
        guard let unix, unix.isFinite else { return unknownDate }
        let reference = unix - Date.timeIntervalBetween1970AndReferenceDate
        return Int32(clamping: Int64(reference.rounded(.down)))
    }

    init(kind: NodeKind, category: FileCategory = .other) {
        size = 0
        logicalSize = 0
        inode = 0
        device = 0
        parent = -1
        firstChild = -1
        childCount = 0
        itemCount = 0
        nameOffset = 0
        created = Self.unknownDate
        modified = Self.unknownDate
        added = Self.unknownDate
        nameLength = 0
        kindRaw = kind.rawValue
        categoryRaw = category.index
        flagsRaw = 0
    }
}

extension FileCategory {
    /// Stable small integer stored in `FileNode` and in saved scans. Never renumber.
    var index: UInt8 {
        switch self {
        case .images: 0
        case .videos: 1
        case .audio: 2
        case .documents: 3
        case .archives: 4
        case .installers: 5
        case .apps: 6
        case .other: 7
        }
    }

    init(index: UInt8) {
        switch index {
        case 0: self = .images
        case 1: self = .videos
        case 2: self = .audio
        case 3: self = .documents
        case 4: self = .archives
        case 5: self = .installers
        case 6: self = .apps
        default: self = .other
        }
    }
}
