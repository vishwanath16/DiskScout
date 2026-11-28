import Darwin
import Foundation

public enum JunkTier: Int, Sendable, Comparable, CaseIterable {
    /// Rebuilt automatically when needed (caches, logs, build products).
    case safe
    /// Usually unneeded, but check first (archives, installers, old simulators).
    case review
    /// Educated guesses (data of apps that seem uninstalled).
    case advanced

    public var title: String {
        switch self {
        case .safe: "Safe"
        case .review: "Review"
        case .advanced: "Advanced"
        }
    }

    public static func < (lhs: JunkTier, rhs: JunkTier) -> Bool { lhs.rawValue < rhs.rawValue }
}

public enum JunkCategoryID: String, Sendable, CaseIterable {
    case userCaches, userLogs, derivedData, simulatorCaches, xcodeArchives, deviceSupport
    case oldInstallers, unavailableSimulators, leftovers
}

public enum CleanMethod: Sendable {
    /// Moved to the Trash (recoverable until it's emptied).
    case moveToTrash
    /// Deleted by `xcrun simctl delete` (permanent).
    case deleteSimulators
}

public struct JunkItem: Sendable, Hashable, Identifiable {
    public let id: String
    public let path: String
    public let title: String
    public let detail: String
    public let bytes: Int64
    public let lastModified: Date?
    /// App the item belongs to, when known (for icons and "app is running").
    public let bundleID: String?
    public let appPath: String?
    public let simulatorUDID: String?
}

public struct JunkCategory: Sendable, Identifiable {
    public let id: JunkCategoryID
    public let title: String
    public let explanation: String
    public let tier: JunkTier
    public let symbol: String
    public let method: CleanMethod
    public var items: [JunkItem]

    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
}

/// Finds reclaimable junk in the user's home folder. Reads only; never deletes.
public struct JunkScanner: Sendable {
    public let home: String
    public let apps: InstalledApps
    public var oldInstallerAge: TimeInterval = 0
    public var simulatorProvider: @Sendable () -> [SimulatorDevice] = { Simulators.unavailableDevices() }
    public var now = Date()

    public init(home: String = PathGuard.canonical(FileManager.default.homeDirectoryForCurrentUser.path),
                apps: InstalledApps) {
        self.home = home
        self.apps = apps
    }

    /// Reports the area being examined.
    public typealias Progress = @Sendable (String) -> Void

    public func scan(progress: Progress = { _ in }) async -> [JunkCategory] {
        var categories: [JunkCategory] = []
        func add(_ category: JunkCategory?) {
            if let category, !category.items.isEmpty { categories.append(category) }
        }
        progress("Caches"); add(await userCaches())
        progress("Logs"); add(await childrenCategory(.userLogs, root: "Library/Logs"))
        progress("Xcode build data"); add(await derivedData())
        progress("Simulator caches"); add(await childrenCategory(.simulatorCaches, root: "Library/Developer/CoreSimulator/Caches"))
        progress("Xcode archives"); add(await archives())
        progress("Device support files"); add(await deviceSupport())
        progress("Downloads"); add(await oldInstallers())
        progress("Simulators"); add(await unavailableSimulators())
        progress("App leftovers"); add(await leftovers())
        return categories
    }

    // MARK: Category definitions

    static func template(_ id: JunkCategoryID) -> JunkCategory {
        switch id {
        case .userCaches:
            JunkCategory(id: id, title: "App Caches",
                         explanation: "Temporary data apps keep to work faster. Apps recreate it as needed; the first launch afterwards may be a little slower.",
                         tier: .safe, symbol: "archivebox", method: .moveToTrash, items: [])
        case .userLogs:
            JunkCategory(id: id, title: "Logs & Crash Reports",
                         explanation: "Diagnostic logs written by apps. Only useful when troubleshooting.",
                         tier: .safe, symbol: "doc.text.magnifyingglass", method: .moveToTrash, items: [])
        case .derivedData:
            JunkCategory(id: id, title: "Xcode Build Data (DerivedData)",
                         explanation: "Intermediate build products and indexes. Xcode rebuilds them; the next build takes longer.",
                         tier: .safe, symbol: "hammer", method: .moveToTrash, items: [])
        case .simulatorCaches:
            JunkCategory(id: id, title: "Simulator Caches",
                         explanation: "Caches used by the iOS Simulator. Recreated automatically.",
                         tier: .safe, symbol: "iphone", method: .moveToTrash, items: [])
        case .xcodeArchives:
            JunkCategory(id: id, title: "Xcode Archives",
                         explanation: "Builds you archived for distribution. They contain debug symbols needed to read crash reports from those versions — keep the ones you still support.",
                         tier: .review, symbol: "shippingbox", method: .moveToTrash, items: [])
        case .deviceSupport:
            JunkCategory(id: id, title: "Device Support Files",
                         explanation: "Debug symbols Xcode copied from iPhones and other devices, one folder per OS version. Xcode copies them again the next time that device is connected.",
                         tier: .review, symbol: "cable.connector", method: .moveToTrash, items: [])
        case .oldInstallers:
            JunkCategory(id: id, title: "Installers in Downloads",
                         explanation: "Disk images and installer packages you downloaded. Once the app is installed, they're usually not needed.",
                         tier: .review, symbol: "arrow.down.app", method: .moveToTrash, items: [])
        case .unavailableSimulators:
            JunkCategory(id: id, title: "Unavailable Simulators",
                         explanation: "Simulators for iOS versions no longer installed in Xcode. They can't run. Deleted with Xcode's simctl tool — this is permanent, not the Trash.",
                         tier: .review, symbol: "iphone.slash", method: .deleteSimulators, items: [])
        case .leftovers:
            JunkCategory(id: id, title: "Leftovers of Removed Apps",
                         explanation: "Settings and data folders whose app DiskScout couldn’t find on this Mac. This is a guess: if an app lives somewhere unusual or on a drive that isn’t connected, its data may appear here. Check each item.",
                         tier: .advanced, symbol: "puzzlepiece.extension", method: .moveToTrash, items: [])
        }
    }

    private func url(_ relative: String) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent(relative, isDirectory: true)
    }

    /// Scans `root` and returns each direct child with its total size.
    private func children(of root: URL) async -> [(path: String, name: String, bytes: Int64, modified: Date?, isDirectory: Bool)] {
        guard let tree = try? await Scanner(options: ScanOptions(threadCount: 4)).scan(root) else { return [] }
        return tree.children(of: FileTree.root).compactMap { index in
            let node = tree[index]
            let path = tree.path(of: index)
            guard !Self.isRestricted(path) else { return nil }
            return (path, tree.name(of: index), node.size, latestModification(in: tree, below: index),
                    node.kind == .directory || node.kind == .package)
        }
    }

    /// Newest modification date anywhere inside an item (a folder's own date
    /// only changes when entries are added or removed).
    private func latestModification(in tree: FileTree, below index: Int) -> Date? {
        var latest = tree[index].modified
        var stack = [index]
        var visited = 0
        while let current = stack.popLast(), visited < 200_000 {
            visited += 1
            for child in tree.children(of: current) {
                latest = max(latest, tree[child].modified)
                if tree[child].kind == .directory { stack.append(child) }
            }
        }
        return latest == FileNode.unknownDate ? nil : Date(timeIntervalSinceReferenceDate: TimeInterval(latest))
    }

    /// SIP-protected / data-vault items can't be moved; leave them out.
    static func isRestricted(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return true }
        let flags = info.st_flags
        return flags & UInt32(SF_RESTRICTED) != 0 || flags & UInt32(UF_DATAVAULT) != 0 || flags & UInt32(SF_NOUNLINK) != 0
    }

    private func childrenCategory(_ id: JunkCategoryID, root relative: String) async -> JunkCategory? {
        var category = Self.template(id)
        category.items = await children(of: url(relative))
            .filter { $0.bytes > 0 }
            .map { JunkItem(id: $0.path, path: $0.path, title: $0.name, detail: "", bytes: $0.bytes,
                            lastModified: $0.modified, bundleID: nil, appPath: nil, simulatorUDID: nil) }
            .sorted { $0.bytes > $1.bytes }
        return category
    }

    private func userCaches() async -> JunkCategory? {
        var category = Self.template(.userCaches)
        category.items = await children(of: url("Library/Caches")).filter { $0.bytes > 0 }.map { child in
            let id = LeftoverDetector.bundleID(fromFolderName: child.name, area: .applicationSupport)
            let app = id.flatMap { apps.app(forBundleID: $0) }
            var detail = ""
            if LeftoverDetector.isApple(child.name) {
                detail = "Used by macOS; rebuilt automatically"
            } else if let id, app == nil, !apps.isInstalled(bundleID: id) {
                detail = "App not installed"
            }
            return JunkItem(id: child.path, path: child.path, title: app?.name ?? child.name, detail: detail,
                            bytes: child.bytes, lastModified: child.modified, bundleID: id,
                            appPath: app?.path, simulatorUDID: nil)
        }
        .sorted { $0.bytes > $1.bytes }
        return category
    }

    private func derivedData() async -> JunkCategory? {
        var category = Self.template(.derivedData)
        category.items = await children(of: url("Library/Developer/Xcode/DerivedData")).filter { $0.bytes > 0 }.map { child in
            JunkItem(id: child.path, path: child.path, title: Self.projectName(fromDerivedData: child.name),
                     detail: child.name, bytes: child.bytes, lastModified: child.modified,
                     bundleID: nil, appPath: nil, simulatorUDID: nil)
        }
        .sorted { $0.bytes > $1.bytes }
        return category
    }

    /// "MyApp-bxkqzjnwflsdgaexkzbdbqyrmhmp" → "MyApp".
    static func projectName(fromDerivedData name: String) -> String {
        if let range = name.range(of: #"-[a-z]{28}$"#, options: .regularExpression) {
            return String(name[..<range.lowerBound])
        }
        return name
    }

    private func archives() async -> JunkCategory? {
        var category = Self.template(.xcodeArchives)
        let root = url("Library/Developer/Xcode/Archives")
        guard let tree = try? await Scanner(options: ScanOptions(threadCount: 4)).scan(root) else { return nil }
        category.items = tree.nodes.indices.compactMap { index -> JunkItem? in
            let name = tree.name(of: index)
            guard tree[index].kind == .package, name.hasSuffix(".xcarchive") else { return nil }
            let path = tree.path(of: index)
            return JunkItem(id: path, path: path, title: String(name.dropLast(".xcarchive".count)),
                            detail: tree.name(of: Int(tree[index].parent)), bytes: tree[index].size,
                            lastModified: tree[index].createdDate, bundleID: nil, appPath: nil, simulatorUDID: nil)
        }
        .sorted { $0.bytes > $1.bytes }
        return category
    }

    private func deviceSupport() async -> JunkCategory? {
        var category = Self.template(.deviceSupport)
        let xcode = url("Library/Developer/Xcode")
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: xcode.path))?
            .filter { $0.hasSuffix("DeviceSupport") } ?? []
        for folder in folders.sorted() {
            let platform = folder.replacingOccurrences(of: " DeviceSupport", with: "")
            for child in await children(of: xcode.appendingPathComponent(folder)) where child.bytes > 0 {
                category.items.append(JunkItem(
                    id: child.path, path: child.path, title: "\(platform) \(child.name)", detail: "",
                    bytes: child.bytes, lastModified: child.modified, bundleID: nil, appPath: nil, simulatorUDID: nil))
            }
        }
        category.items.sort { $0.bytes > $1.bytes }
        return category
    }

    static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "xip", "iso"]

    private func oldInstallers() async -> JunkCategory? {
        var category = Self.template(.oldInstallers)
        let downloads = url("Downloads")
        guard let tree = try? await Scanner(options: ScanOptions(threadCount: 2)).scan(downloads) else { return nil }
        category.items = tree.nodes.indices.compactMap { index -> JunkItem? in
            guard index != FileTree.root else { return nil }
            let node = tree[index]
            let name = tree.name(of: index)
            let ext = (name as NSString).pathExtension.lowercased()
            guard Self.installerExtensions.contains(ext), node.kind == .file || node.kind == .package,
                  tree.lineage(of: index).count <= 3 else { return nil } // Downloads and one subfolder
            let date = node.addedDate ?? node.createdDate
            if let date, now.timeIntervalSince(date) < oldInstallerAge { return nil }
            let path = tree.path(of: index)
            let detail = date.map { "Downloaded \($0.formatted(.relative(presentation: .named, unitsStyle: .wide)))" } ?? ""
            return JunkItem(id: path, path: path, title: name, detail: detail, bytes: node.size,
                            lastModified: date, bundleID: nil, appPath: nil, simulatorUDID: nil)
        }
        .sorted { $0.bytes > $1.bytes }
        return category
    }

    private func unavailableSimulators() async -> JunkCategory? {
        var category = Self.template(.unavailableSimulators)
        for device in simulatorProvider() {
            var bytes: Int64 = 0
            if let path = device.devicePath,
               let tree = try? await Scanner(options: ScanOptions(threadCount: 2)).scan(URL(fileURLWithPath: path)) {
                bytes = tree.totalSize
            }
            category.items.append(JunkItem(
                id: "simulator:\(device.udid)", path: device.devicePath ?? "", title: "\(device.name) (\(device.runtime))",
                detail: device.availabilityError ?? "Runtime not installed", bytes: bytes, lastModified: nil,
                bundleID: nil, appPath: nil, simulatorUDID: device.udid))
        }
        category.items.sort { $0.bytes > $1.bytes }
        return category
    }

    private func leftovers() async -> JunkCategory? {
        var category = Self.template(.leftovers)
        let detector = LeftoverDetector(apps: apps)
        for area in LeftoverDetector.Area.allCases {
            for child in await children(of: url("Library/\(area.rawValue)")) where child.bytes >= 100_000 {
                let verdict = detector.verdict(folderName: child.name, area: area, lastModified: child.modified, now: now)
                guard verdict.isLeftover else { continue }
                category.items.append(JunkItem(
                    id: child.path, path: child.path, title: child.name,
                    detail: "\(area.rawValue) · \(verdict.reason)", bytes: child.bytes, lastModified: child.modified,
                    bundleID: verdict.bundleID, appPath: nil, simulatorUDID: nil))
            }
        }
        category.items.sort { $0.bytes > $1.bytes }
        return category
    }
}
