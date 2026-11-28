import Foundation

/// Decides whether a folder in ~/Library belongs to an app that is no longer
/// installed. Conservative by design: when unsure, it says "not a leftover".
public struct LeftoverDetector: Sendable {
    public enum Area: String, Sendable, CaseIterable {
        case applicationSupport = "Application Support"
        case containers = "Containers"
        case groupContainers = "Group Containers"
        case savedState = "Saved Application State"
        case httpStorages = "HTTPStorages"
        case webKit = "WebKit"
    }

    public struct Verdict: Sendable, Equatable {
        public let isLeftover: Bool
        public let reason: String
        public let bundleID: String?
    }

    public let apps: InstalledApps
    /// Bundle ID of DiskScout itself (its own data is never a leftover).
    public let ownBundleID: String?
    /// Plain-named folders must be untouched for this long to be suggested.
    public var staleAfter: TimeInterval = 60 * 86_400

    public init(apps: InstalledApps, ownBundleID: String? = Bundle.main.bundleIdentifier) {
        self.apps = apps
        self.ownBundleID = ownBundleID
    }

    /// macOS's own folders in Application Support that have no matching app.
    static let systemFolders: Set<String> = [
        "addressbook", "animoji", "appstore", "callhistorydb", "callhistorytransactions", "campouiinternal",
        "clouddocs", "crashreporter", "differentialprivacy", "diskimages", "facetime", "fileprovider",
        "intelligenceflow", "knowledge", "music", "icloud", "icdd", "mobilesync", "dock", "syncservices",
        "accounts", "mail", "safari", "photos", "books", "notes", "siri", "shortcuts", "wallet", "maps",
        "weather", "stocks", "news", "tv", "podcasts", "messages", "contacts", "calendars", "reminders",
        "controlcenter", "defaultstore", "defaultstoreshm", "defaultstorewal", "quicklook", "screensharing",
        "familysettings", "networkserviceproxy", "locationaccessstored", "homeenergyd", "diskscout",
        "sentry", "segment", "iosupportui",
    ]

    /// Reverse-DNS bundle ID encoded in a folder name, if any.
    public static func bundleID(fromFolderName name: String, area: Area) -> String? {
        var candidate = name
        switch area {
        case .savedState:
            guard name.hasSuffix(".savedState") else { return nil }
            candidate = String(name.dropLast(".savedState".count))
        case .groupContainers:
            if candidate.hasPrefix("group.") {
                candidate = String(candidate.dropFirst("group.".count))
            } else if let range = candidate.range(of: #"^[A-Z0-9]{10}\."#, options: .regularExpression) {
                candidate = String(candidate[range.upperBound...])
            }
        default:
            break
        }
        let pattern = #"^[A-Za-z][A-Za-z0-9-]{0,62}(\.[A-Za-z0-9_-]+){2,}$"#
        return candidate.range(of: pattern, options: .regularExpression) != nil ? candidate : nil
    }

    static func isApple(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("com.apple.") || lower.hasPrefix("group.com.apple.") || lower.hasPrefix("systemgroup.")
            || lower.hasPrefix("apple.") || lower.contains(".com.apple.")
    }

    public func verdict(folderName name: String, area: Area, lastModified: Date?, now: Date = Date()) -> Verdict {
        let notLeftover = { (reason: String) in Verdict(isLeftover: false, reason: reason, bundleID: nil) }
        if name.hasPrefix(".") { return notLeftover("Hidden") }
        if Self.isApple(name) { return notLeftover("Part of macOS") }

        if let id = Self.bundleID(fromFolderName: name, area: area) {
            if let own = ownBundleID, id.lowercased() == own.lowercased() { return notLeftover("DiskScout") }
            if apps.isInstalled(bundleID: id) {
                return Verdict(isLeftover: false, reason: "Belongs to an installed app", bundleID: id)
            }
            var reason = "No installed app has the ID “\(id)”."
            if let sibling = apps.appFromSameDeveloper(as: id) {
                reason += " Careful: \(sibling.name), from the same developer, is installed and may use it."
            }
            return Verdict(isLeftover: true, reason: reason, bundleID: id)
        }

        // Plain names only make sense in Application Support.
        guard area == .applicationSupport else { return notLeftover("Not an app ID") }
        let normalized = InstalledApps.normalize(name)
        if Self.systemFolders.contains(normalized) { return notLeftover("Part of macOS") }
        // Lower-case names ending in "d" are system daemons (homed, akd…).
        if name == name.lowercased(), name.hasSuffix("d"), !name.contains(" "), !name.contains("-") {
            return notLeftover("System service")
        }
        if apps.matches(folderName: name) { return notLeftover("Matches an installed app") }
        guard let lastModified else { return notLeftover("Unknown age") }
        if now.timeIntervalSince(lastModified) < staleAfter { return notLeftover("Used recently") }
        let age = lastModified.formatted(date: .abbreviated, time: .omitted)
        return Verdict(isLeftover: true,
                       reason: "No installed app called “\(name)” was found, and nothing in it has changed since \(age).",
                       bundleID: nil)
    }
}
