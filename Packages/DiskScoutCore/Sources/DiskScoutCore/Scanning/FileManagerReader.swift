import Foundation

/// Slower reference reader using `FileManager` + URL resource values. Used to
/// cross-check `BulkAttributeReader` in tests and available as a fallback.
public struct FileManagerReader: DirectoryReader {
    public init() {}
    public func makeSession() -> any DirectoryReadSession { FileManagerReadSession() }
}

final class FileManagerReadSession: DirectoryReadSession {
    private static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .isVolumeKey,
        .totalFileAllocatedSizeKey, .totalFileSizeKey, .linkCountKey, .fileIdentifierKey,
        .creationDateKey, .contentModificationDateKey, .addedToDirectoryDateKey,
    ]

    func readDirectory(atPath path: String, _ body: (RawEntry) -> Void) throws(DirectoryReadError) {
        // Match the bulk reader: refuse to open a symlinked directory.
        var info = stat()
        if lstat(path, &info) != 0 { throw DirectoryReadError(code: errno) }
        if info.st_mode & S_IFMT == S_IFLNK { throw DirectoryReadError(code: ELOOP) }
        if info.st_mode & S_IFMT != S_IFDIR { throw DirectoryReadError(code: ENOTDIR) }

        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: path, isDirectory: true),
                includingPropertiesForKeys: Self.keys, options: []
            )
        } catch {
            let ns = error as NSError
            let posix = (ns.userInfo[NSUnderlyingErrorKey] as? NSError).flatMap {
                $0.domain == NSPOSIXErrorDomain ? Int32($0.code) : nil
            }
            throw DirectoryReadError(code: posix ?? (ns.code == NSFileReadNoPermissionError ? EACCES : EIO))
        }

        for url in urls {
            var entry = RawEntry()
            var st = stat()
            let hasStat = lstat(url.path, &st) == 0
            if let values = try? url.resourceValues(forKeys: Set(Self.keys)) {
                if values.isSymbolicLink == true {
                    entry.kind = .symlink
                } else if values.isDirectory == true {
                    entry.kind = .directory
                    entry.isMountPoint = values.isVolume == true
                } else if values.isRegularFile == true {
                    entry.kind = .file
                } else {
                    entry.kind = .other
                }
                entry.allocatedSize = Int64(values.totalFileAllocatedSize ?? 0)
                entry.logicalSize = Int64(values.totalFileSize ?? 0)
                entry.linkCount = UInt32(values.linkCount ?? 1)
                entry.created = values.creationDate?.timeIntervalSince1970
                entry.modified = values.contentModificationDate?.timeIntervalSince1970
                entry.added = values.addedToDirectoryDate?.timeIntervalSince1970
            } else {
                entry.error = EIO
            }
            if hasStat {
                entry.inode = UInt64(st.st_ino)
                entry.device = st.st_dev
                entry.flags = st.st_flags
                if entry.kind != .file && entry.kind != .directory {
                    entry.allocatedSize = Int64(st.st_blocks) * 512
                }
            }
            if entry.kind == .directory {
                // Directories have no meaningful allocated size of their own here.
                entry.allocatedSize = 0
                entry.logicalSize = 0
            }
            var name = url.lastPathComponent
            name.withUTF8 { utf8 in
                entry.nameBytes = UnsafeRawBufferPointer(utf8)
                body(entry)
            }
        }
    }
}
