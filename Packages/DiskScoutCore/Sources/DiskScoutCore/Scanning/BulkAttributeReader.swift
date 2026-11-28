import Darwin
import Foundation

/// Fast directory reader built on `getattrlistbulk(2)`: one system call returns
/// names and all the metadata we need for many entries at once.
public struct BulkAttributeReader: DirectoryReader {
    /// Ask APFS for clone IDs / private sizes so cloned blocks are counted once.
    public var cloneTracking: Bool

    public init(cloneTracking: Bool = true) {
        self.cloneTracking = cloneTracking
    }

    public func makeSession() -> any DirectoryReadSession { BulkReadSession(cloneTracking: cloneTracking) }
}

final class BulkReadSession: DirectoryReadSession {
    private static let bufferSize = 256 * 1024
    private let buffer: UnsafeMutableRawPointer
    /// Cleared if the file system rejects the extended (clone) attributes.
    private var useExtendedAttributes = true

    init(cloneTracking: Bool) {
        buffer = UnsafeMutableRawPointer.allocate(byteCount: Self.bufferSize, alignment: 16)
        useExtendedAttributes = cloneTracking
    }

    deinit { buffer.deallocate() }

    // Attribute bits, as UInt32.
    private static let cmnReturned = UInt32(truncatingIfNeeded: ATTR_CMN_RETURNED_ATTRS)
    private static let cmnName = UInt32(truncatingIfNeeded: ATTR_CMN_NAME)
    private static let cmnDevID = UInt32(truncatingIfNeeded: ATTR_CMN_DEVID)
    private static let cmnObjType = UInt32(truncatingIfNeeded: ATTR_CMN_OBJTYPE)
    private static let cmnCrTime = UInt32(truncatingIfNeeded: ATTR_CMN_CRTIME)
    private static let cmnModTime = UInt32(truncatingIfNeeded: ATTR_CMN_MODTIME)
    private static let cmnFlags = UInt32(truncatingIfNeeded: ATTR_CMN_FLAGS)
    private static let cmnFileID = UInt32(truncatingIfNeeded: ATTR_CMN_FILEID)
    private static let cmnAddedTime = UInt32(truncatingIfNeeded: ATTR_CMN_ADDEDTIME)
    private static let cmnError = UInt32(truncatingIfNeeded: ATTR_CMN_ERROR)
    private static let dirMountStatus = UInt32(truncatingIfNeeded: ATTR_DIR_MOUNTSTATUS)
    private static let fileLinkCount = UInt32(truncatingIfNeeded: ATTR_FILE_LINKCOUNT)
    private static let fileTotalSize = UInt32(truncatingIfNeeded: ATTR_FILE_TOTALSIZE)
    private static let fileAllocSize = UInt32(truncatingIfNeeded: ATTR_FILE_ALLOCSIZE)
    private static let extPrivateSize = UInt32(truncatingIfNeeded: ATTR_CMNEXT_PRIVATESIZE)
    private static let extCloneID = UInt32(truncatingIfNeeded: ATTR_CMNEXT_CLONEID)
    private static let extCloneRefCount = UInt32(truncatingIfNeeded: ATTR_CMNEXT_CLONE_REFCNT)

    private static let typeRegular = UInt32(VREG.rawValue)
    private static let typeDirectory = UInt32(VDIR.rawValue)
    private static let typeLink = UInt32(VLNK.rawValue)
    private static let mountPointFlag = UInt32(truncatingIfNeeded: DIR_MNTSTATUS_MNTPOINT)

    private static func attributeList(extended: Bool) -> attrlist {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.commonattr = cmnReturned | cmnName | cmnError | cmnDevID | cmnObjType | cmnCrTime
            | cmnModTime | cmnFlags | cmnFileID | cmnAddedTime
        list.dirattr = dirMountStatus
        list.fileattr = fileLinkCount | fileTotalSize | fileAllocSize
        // With FSOPT_ATTR_CMN_EXTENDED, forkattr carries ATTR_CMNEXT_* bits.
        list.forkattr = extended ? (extPrivateSize | extCloneID | extCloneRefCount) : 0
        return list
    }

    func readDirectory(atPath path: String, _ body: (RawEntry) -> Void) throws(DirectoryReadError) {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw DirectoryReadError(code: errno) }
        defer { close(fd) }

        var extended = useExtendedAttributes
        var list = Self.attributeList(extended: extended)
        var isFirstCall = true

        while true {
            let options: UInt64 = extended ? UInt64(FSOPT_ATTR_CMN_EXTENDED) : 0
            let count = getattrlistbulk(fd, &list, buffer, Self.bufferSize, options)
            if count == 0 { return }
            if count < 0 {
                let code = errno
                if code == EINVAL, extended, isFirstCall {
                    // This file system doesn't support the extended attributes.
                    extended = false
                    useExtendedAttributes = false
                    list = Self.attributeList(extended: false)
                    continue
                }
                throw DirectoryReadError(code: code)
            }
            isFirstCall = false

            var entryStart = UnsafeRawPointer(buffer)
            for _ in 0..<count {
                let length = Int(entryStart.loadUnaligned(as: UInt32.self))
                Self.parseEntry(at: entryStart, body)
                entryStart += length
            }
        }
    }

    /// Layout (see getattrlistbulk(2)): u_int32 length, attribute_set_t returned,
    /// then ATTR_CMN_ERROR (if returned), then attributes in bit order within
    /// common, dir, file, and fork/cmnext groups. Values are only 4-byte aligned.
    @inline(__always)
    private static func parseEntry(at start: UnsafeRawPointer, _ body: (RawEntry) -> Void) {
        var p = start + MemoryLayout<UInt32>.size
        let returned = p.loadUnaligned(as: attribute_set_t.self)
        p += MemoryLayout<attribute_set_t>.size

        var entry = RawEntry()
        let common = returned.commonattr

        if common & cmnError != 0 {
            entry.error = Int32(bitPattern: p.loadUnaligned(as: UInt32.self))
            p += 4
        }
        if common & cmnName != 0 {
            let ref = p.loadUnaligned(as: attrreference_t.self)
            let length = max(0, Int(ref.attr_length) - 1) // drop the NUL terminator
            entry.nameBytes = UnsafeRawBufferPointer(start: p + Int(ref.attr_dataoffset), count: length)
            p += MemoryLayout<attrreference_t>.size
        }
        if entry.error != 0 {
            body(entry)
            return
        }
        if common & cmnDevID != 0 {
            entry.device = p.loadUnaligned(as: Int32.self)
            p += 4
        }
        var objectType: UInt32 = 0
        if common & cmnObjType != 0 {
            objectType = p.loadUnaligned(as: UInt32.self)
            p += 4
        }
        if common & cmnCrTime != 0 {
            entry.created = seconds(p.loadUnaligned(as: timespec.self))
            p += MemoryLayout<timespec>.size
        }
        if common & cmnModTime != 0 {
            entry.modified = seconds(p.loadUnaligned(as: timespec.self))
            p += MemoryLayout<timespec>.size
        }
        if common & cmnFlags != 0 {
            entry.flags = p.loadUnaligned(as: UInt32.self)
            p += 4
        }
        if common & cmnFileID != 0 {
            entry.inode = p.loadUnaligned(as: UInt64.self)
            p += 8
        }
        if common & cmnAddedTime != 0 {
            entry.added = seconds(p.loadUnaligned(as: timespec.self))
            p += MemoryLayout<timespec>.size
        }

        if returned.dirattr & dirMountStatus != 0 {
            entry.isMountPoint = p.loadUnaligned(as: UInt32.self) & mountPointFlag != 0
            p += 4
        }

        let file = returned.fileattr
        if file & fileLinkCount != 0 {
            entry.linkCount = p.loadUnaligned(as: UInt32.self)
            p += 4
        }
        if file & fileTotalSize != 0 {
            entry.logicalSize = p.loadUnaligned(as: Int64.self)
            p += 8
        }
        if file & fileAllocSize != 0 {
            entry.allocatedSize = p.loadUnaligned(as: Int64.self)
            p += 8
        }

        let ext = returned.forkattr
        if ext & extPrivateSize != 0 {
            entry.privateSize = p.loadUnaligned(as: Int64.self)
            p += 8
        }
        if ext & extCloneID != 0 {
            entry.cloneID = p.loadUnaligned(as: UInt64.self)
            p += 8
        }
        if ext & extCloneRefCount != 0 {
            entry.cloneRefCount = p.loadUnaligned(as: UInt32.self)
            p += 4
        }

        switch objectType {
        case typeRegular: entry.kind = .file
        case typeDirectory: entry.kind = .directory
        case typeLink: entry.kind = .symlink
        default: entry.kind = .other
        }
        body(entry)
    }

    @inline(__always)
    private static func seconds(_ ts: timespec) -> Double? {
        if ts.tv_sec == 0 && ts.tv_nsec == 0 { return nil }
        return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1_000_000_000
    }
}
