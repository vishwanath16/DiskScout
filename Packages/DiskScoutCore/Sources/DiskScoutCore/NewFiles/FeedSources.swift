import CoreServices
import Foundation

/// Ways to find recently added files. All synchronous: call off the main actor.
public enum FeedSources {
    /// On-disk size Spotlight computes (including for bundles); no SDK constant exists.
    private static var physicalSizeAttribute: CFString { "kMDItemPhysicalSize" as CFString }

    // MARK: Spotlight

    /// Files added or created since `since` within `scopes`, from the Spotlight
    /// index. Fast, but only covers indexed locations.
    public static func spotlight(since: Date, scopes: [String], rules: FeedRules, limit: Int = 20_000) -> [FeedItem] {
        guard !scopes.isEmpty else { return [] }
        let seconds = Int(max(60, Date().timeIntervalSince(since)))
        let queryString = "((kMDItemDateAdded >= $time.now(-\(seconds))) || (kMDItemFSCreationDate >= $time.now(-\(seconds))))"
            + " && (kMDItemContentType != \"public.folder\")"
        guard let query = MDQueryCreate(kCFAllocatorDefault, queryString as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(query, scopes as CFArray, 0)
        MDQuerySetMaxCount(query, limit)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        defer { MDQueryStop(query) }

        var items: [FeedItem] = []
        let count = MDQueryGetResultCount(query)
        items.reserveCapacity(count)
        for index in 0..<count {
            // kMDItemPath isn't in the query's value table; read it from the item.
            guard let raw = MDQueryGetResultAtIndex(query, index) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String, rules.includes(path) else { continue }
            let date = (MDItemCopyAttribute(item, kMDItemDateAdded) as? Date)
                ?? (MDItemCopyAttribute(item, kMDItemFSCreationDate) as? Date)
            guard let date, date >= since else { continue }
            let size = (MDItemCopyAttribute(item, physicalSizeAttribute) as? NSNumber)?.int64Value
                ?? (MDItemCopyAttribute(item, kMDItemFSSize) as? NSNumber)?.int64Value ?? 0
            let ext = (path as NSString).pathExtension
            let isPackage = FeedRules.packageExtensions.contains(ext.lowercased())
            let category = isPackage ? FileClassifier.packageCategory(ext) : FileClassifier.classifyFile(ext.lowercased())
            items.append(FeedItem(path: path, size: size, date: date, category: category, isPackage: isPackage))
        }
        return items
    }

    /// Whether Spotlight indexes the volume mounted at `root` (`mdutil -s`).
    public static func isSpotlightIndexed(volumeRoot root: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdutil")
        process.arguments = ["-s", root]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return output.contains("Indexing enabled")
    }

    // MARK: Scans

    /// Recent files from a scan (for volumes Spotlight doesn't index, and app
    /// folders inside ~/Library that Spotlight skips).
    public static func fromTree(_ tree: FileTree, edits: TreeEdits = TreeEdits(), since: Date,
                                rules: FeedRules, limit: Int = 20_000) -> [FeedItem] {
        var filter = FileFilter()
        filter.dateField = .added
        filter.since = since
        let result = FileQuery(source: .subtree(of: FileTree.root), filter: filter, sort: .created, limit: limit)
            .run(on: tree, edits: edits)
        return result.indices.compactMap { index in
            let path = tree.path(of: index)
            guard rules.includes(path) else { return nil }
            let node = tree[index]
            guard let date = node.addedDate ?? node.createdDate else { return nil }
            return FeedItem(path: path, size: edits.size(of: index, in: tree), date: date,
                            category: node.category, isPackage: node.kind == .package)
        }
    }

    /// Scans a small folder (e.g. WhatsApp media) and returns its recent files.
    public static func scanFolder(_ path: String, since: Date, rules: FeedRules) async -> [FeedItem] {
        guard let tree = try? await Scanner(options: ScanOptions(threadCount: 2)).scan(URL(fileURLWithPath: path)) else {
            return []
        }
        return fromTree(tree, since: since, rules: rules)
    }

    // MARK: Single paths (file events)

    /// Describes one path reported by FSEvents, or nil if it's gone, a plain
    /// folder, a symlink, excluded, or older than `since`. Paths inside a
    /// package resolve to the package itself.
    public static func item(atPath rawPath: String, since: Date, rules: FeedRules) -> FeedItem? {
        let path = packageRoot(of: rawPath) ?? rawPath
        guard rules.includes(path) else { return nil }
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey,
                                         .addedToDirectoryDateKey, .creationDateKey, .totalFileAllocatedSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink != true else { return nil }
        let ext = url.pathExtension
        let isPackage = values.isDirectory == true && FeedRules.packageExtensions.contains(ext.lowercased())
        guard values.isRegularFile == true || isPackage else { return nil }
        guard let date = values.addedToDirectoryDate ?? values.creationDate, date >= since else { return nil }
        let size = isPackage ? directorySize(url) : Int64(values.totalFileAllocatedSize ?? 0)
        let category = isPackage ? FileClassifier.packageCategory(ext) : FileClassifier.classifyFile(ext.lowercased())
        return FeedItem(path: path, size: size, date: date, category: category, isPackage: isPackage)
    }

    /// The outermost package containing `path` (e.g. ".../Foo.app" for a file inside it).
    static func packageRoot(of path: String) -> String? {
        var built = ""
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            built += "/" + component
            let ext = (component as NSString).pathExtension.lowercased()
            if !ext.isEmpty, FeedRules.packageExtensions.contains(ext) { return built == path ? nil : built }
        }
        return nil
    }

    static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey], options: []) else { return 0 }
        var total: Int64 = 0
        for case let child as URL in enumerator {
            total += Int64((try? child.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}
