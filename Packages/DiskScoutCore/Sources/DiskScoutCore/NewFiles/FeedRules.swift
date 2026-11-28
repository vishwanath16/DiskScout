import Foundation

/// Decides which new files belong in the feed and which source they came from.
///
/// The feed is for *your* files: Downloads, Desktop, screenshots, app media
/// (WhatsApp, Telegram), iCloud Drive, newly installed apps, external drives.
/// It hides app data in ~/Library, system folders, hidden folders, the insides of
/// app bundles, and (optionally) developer folders like node_modules.
public struct FeedRules: Sendable {
    public struct KnownFolder: Sendable, Hashable {
        public let path: String
        public let source: FeedSource
        public init(path: String, source: FeedSource) {
            self.path = path
            self.source = source
        }
    }

    public struct Volume: Sendable, Hashable {
        public let path: String
        public let name: String
        public init(path: String, name: String) {
            self.path = path
            self.name = name
        }
    }

    public var homeDirectory: String
    public var screenshotsFolder: String
    /// App media folders inside ~/Library that are worth showing.
    public var knownFolders: [KnownFolder]
    /// Mounted volumes other than the boot volume.
    public var volumes: [Volume]
    public var hidesDeveloperFolders: Bool

    public init(homeDirectory: String, screenshotsFolder: String? = nil, knownFolders: [KnownFolder] = [],
                volumes: [Volume] = [], hidesDeveloperFolders: Bool = true) {
        self.homeDirectory = homeDirectory
        self.screenshotsFolder = screenshotsFolder ?? homeDirectory + "/Desktop"
        self.knownFolders = knownFolders
        self.volumes = volumes
        self.hidesDeveloperFolders = hidesDeveloperFolders
    }

    /// Rules for this Mac: real screenshot location and installed messaging apps.
    public static func current(volumes: [Volume], hidesDeveloperFolders: Bool = true) -> FeedRules {
        let home = PathGuard.canonical(FileManager.default.homeDirectoryForCurrentUser.path)
        let screenshots = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")
            .map { ($0 as NSString).expandingTildeInPath }
            .map(PathGuard.canonical)
        return FeedRules(homeDirectory: home, screenshotsFolder: screenshots,
                         knownFolders: discoverAppFolders(home: home), volumes: volumes,
                         hidesDeveloperFolders: hidesDeveloperFolders)
    }

    static let whatsApp = FeedSource(id: "app:whatsapp", title: "WhatsApp", symbol: "message.fill")
    static let telegram = FeedSource(id: "app:telegram", title: "Telegram", symbol: "paperplane.fill")

    /// Media folders of messaging apps that keep files inside ~/Library.
    static func discoverAppFolders(home: String) -> [KnownFolder] {
        let fm = FileManager.default
        var folders: [KnownFolder] = []
        for base in ["\(home)/Library/Group Containers", "\(home)/Library/Containers"] {
            guard let entries = try? fm.contentsOfDirectory(atPath: base) else { continue }
            for entry in entries {
                let lower = entry.lowercased()
                let root = "\(base)/\(entry)"
                if lower.contains("whatsapp") {
                    for sub in ["Message/Media", "Data/Library/Application Support/WhatsApp/Media", "Data/Downloads"]
                    where fm.fileExists(atPath: "\(root)/\(sub)") {
                        folders.append(KnownFolder(path: "\(root)/\(sub)", source: whatsApp))
                    }
                } else if lower.contains("telegram") || lower.contains("keepcoder") {
                    for sub in ["Data/Downloads", "Downloads", "appstore/account-media", "stable/account-media"]
                    where fm.fileExists(atPath: "\(root)/\(sub)") {
                        folders.append(KnownFolder(path: "\(root)/\(sub)", source: telegram))
                    }
                }
            }
        }
        return folders
    }

    public static let developerFolders: Set<String> = [
        "node_modules", "__pycache__", "DerivedData", "site-packages", "venv", "Pods", "Carthage",
        "bower_components", "vendor", "target", "dist-packages",
    ]
    static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "plugin", "appex", "kext", "xpc", "photoslibrary", "musiclibrary",
        "tvlibrary", "imovielibrary", "fcpbundle", "xcodeproj", "xcworkspace", "xcarchive", "rtfd", "pages",
        "numbers", "key", "band", "logicx", "sparsebundle", "playground", "mlmodelc", "lproj", "docset",
    ]
    static let systemRoots = ["/System", "/Library", "/private", "/usr", "/bin", "/sbin", "/opt", "/cores", "/dev"]
    static let screenshotPrefixes = ["Screenshot", "Screen Shot", "Screen Recording", "CleanShot"]

    /// Folders to ask Spotlight about. Deliberately not the whole home folder:
    /// ~/Library generates thousands of app-data changes a day.
    public func spotlightScopes() -> [String] {
        let fm = FileManager.default
        let home = homeDirectory
        var scopes: [String] = []
        if let entries = try? fm.contentsOfDirectory(atPath: home) {
            for entry in entries.sorted() where !entry.hasPrefix(".") && entry != "Library" {
                var isDirectory: ObjCBool = false
                if fm.fileExists(atPath: "\(home)/\(entry)", isDirectory: &isDirectory), isDirectory.boolValue {
                    scopes.append("\(home)/\(entry)")
                }
            }
        }
        for extra in ["\(home)/Library/Mobile Documents/com~apple~CloudDocs", "\(home)/Library/CloudStorage",
                      "/Applications", "/Users/Shared"] where fm.fileExists(atPath: extra) {
            scopes.append(extra)
        }
        scopes += volumes.map(\.path)
        return scopes
    }

    // MARK: Inclusion

    public func includes(_ path: String) -> Bool {
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard !components.isEmpty else { return false }

        for component in components where component.hasPrefix(".") { return false }
        if hidesDeveloperFolders {
            for component in components.dropLast() where Self.developerFolders.contains(String(component)) {
                return false
            }
        }
        // Files inside an app bundle, Photos library etc. — the package itself may appear.
        for component in components.dropLast() {
            let ext = (component as NSString).pathExtension.lowercased()
            if !ext.isEmpty, Self.packageExtensions.contains(ext) { return false }
        }

        if knownFolders.contains(where: { PathGuard.isSame(path, orInside: $0.path) }) { return true }

        for volume in volumes where PathGuard.isSame(path, orInside: volume.path) {
            return path != volume.path
        }

        let home = homeDirectory
        if PathGuard.isSame(path, orInside: home) {
            if PathGuard.isSame(path, orInside: home + "/Library") {
                return PathGuard.isSame(path, orInside: home + "/Library/Mobile Documents")
                    || PathGuard.isSame(path, orInside: home + "/Library/CloudStorage")
            }
            return path != home
        }

        if path.hasPrefix("/Applications/") {
            return components.count <= 3 // apps, and apps in one subfolder (Utilities)
        }
        if path.hasPrefix("/Users/Shared/") { return true }
        if Self.systemRoots.contains(where: { PathGuard.isSame(path, orInside: $0) }) { return false }
        return false
    }

    // MARK: Sources

    public func source(for path: String) -> FeedSource {
        let name = (path as NSString).lastPathComponent
        let parent = (path as NSString).deletingLastPathComponent
        let home = homeDirectory

        if parent == screenshotsFolder, Self.screenshotPrefixes.contains(where: { name.hasPrefix($0) }) {
            return FeedSource(id: "screenshots", title: "Screenshots", symbol: "camera.viewfinder")
        }
        if let known = knownFolders.first(where: { PathGuard.isSame(path, orInside: $0.path) }) {
            return known.source
        }
        if PathGuard.isSame(path, orInside: home + "/Library/Mobile Documents") {
            return FeedSource(id: "icloud", title: "iCloud Drive", symbol: "icloud")
        }
        let cloudStorage = home + "/Library/CloudStorage/"
        if path.hasPrefix(cloudStorage) {
            let provider = path.dropFirst(cloudStorage.count).split(separator: "/").first.map(String.init) ?? "Cloud"
            let title = provider.split(separator: "-").first.map(String.init) ?? provider
            return FeedSource(id: "cloud:\(provider)", title: title, symbol: "cloud")
        }
        if path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/") {
            return FeedSource(id: "applications", title: "Applications", symbol: "square.grid.2x2")
        }
        if path.hasPrefix(home + "/") {
            let first = path.dropFirst(home.count + 1).split(separator: "/").first.map(String.init) ?? ""
            switch first {
            case "Downloads": return FeedSource(id: "home:Downloads", title: "Downloads", symbol: "arrow.down.circle")
            case "Desktop": return FeedSource(id: "home:Desktop", title: "Desktop", symbol: "menubar.dock.rectangle")
            case "Documents": return FeedSource(id: "home:Documents", title: "Documents", symbol: "doc")
            case "Pictures": return FeedSource(id: "home:Pictures", title: "Pictures", symbol: "photo")
            case "Movies": return FeedSource(id: "home:Movies", title: "Movies", symbol: "film")
            case "Music": return FeedSource(id: "home:Music", title: "Music", symbol: "music.note")
            default: return FeedSource(id: "home:\(first)", title: first, symbol: "folder")
            }
        }
        for volume in volumes.sorted(by: { $0.path.count > $1.path.count })
        where PathGuard.isSame(path, orInside: volume.path) {
            let relative = path.dropFirst(volume.path.count).split(separator: "/")
            if relative.count > 1, let first = relative.first {
                return FeedSource(id: "vol:\(volume.path)/\(first)", title: "\(volume.name) › \(first)", symbol: "externaldrive")
            }
            return FeedSource(id: "vol:\(volume.path)", title: volume.name, symbol: "externaldrive")
        }
        let folder = (parent as NSString).lastPathComponent
        return FeedSource(id: "folder:\(parent)", title: folder.isEmpty ? "/" : folder, symbol: "folder")
    }
}
