import Foundation

/// Saves and loads `FileTree`s as compact binary files, one per key (normally
/// the volume UUID).
///
/// Format (little-endian):
///   "DSCN" | formatVersion u32 | nodeStride u32 | metadataLength u32 | metadata JSON
///   | nodeCount u64 | nameBytes u64 | nodes (raw) | names (raw)
public struct ScanStore: Sendable {
    public let directory: URL

    static let magic: [UInt8] = Array("DSCN".utf8)
    static let formatVersion: UInt32 = 1

    public init(directory: URL = ScanStore.defaultDirectory) {
        self.directory = directory
    }

    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DiskScout/Scans", isDirectory: true)
    }

    private struct Metadata: Codable {
        var rootPath: String
        var scannedAt: Date
        var volumeID: String?
        var stats: ScanStats
        var categoryTotals: [String: CategoryTotal]
        var eventID: UInt64?
    }

    public enum StoreError: Error, Equatable {
        case notAScanFile
        case incompatibleVersion
        case corrupt
    }

    public func fileURL(forKey key: String) -> URL {
        let safe = key.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }
        return directory.appendingPathComponent(String(safe)).appendingPathExtension("dscan")
    }

    public func save(_ tree: FileTree, key: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let metadata = Metadata(
            rootPath: tree.rootPath, scannedAt: tree.scannedAt, volumeID: tree.volumeID, stats: tree.stats,
            categoryTotals: Dictionary(uniqueKeysWithValues: tree.categoryTotals.map { ($0.key.rawValue, $0.value) }),
            eventID: tree.eventID
        )
        let json = try JSONEncoder().encode(metadata)

        var data = Data()
        let nodeBytes = tree.nodes.count * MemoryLayout<FileNode>.stride
        data.reserveCapacity(32 + json.count + nodeBytes + tree.names.count)
        data.append(contentsOf: Self.magic)
        Self.append(Self.formatVersion, to: &data)
        Self.append(UInt32(MemoryLayout<FileNode>.stride), to: &data)
        Self.append(UInt32(json.count), to: &data)
        data.append(json)
        Self.append(UInt64(tree.nodes.count), to: &data)
        Self.append(UInt64(tree.names.count), to: &data)
        tree.nodes.withUnsafeBytes { data.append(contentsOf: $0) }
        tree.names.withUnsafeBytes { data.append(contentsOf: $0) }

        try data.write(to: fileURL(forKey: key), options: .atomic)
        // A fresh scan supersedes any edits recorded against the old one.
        try? FileManager.default.removeItem(at: editsURL(forKey: key))
    }

    /// `nil` if nothing is saved for `key`. Throws if the file is unusable
    /// (callers should treat that as "no cache" and rescan).
    public func load(key: String) throws -> FileTree? {
        let url = fileURL(forKey: key)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        return try Self.decode(data)
    }

    public func remove(key: String) throws {
        for url in [fileURL(forKey: key), editsURL(forKey: key)]
        where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    // MARK: Edits (items trashed since the scan)

    func editsURL(forKey key: String) -> URL {
        fileURL(forKey: key).deletingPathExtension().appendingPathExtension("edits.json")
    }

    public func saveEdits(_ edits: TreeEdits, key: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(edits).write(to: editsURL(forKey: key), options: .atomic)
    }

    /// Empty edits if none are saved or the file is unreadable.
    public func loadEdits(key: String) -> TreeEdits {
        guard let data = try? Data(contentsOf: editsURL(forKey: key)),
              let edits = try? JSONDecoder().decode(TreeEdits.self, from: data) else { return TreeEdits() }
        return edits
    }

    static func decode(_ data: Data) throws -> FileTree {
        var offset = 0
        func take(_ count: Int) throws -> Data {
            guard count >= 0, offset + count <= data.count else { throw StoreError.corrupt }
            defer { offset += count }
            return data.subdata(in: (data.startIndex + offset)..<(data.startIndex + offset + count))
        }
        func read<T: FixedWidthInteger>(_: T.Type) throws -> T {
            let bytes = try take(MemoryLayout<T>.size)
            return bytes.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(as: T.self)) }
        }

        guard data.count >= 4, Array(data.prefix(4)) == magic else { throw StoreError.notAScanFile }
        offset = 4
        guard try read(UInt32.self) == formatVersion,
              try read(UInt32.self) == UInt32(MemoryLayout<FileNode>.stride)
        else { throw StoreError.incompatibleVersion }

        let jsonLength = Int(try read(UInt32.self))
        let metadata = try JSONDecoder().decode(Metadata.self, from: take(jsonLength))
        let nodeCount = Int(try read(UInt64.self))
        let nameCount = Int(try read(UInt64.self))
        let nodeByteCount = nodeCount * MemoryLayout<FileNode>.stride
        guard nodeCount > 0, offset + nodeByteCount + nameCount == data.count else { throw StoreError.corrupt }

        let nodes = [FileNode](unsafeUninitializedCapacity: nodeCount) { buffer, initialized in
            data.withUnsafeBytes { raw in
                UnsafeMutableRawBufferPointer(buffer).copyMemory(
                    from: UnsafeRawBufferPointer(rebasing: raw[offset..<(offset + nodeByteCount)]))
            }
            initialized = nodeCount
        }
        offset += nodeByteCount
        let names = [UInt8](data[(data.startIndex + offset)..<(data.startIndex + offset + nameCount)])

        // Cheap structural sanity check so a damaged file can't cause out-of-range access.
        for node in nodes {
            guard Int(node.parent) < nodeCount,
                  Int(node.nameOffset) + Int(node.nameLength) <= nameCount,
                  node.firstChild < 0 || Int(node.firstChild) + Int(node.childCount) <= nodeCount
            else { throw StoreError.corrupt }
        }

        var totals: [FileCategory: CategoryTotal] = [:]
        for (key, value) in metadata.categoryTotals {
            if let category = FileCategory(rawValue: key) { totals[category] = value }
        }
        return FileTree(
            rootPath: metadata.rootPath, scannedAt: metadata.scannedAt, stats: metadata.stats,
            volumeID: metadata.volumeID, categoryTotals: totals, nodes: nodes, names: names,
            eventID: metadata.eventID
        )
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}
