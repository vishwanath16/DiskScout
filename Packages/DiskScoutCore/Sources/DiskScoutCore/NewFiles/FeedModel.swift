import Foundation

/// A recently created/added file in the New Files feed.
public struct FeedItem: Sendable, Hashable, Identifiable {
    public let path: String
    /// Bytes allocated on disk (for packages, everything inside).
    public let size: Int64
    /// When the file arrived: "date added" when the file system records it,
    /// otherwise its creation date.
    public let date: Date
    public let category: FileCategory
    public let isPackage: Bool

    public init(path: String, size: Int64, date: Date, category: FileCategory, isPackage: Bool = false) {
        self.path = path
        self.size = size
        self.date = date
        self.category = category
        self.isPackage = isPackage
    }

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    public var url: URL { URL(fileURLWithPath: path, isDirectory: isPackage) }
    public var parentPath: String { (path as NSString).deletingLastPathComponent }
}

/// Where a group of new files came from ("Screenshots", "Downloads", "WhatsApp"…).
public struct FeedSource: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    /// SF Symbol.
    public let symbol: String

    public init(id: String, title: String, symbol: String) {
        self.id = id
        self.title = title
        self.symbol = symbol
    }
}

public enum FeedBucket: Int, CaseIterable, Sendable, Comparable {
    case momentAgo, today, yesterday, thisWeek, older

    public var title: String {
        switch self {
        case .momentAgo: "A moment ago"
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .thisWeek: "This week"
        case .older: "Older"
        }
    }

    public static func < (lhs: FeedBucket, rhs: FeedBucket) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Files from one source within one time bucket, e.g. "7 images from Screenshots".
public struct FeedGroup: Identifiable, Sendable, Hashable {
    public let bucket: FeedBucket
    public let source: FeedSource
    /// Newest first.
    public let items: [FeedItem]

    public var id: String { "\(bucket.rawValue)|\(source.id)" }
    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.size } }
    public var newest: Date { items.first?.date ?? .distantPast }

    /// "7 images from Screenshots", "3 files from Downloads".
    public var title: String {
        "\(items.count.formatted()) \(Self.noun(for: items)) from \(source.title)"
    }

    static func noun(for items: [FeedItem]) -> String {
        let plural = items.count != 1
        let categories = Set(items.map(\.category))
        guard categories.count == 1, let category = categories.first else { return plural ? "files" : "file" }
        switch category {
        case .images: return plural ? "images" : "image"
        case .videos: return plural ? "videos" : "video"
        case .audio: return plural ? "audio files" : "audio file"
        case .documents: return plural ? "documents" : "document"
        case .archives: return plural ? "archives" : "archive"
        case .installers: return plural ? "installers" : "installer"
        case .apps: return plural ? "apps" : "app"
        case .other: return plural ? "files" : "file"
        }
    }
}

public struct FeedSection: Identifiable, Sendable, Hashable {
    public let bucket: FeedBucket
    public let groups: [FeedGroup]
    public var id: Int { bucket.rawValue }
}

public enum FeedGrouping {
    /// Within 15 minutes counts as "a moment ago".
    public static let momentWindow: TimeInterval = 15 * 60

    public static func bucket(for date: Date, now: Date, calendar: Calendar = .current) -> FeedBucket {
        if now.timeIntervalSince(date) < momentWindow { return .momentAgo } // includes small clock skew
        if calendar.isDate(date, inSameDayAs: now) { return .today }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return .yesterday }
        if let weekStart = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)),
           date >= weekStart { return .thisWeek }
        return .older
    }

    /// Groups items by time bucket, then by source. Sections in time order;
    /// groups within a section newest first.
    public static func sections(for items: [FeedItem], rules: FeedRules, now: Date = Date(),
                                calendar: Calendar = .current) -> [FeedSection] {
        var buckets: [FeedBucket: [String: (FeedSource, [FeedItem])]] = [:]
        for item in items {
            let bucket = bucket(for: item.date, now: now, calendar: calendar)
            let source = rules.source(for: item.path)
            buckets[bucket, default: [:]][source.id, default: (source, [])].1.append(item)
        }
        return FeedBucket.allCases.compactMap { bucket in
            guard let bySource = buckets[bucket] else { return nil }
            let groups = bySource.values
                .map { FeedGroup(bucket: bucket, source: $0.0, items: $0.1.sorted { $0.date > $1.date }) }
                .sorted { $0.newest > $1.newest }
            return FeedSection(bucket: bucket, groups: groups)
        }
    }
}
