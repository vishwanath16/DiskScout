import CoreServices
import Foundation

public struct InstalledApp: Sendable, Hashable, Codable {
    public let bundleID: String?
    /// Name shown in Finder ("Visual Studio Code").
    public let name: String
    public let path: String
    /// Internal names (CFBundleName, executable: "Code"), used for matching
    /// data folders, which are often named after these.
    public let aliases: [String]?

    public init(bundleID: String?, name: String, path: String, aliases: [String]? = nil) {
        self.bundleID = bundleID
        self.name = name
        self.path = path
        self.aliases = aliases
    }
}

/// Everything DiskScout knows is (or was recently) installed. Used to tell
/// app data that still belongs to an app from leftovers of removed apps.
public struct InstalledApps: Sendable {
    public let apps: [InstalledApp]
    private let bundleIDs: Set<String>
    private let normalizedNames: Set<String>
    /// Second component of reverse-DNS IDs ("google" in com.google.Chrome).
    private let vendors: Set<String>

    public init(apps: [InstalledApp]) {
        self.apps = apps
        bundleIDs = Set(apps.compactMap { $0.bundleID?.lowercased() })
        var names = Set<String>()
        for app in apps {
            names.insert(Self.normalize(app.name))
            names.insert(Self.normalize(((app.path as NSString).lastPathComponent as NSString).deletingPathExtension))
            for alias in app.aliases ?? [] { names.insert(Self.normalize(alias)) }
        }
        normalizedNames = names.filter { $0.count >= 3 }
        vendors = Set(apps.compactMap { app in
            app.bundleID?.lowercased().split(separator: ".").dropFirst().first.map { Self.normalize(String($0)) }
        }.filter { $0.count >= 3 })
    }

    static func normalize(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// True if `id` is an installed app's bundle ID, a sub-ID of one (helpers,
    /// extensions: "com.x.App.widget"), or a parent of one.
    public func isInstalled(bundleID id: String) -> Bool {
        let id = id.lowercased()
        if bundleIDs.contains(id) { return true }
        for installed in bundleIDs where id.hasPrefix(installed + ".") || installed.hasPrefix(id + ".") {
            return true
        }
        return false
    }

    public func app(forBundleID id: String) -> InstalledApp? {
        let lower = id.lowercased()
        return apps.first { $0.bundleID?.lowercased() == lower }
            ?? apps.first { app in app.bundleID.map { lower.hasPrefix($0.lowercased() + ".") } ?? false }
    }

    /// An installed app from the same developer as `id` (same second component:
    /// "autodesk" in com.autodesk.Tool), if any.
    public func appFromSameDeveloper(as id: String) -> InstalledApp? {
        let parts = id.lowercased().split(separator: ".")
        guard parts.count >= 2 else { return nil }
        let prefix = "\(parts[0]).\(parts[1])."
        return apps.first { $0.bundleID?.lowercased().hasPrefix(prefix) == true }
    }

    /// Whether a plain folder name ("Code", "Docker Desktop", "Google") could
    /// belong to an installed app. Deliberately generous: a false "installed"
    /// only hides a leftover, a false "not installed" could delete real data.
    public func matches(folderName name: String) -> Bool {
        let folder = Self.normalize(name)
        guard folder.count >= 3 else { return true } // too short to judge
        if vendors.contains(folder) { return true }
        for app in normalizedNames where app.contains(folder) || folder.contains(app) {
            return true
        }
        return false
    }

    // MARK: Discovery

    static let searchFolders = [
        "/Applications", "/System/Applications", "/System/Applications/Utilities",
        "/Applications/Utilities", NSHomeDirectory() + "/Applications",
    ]

    /// Apps in the usual folders, in an Applications folder on any mounted
    /// volume, and anywhere Spotlight knows of, plus `remembered` (apps seen
    /// before, e.g. on a drive that's currently ejected).
    public static func discover(remembered: [InstalledApp] = []) -> InstalledApps {
        var found: [String: InstalledApp] = [:]
        func add(_ url: URL) {
            guard found[url.path] == nil, let app = describe(url) else { return }
            found[url.path] = app
        }
        var folders = searchFolders
        if let volumes = try? FileManager.default.contentsOfDirectory(atPath: "/Volumes") {
            folders += volumes.map { "/Volumes/\($0)/Applications" }
        }
        for folder in folders {
            for url in appBundles(in: URL(fileURLWithPath: folder), depth: 2) { add(url) }
        }
        for path in spotlightApplicationPaths() { add(URL(fileURLWithPath: path)) }
        var apps = Array(found.values)
        let known = Set(apps.compactMap(\.bundleID))
        apps += rememberedStillRelevant(remembered).filter { $0.bundleID.map { !known.contains($0) } ?? true }
        return InstalledApps(apps: apps)
    }

    /// Remembered apps only count while their drive is *not* mounted (an
    /// ejected drive's apps still exist). If the drive is mounted, the live
    /// search is authoritative, so uninstalled apps aren't remembered forever.
    static func rememberedStillRelevant(_ remembered: [InstalledApp]) -> [InstalledApp] {
        remembered.filter { app in
            guard app.path.hasPrefix("/Volumes/") else { return false }
            let parts = app.path.split(separator: "/")
            guard parts.count >= 2 else { return false }
            return !FileManager.default.fileExists(atPath: "/Volumes/\(parts[1])")
        }
    }

    /// Apps on external drives, worth remembering for when the drive is ejected.
    public var externalApps: [InstalledApp] { apps.filter { $0.path.hasPrefix("/Volumes/") } }

    static func describe(_ url: URL) -> InstalledApp? {
        guard url.pathExtension == "app" else { return nil }
        // The name shown in Finder (file name), e.g. "Visual Studio Code" rather than "Code".
        let bundle = Bundle(url: url)
        let info = bundle?.infoDictionary ?? [:]
        let aliases = ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"].compactMap { info[$0] as? String }
        return InstalledApp(bundleID: bundle?.bundleIdentifier, name: url.deletingPathExtension().lastPathComponent,
                            path: url.path, aliases: Array(Set(aliases)))
    }

    static func appBundles(in folder: URL, depth: Int) -> [URL] {
        guard depth > 0, let entries = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var result: [URL] = []
        for entry in entries {
            if entry.pathExtension == "app" {
                result.append(entry)
            } else if (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                result += appBundles(in: entry, depth: depth - 1)
            }
        }
        return result
    }

    static func spotlightApplicationPaths() -> [String] {
        let query = "kMDItemContentType == \"com.apple.application-bundle\""
        guard let mdQuery = MDQueryCreate(kCFAllocatorDefault, query as CFString, nil, nil) else { return [] }
        MDQuerySetMaxCount(mdQuery, 5000)
        guard MDQueryExecute(mdQuery, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        defer { MDQueryStop(mdQuery) }
        var paths: [String] = []
        for index in 0..<MDQueryGetResultCount(mdQuery) {
            guard let raw = MDQueryGetResultAtIndex(mdQuery, index) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String else { continue }
            // Skip apps nested inside other bundles (helpers) and in the Trash.
            let inner = path.dropLast(4)
            if inner.contains(".app/") || path.contains("/.Trash") { continue }
            paths.append(path)
        }
        return paths
    }
}
