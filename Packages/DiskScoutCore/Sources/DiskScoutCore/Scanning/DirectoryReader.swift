import Foundation

public enum EntryKind: UInt8, Sendable {
    case file
    case directory
    case symlink
    case other // fifo, socket, device…
}

/// One directory entry as reported by a `DirectoryReadSession`.
///
/// `nameBytes` points into the reader's buffer and is only valid for the
/// duration of the callback that receives the entry.
public struct RawEntry {
    public var nameBytes: UnsafeRawBufferPointer = UnsafeRawBufferPointer(start: nil, count: 0)
    public var kind: EntryKind = .other
    /// Non-zero if the file system couldn't return attributes for this entry.
    public var error: Int32 = 0
    public var isMountPoint = false
    /// Bytes actually allocated on disk (all forks). What "size" means in DiskScout.
    public var allocatedSize: Int64 = 0
    public var logicalSize: Int64 = 0
    public var inode: UInt64 = 0
    public var device: Int32 = 0
    public var linkCount: UInt32 = 1
    /// BSD flags (`st_flags`), e.g. `UF_HIDDEN`, `SF_DATALESS`.
    public var flags: UInt32 = 0
    /// Seconds since the Unix epoch; `nil` if the file system doesn't record it.
    public var created: Double?
    public var modified: Double?
    /// When the item was put in its current folder (APFS/HFS+ only).
    public var added: Double?
    /// APFS clone tracking. `cloneID` 0 / `cloneRefCount` 0 / `privateSize` -1 mean unknown.
    public var cloneID: UInt64 = 0
    public var cloneRefCount: UInt32 = 0
    public var privateSize: Int64 = -1

    public init() {}

    public var name: String { String(decoding: nameBytes, as: UTF8.self) }
    public var isDataless: Bool { flags & UInt32(SF_DATALESS) != 0 }
    public var isHidden: Bool { flags & UInt32(UF_HIDDEN) != 0 || nameBytes.first == UInt8(ascii: ".") }
}

public struct DirectoryReadError: Error, Sendable, Equatable {
    public let code: Int32
    public init(code: Int32) { self.code = code }
    public var isPermissionDenied: Bool { code == EACCES || code == EPERM }
}

/// A strategy for listing directories. Each scanner thread gets its own session
/// (sessions own reusable buffers and aren't thread-safe).
public protocol DirectoryReader: Sendable {
    func makeSession() -> any DirectoryReadSession
}

public protocol DirectoryReadSession: AnyObject {
    /// Calls `body` once per entry (never "." or ".."). Never follows symlinks:
    /// the directory itself is opened with `O_NOFOLLOW`.
    func readDirectory(atPath path: String, _ body: (RawEntry) -> Void) throws(DirectoryReadError)
}
