import DiskScoutCore
import Foundation
import Observation

/// State behind one file list: what's shown, filters, sort, selection. Queries
/// run off the main actor; results arrive asynchronously.
@MainActor
@Observable
final class FileListModel {
    enum Kind {
        case allFiles, largeFiles, recentFiles
    }

    enum SizePreset: String, CaseIterable, Identifiable {
        case any, under1MB, from1to100MB, from100MBto1GB, over1GB
        var id: String { rawValue }
        var title: String {
            switch self {
            case .any: "Any Size"
            case .under1MB: "Under 1 MB"
            case .from1to100MB: "1 MB – 100 MB"
            case .from100MBto1GB: "100 MB – 1 GB"
            case .over1GB: "Over 1 GB"
            }
        }
        var range: (min: Int64?, max: Int64?) {
            switch self {
            case .any: (nil, nil)
            case .under1MB: (nil, 1_000_000)
            case .from1to100MB: (1_000_000, 100_000_000)
            case .from100MBto1GB: (100_000_000, 1_000_000_000)
            case .over1GB: (1_000_000_000, nil)
            }
        }
    }

    enum DatePreset: String, CaseIterable, Identifiable {
        case any, today, week, month, year, olderThanYear
        var id: String { rawValue }
        var title: String {
            switch self {
            case .any: "Any Date"
            case .today: "Today"
            case .week: "Past 7 Days"
            case .month: "Past 30 Days"
            case .year: "Past Year"
            case .olderThanYear: "Older Than a Year"
            }
        }
        func range(now: Date = Date()) -> (since: Date?, until: Date?) {
            let calendar = Calendar.current
            switch self {
            case .any: return (nil, nil)
            case .today: return (calendar.startOfDay(for: now), nil)
            case .week: return (now.addingTimeInterval(-7 * 86_400), nil)
            case .month: return (now.addingTimeInterval(-30 * 86_400), nil)
            case .year: return (now.addingTimeInterval(-365 * 86_400), nil)
            case .olderThanYear: return (nil, now.addingTimeInterval(-365 * 86_400))
            }
        }
    }

    enum RecentWindow: String, CaseIterable, Identifiable {
        case day, week, month, quarter, year
        var id: String { rawValue }
        var title: String {
            switch self {
            case .day: "Last 24 Hours"
            case .week: "Last 7 Days"
            case .month: "Last 30 Days"
            case .quarter: "Last 90 Days"
            case .year: "Last Year"
            }
        }
        var seconds: TimeInterval {
            switch self {
            case .day: 86_400
            case .week: 7 * 86_400
            case .month: 30 * 86_400
            case .quarter: 90 * 86_400
            case .year: 365 * 86_400
            }
        }
    }

    static let thresholdKey = "largeFileThresholdBytes"
    static let thresholdPresets: [Int64] = [10_000_000, 50_000_000, 100_000_000, 250_000_000, 500_000_000, 1_000_000_000, 5_000_000_000]

    let kind: Kind
    @ObservationIgnored weak var analysis: VolumeAnalysis?

    var browseFolder = FileTree.root { didSet { if browseFolder != oldValue { selection = []; refresh() } } }
    var filter = FileFilter() { didSet { if filter != oldValue { refresh() } } }
    var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            pendingSearch = searchText
            refresh(debounce: true)
        }
    }
    var sizePreset = SizePreset.any {
        didSet {
            filter.minSize = sizePreset.range.min
            filter.maxSize = sizePreset.range.max
        }
    }
    var datePreset = DatePreset.any {
        didSet {
            let range = datePreset.range()
            filter.since = range.since
            filter.until = range.until
        }
    }
    var dateField = DateField.created { didSet { filter.dateField = dateField } }
    var sortKey: SortKey { didSet { if sortKey != oldValue { refresh() } } }
    var ascending: Bool { didSet { if ascending != oldValue { refresh() } } }
    var largeThreshold: Int64 {
        didSet {
            guard largeThreshold != oldValue else { return }
            UserDefaults.standard.set(largeThreshold, forKey: Self.thresholdKey)
            refresh()
        }
    }
    var recentWindow = RecentWindow.month { didSet { if recentWindow != oldValue { refresh() } } }

    private(set) var result = QueryResult()
    private(set) var rows: [FileRow] = []
    private(set) var isLoading = false
    var selection: Set<Int> = []

    @ObservationIgnored private var queryTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pendingSearch = ""

    init(kind: Kind) {
        self.kind = kind
        switch kind {
        case .allFiles, .largeFiles:
            sortKey = .size
            ascending = false
        case .recentFiles:
            sortKey = .created
            ascending = false
        }
        let saved = Int64(UserDefaults.standard.integer(forKey: Self.thresholdKey))
        largeThreshold = saved > 0 ? saved : 100_000_000
    }

    /// Flat list (files from all subfolders) rather than one folder's contents.
    var isFlat: Bool {
        kind != .allFiles || filter.isActive || !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var hasActiveFilters: Bool {
        !filter.categories.isEmpty || sizePreset != .any || datePreset != .any || !searchText.isEmpty
    }

    func clearFilters() {
        searchText = ""
        pendingSearch = ""
        sizePreset = .any
        datePreset = .any
        var cleared = FileFilter()
        cleared.dateField = dateField
        filter = cleared
    }

    func resetForNewTree() {
        selection = []
        if let tree = analysis?.tree, browseFolder >= tree.count { browseFolder = FileTree.root }
        if browseFolder != FileTree.root, analysis?.tree.map({ $0[browseFolder].kind != .directory }) ?? true {
            browseFolder = FileTree.root
        }
        refresh()
    }

    func makeQuery() -> FileQuery {
        var filter = filter
        filter.nameContains = pendingSearch
        let source: FileQuery.Source
        switch kind {
        case .allFiles:
            source = filter.isActive ? .subtree(of: browseFolder) : .children(of: browseFolder)
        case .largeFiles:
            filter.minSize = max(filter.minSize ?? 0, largeThreshold)
            source = .subtree(of: FileTree.root)
        case .recentFiles:
            filter.dateField = .created
            filter.since = Date().addingTimeInterval(-recentWindow.seconds)
            filter.until = nil
            source = .subtree(of: FileTree.root)
        }
        return FileQuery(source: source, filter: filter, sort: sortKey, ascending: ascending)
    }

    func refresh(debounce: Bool = false) {
        queryTask?.cancel()
        generation += 1
        guard let analysis, let tree = analysis.tree else {
            result = QueryResult()
            rows = []
            isLoading = false
            return
        }
        let edits = analysis.edits
        let query = makeQuery()
        let current = generation
        isLoading = true
        queryTask = Task { [weak self] in
            if debounce {
                try? await Task.sleep(for: .milliseconds(180))
                if Task.isCancelled { return }
            }
            let result = await Task.detached(priority: .userInitiated) { query.run(on: tree, edits: edits) }.value
            guard let self, current == self.generation else { return }
            self.result = result
            self.rows = result.indices.map(FileRow.init)
            self.isLoading = false
            if !self.selection.isEmpty { self.selection.formIntersection(result.indices) }
        }
    }

    func selectedBytes(tree: FileTree, edits: TreeEdits) -> Int64 {
        selection.reduce(0) { $0 + edits.size(of: $1, in: tree) }
    }
}

struct FileRow: Identifiable, Hashable {
    let id: Int
}
