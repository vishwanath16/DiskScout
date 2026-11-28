import Foundation

/// Decides whether DiskScout may move an item to the Trash.
///
/// - `blocked`: never allowed (system files, top-level folders, DiskScout itself,
///   the insides of app-managed libraries). Shown as "Protected" in the UI.
/// - `warning`: allowed after an explicit, specific warning (iCloud Drive,
///   cloud-synced folders, whole photo/music libraries).
public struct PathGuard: Sendable {
    public enum Verdict: Equatable, Sendable {
        case allowed
        case warning(String)
        case blocked(String)

        public var isBlocked: Bool { if case .blocked = self { true } else { false } }
        public var message: String? {
            switch self {
            case .allowed: nil
            case let .warning(text), let .blocked(text): text
            }
        }
    }

    public struct Configuration: Sendable {
        public var homeDirectory: String
        public var appBundlePath: String?
        /// Mount points of all volumes (their roots are never deletable).
        public var volumeRoots: [String]
        /// System locations nothing may be deleted from.
        public var blockedPrefixes: [String]

        public init(homeDirectory: String, appBundlePath: String?, volumeRoots: [String],
                    blockedPrefixes: [String] = PathGuard.systemPrefixes) {
            self.homeDirectory = Self.normalize(homeDirectory)
            self.appBundlePath = appBundlePath.map(Self.normalize)
            self.volumeRoots = volumeRoots.map(Self.normalize)
            self.blockedPrefixes = blockedPrefixes
        }

        static func normalize(_ path: String) -> String {
            var p = (path as NSString).standardizingPath
            if p.count > 1, p.hasSuffix("/") { p.removeLast() }
            return p
        }
    }

    public let configuration: Configuration

    public init(configuration: Configuration) {
        self.configuration = configuration
    }

    /// The running app's configuration.
    public static func current(volumeRoots: [String] = []) -> PathGuard {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let app = Bundle.main.bundleURL.pathExtension == "app" ? canonical(Bundle.main.bundleURL.path) : nil
        return PathGuard(configuration: Configuration(
            homeDirectory: canonical(home), appBundlePath: app, volumeRoots: ["/"] + volumeRoots.map(canonical)
        ))
    }

    /// `realpath(3)`, or the path unchanged if it doesn't exist.
    public static func canonical(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    // System locations nothing may delete from. Both /private/... and the
    // /var, /etc aliases are listed because paths can arrive in either form.
    public static let systemPrefixes = [
        "/System", "/usr", "/bin", "/sbin", "/dev", "/cores",
        "/private/var/db", "/private/var/vm", "/private/var/root", "/private/var/folders", "/private/etc",
        "/private/var/protected", "/private/var/audit",
        "/var/db", "/var/vm", "/var/root", "/var/folders", "/etc",
        "/Library/Apple", "/Library/Keychains", "/Library/Extensions", "/Library/Security",
    ]
    static let allowedUnderBlocked = ["/usr/local"]

    static let topLevelFolders: Set<String> = [
        "/", "/Users", "/Applications", "/Library", "/private", "/Volumes", "/opt", "/var", "/tmp", "/private/tmp",
        "/private/var", "/Users/Shared", "/Applications/Utilities", "/Library/Application Support", "/Library/Caches",
    ]
    static let homeFolders = [
        "", "Library", "Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", "Public",
        "Applications", ".Trash", "Library/Application Support", "Library/Caches", "Library/Containers",
        "Library/Group Containers", "Library/Preferences", "Library/Mobile Documents", "Library/CloudStorage",
    ]
    /// Folders an app owns and indexes; removing files inside corrupts them.
    static let managedLibraryExtensions: Set<String> = [
        "photoslibrary", "musiclibrary", "tvlibrary", "aplibrary", "photolibrary", "imovielibrary",
    ]
    static let managedHomeFolders = [
        "Library/Mail", "Library/Messages", "Library/Keychains", "Library/Containers/com.apple.mail",
        "Library/Group Containers/group.com.apple.notes", "Library/Calendars", "Library/Safari",
    ]

    public func verdict(forPath rawPath: String) -> Verdict {
        let path = Configuration.normalize(rawPath)
        let home = configuration.homeDirectory

        if Self.topLevelFolders.contains(path) || configuration.volumeRoots.contains(path) {
            return .blocked("Top-level or system folder.")
        }
        for folder in Self.homeFolders where path == (folder.isEmpty ? home : home + "/" + folder) {
            return .blocked("Standard folder in your home folder. You can delete what’s inside it.")
        }

        if !Self.allowedUnderBlocked.contains(where: { Self.isSame(path, orInside: $0) }),
           configuration.blockedPrefixes.contains(where: { Self.isSame(path, orInside: $0) }) {
            return .blocked("Part of macOS.")
        }

        if let app = configuration.appBundlePath,
           Self.isSame(path, orInside: app) || Self.isSame(app, orInside: path) {
            return .blocked("Contains DiskScout itself.")
        }

        for folder in Self.managedHomeFolders where Self.isSame(path, orInside: home + "/" + folder) {
            return .blocked("Managed by a macOS app (Mail, Messages, Safari…). Delete items from within that app.")
        }
        if path.hasPrefix(home + "/Library/Keychains") {
            return .blocked("Keychains hold your passwords.")
        }

        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        for component in components.dropLast() {
            let ext = (component as NSString).pathExtension.lowercased()
            if Self.managedLibraryExtensions.contains(ext) {
                return .blocked("Inside a library managed by an app (e.g. Photos). Delete items from within that app.")
            }
        }

        if Self.isSame(path, orInside: home + "/Library/Mobile Documents") {
            return .warning("This is in iCloud Drive. Deleting it removes it from iCloud and from all your devices.")
        }
        if Self.isSame(path, orInside: home + "/Library/CloudStorage") {
            return .warning("This folder is synced by a cloud service. Deleting it may delete it from the cloud too.")
        }
        if let last = components.last {
            let ext = (last as NSString).pathExtension.lowercased()
            if Self.managedLibraryExtensions.contains(ext) {
                return .warning("This is an entire app library (for example your Photos library). Everything in it will be deleted.")
            }
        }
        return .allowed
    }

    /// `path` equals `base` or is inside it (component-wise, not string-prefix).
    public static func isSame(_ path: String, orInside base: String) -> Bool {
        if base == "/" { return true }
        return path == base || path.hasPrefix(base + "/")
    }
}
