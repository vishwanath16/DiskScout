import CryptoKit
import Darwin
import Foundation

/// Reads file contents for duplicate detection. Never follows symlinks, never
/// downloads cloud placeholders, and bypasses the page cache so hashing a large
/// disk doesn't evict everything else from memory.
enum FileHasher {
    /// Bytes sampled from the start, middle and end for the quick comparison.
    static let sampleSize = 32 * 1024
    static let chunkSize = 1 << 20

    /// Files up to this size are fully covered by the quick hash.
    static var quickHashCoversWholeFile: Int64 { Int64(sampleSize * 3) }

    struct ReadError: Error {
        let code: Int32
    }

    private static func open(_ path: String) throws -> Int32 {
        // Fail instead of downloading iCloud / File Provider placeholders.
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw ReadError(code: errno) }
        _ = fcntl(fd, F_NOCACHE, 1)
        return fd
    }

    /// SHA-256 of the first, middle and last 32 KB (the whole file if small).
    static func quickHash(path: String, size: Int64) throws -> Data {
        let fd = try open(path)
        defer { close(fd) }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: sampleSize)
        let offsets: [Int64]
        if size <= quickHashCoversWholeFile {
            offsets = Array(stride(from: Int64(0), to: max(size, 1), by: sampleSize))
        } else {
            offsets = [0, size / 2 - Int64(sampleSize / 2), size - Int64(sampleSize)]
        }
        for offset in offsets {
            let count = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress, sampleSize, off_t(offset)) }
            guard count >= 0 else { throw ReadError(code: errno) }
            buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0.prefix(count))) }
        }
        return Data(hasher.finalize())
    }

    /// SHA-256 of the entire file. Checks for cancellation between chunks.
    static func fullHash(path: String, onBytes: (Int) -> Void) throws -> Data {
        let fd = try open(path)
        defer { close(fd) }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        while true {
            if Task.isCancelled { throw CancellationError() }
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, chunkSize) }
            guard count >= 0 else { throw ReadError(code: errno) }
            if count == 0 { break }
            buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0.prefix(count))) }
            onBytes(count)
        }
        return Data(hasher.finalize())
    }

    struct CloneInfo: Equatable {
        let cloneID: UInt64
        let referenceCount: UInt32
        /// Bytes only this file uses (not shared with clones).
        let privateSize: Int64
    }

    /// APFS clone information for one file, if the file system reports it.
    static func cloneInfo(path: String) -> CloneInfo? {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.commonattr = attrgroup_t(truncatingIfNeeded: ATTR_CMN_RETURNED_ATTRS)
        list.forkattr = attrgroup_t(truncatingIfNeeded: ATTR_CMNEXT_PRIVATESIZE)
            | attrgroup_t(truncatingIfNeeded: ATTR_CMNEXT_CLONEID)
            | attrgroup_t(truncatingIfNeeded: ATTR_CMNEXT_CLONE_REFCNT)
        var buffer = [UInt8](repeating: 0, count: 256)
        let options = UInt32(FSOPT_ATTR_CMN_EXTENDED) | UInt32(FSOPT_NOFOLLOW)
        let result = buffer.withUnsafeMutableBytes { getattrlist(path, &list, $0.baseAddress, $0.count, options) }
        guard result == 0 else { return nil }
        return buffer.withUnsafeBytes { raw -> CloneInfo? in
            var p = raw.baseAddress! + MemoryLayout<UInt32>.size
            let returned = p.loadUnaligned(as: attribute_set_t.self)
            p += MemoryLayout<attribute_set_t>.size
            let fork = returned.forkattr
            var privateSize: Int64 = -1
            var cloneID: UInt64 = 0
            var refCount: UInt32 = 0
            if fork & attrgroup_t(truncatingIfNeeded: ATTR_CMNEXT_PRIVATESIZE) != 0 {
                privateSize = p.loadUnaligned(as: Int64.self); p += 8
            }
            if fork & attrgroup_t(truncatingIfNeeded: ATTR_CMNEXT_CLONEID) != 0 {
                cloneID = p.loadUnaligned(as: UInt64.self); p += 8
            }
            if fork & attrgroup_t(truncatingIfNeeded: ATTR_CMNEXT_CLONE_REFCNT) != 0 {
                refCount = p.loadUnaligned(as: UInt32.self)
            }
            guard cloneID != 0 || refCount != 0 || privateSize >= 0 else { return nil }
            return CloneInfo(cloneID: cloneID, referenceCount: refCount, privateSize: privateSize)
        }
    }
}
