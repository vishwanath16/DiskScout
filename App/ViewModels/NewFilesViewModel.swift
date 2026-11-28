import DiskScoutCore
import Foundation
import Observation

/// The New Files feed: a baseline from Spotlight (plus scans for volumes and
/// app folders Spotlight doesn't index), kept current by FSEvents.
@MainActor
@Observable
final class NewFilesViewModel {
    enum Window: Int, CaseIterable, Identifiable {
        case day = 1, week = 7, month = 30, quarter = 90
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .day: "Last 24 Hours"
            case .week: "Last 7 Days"
            case .month: "Last 30 Days"
            case .quarter: "Last 90 Days"
            }
        }
    }

    private enum Key {
        static let window = "newFilesWindowDays"
        static let hidesDeveloper = "newFilesHidesDeveloperFolders"
    }

    var window: Window {
        didSet {
            guard window != oldValue else { return }
            UserDefaults.standard.set(window.rawValue, forKey: Key.window)
            reload()
        }
    }

    var hidesDeveloperFolders: Bool {
        didSet {
            guard hidesDeveloperFolders != oldValue else { return }
            UserDefaults.standard.set(hidesDeveloperFolders, forKey: Key.hidesDeveloper)
            reload()
        }
    }

    private(set) var sections: [FeedSection] = []
    private(set) var itemCount = 0
    private(set) var totalBytes: Int64 = 0
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var isLive = false
    /// Volumes Spotlight doesn't index and that have no scan yet.
    private(set) var volumesNeedingScan: [VolumeInfo] = []
    private(set) var scanningVolumeIDs: Set<String> = []

    @ObservationIgnored private var items: [String: FeedItem] = [:]
    @ObservationIgnored private(set) var rules = FeedRules(homeDirectory: NSHomeDirectory())
    @ObservationIgnored private weak var analysis: AnalysisStore?
    @ObservationIgnored private var volumes: [VolumeInfo] = []
    @ObservationIgnored private var spotlightIndexed: [String: Bool] = [:]
    @ObservationIgnored private var watchers: [FileEventWatcher] = []
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var pendingEvents: [FileEventWatcher.Event] = []
    @ObservationIgnored private var processTask: Task<Void, Never>?
    @ObservationIgnored private var trashObserver: NSObjectProtocol?

    init() {
        let savedWindow = UserDefaults.standard.integer(forKey: Key.window)
        window = Window(rawValue: savedWindow) ?? .week
        hidesDeveloperFolders = UserDefaults.standard.object(forKey: Key.hidesDeveloper) as? Bool ?? true
        trashObserver = NotificationCenter.default.addObserver(forName: .diskScoutDidTrash, object: nil, queue: .main) { [weak self] note in
            let paths = note.userInfo?["paths"] as? [String] ?? []
            Task { @MainActor in self?.remove(paths: paths) }
        }
    }

    var windowStart: Date { Date().addingTimeInterval(-Double(window.rawValue) * 86_400) }

    func group(id: FeedGroup.ID) -> FeedGroup? {
        for section in sections {
            if let group = section.groups.first(where: { $0.id == id }) { return group }
        }
        return nil
    }

    /// Called at launch and whenever the set of mounted volumes changes.
    func start(volumes: [VolumeInfo], analysis: AnalysisStore) {
        self.analysis = analysis
        let changed = Set(volumes.map(\.id)) != Set(self.volumes.map(\.id))
        self.volumes = volumes
        if changed || !hasLoaded { reload() }
    }

    // MARK: Loading

    func reload() {
        guard let analysis else { return }
        loadTask?.cancel()
        isLoading = true
        let volumes = volumes
        let hides = hidesDeveloperFolders
        let since = windowStart

        loadTask = Task { [weak self] in
            guard let self else { return }
            #if DEBUG
            if let home = Self.demoHome {
                await loadDemoFeed(home: home, since: since, hidesDeveloperFolders: hides)
                return
            }
            #endif
            // Which volumes does Spotlight index? (Asked once per volume.)
            for volume in volumes where spotlightIndexed[volume.id] == nil {
                let root = volume.isRoot ? "/" : volume.url.path
                let isNetwork = volume.kind == .network
                spotlightIndexed[volume.id] = isNetwork ? false
                    : await Task.detached { FeedSources.isSpotlightIndexed(volumeRoot: root) }.value
            }
            let others = volumes.filter { !$0.isRoot }
            let rules = FeedRules.current(volumes: others.map { .init(path: $0.url.path, name: $0.name) },
                                          hidesDeveloperFolders: hides)
            let unindexed = volumes.filter { spotlightIndexed[$0.id] != true }
            let unindexedRoots = Set(unindexed.map { $0.isRoot ? "/" : $0.url.path })
            let bootIndexed = !unindexed.contains(where: \.isRoot)

            // 1. Spotlight for indexed locations.
            let scopes = rules.spotlightScopes().filter { scope in
                !unindexedRoots.contains(scope) && (bootIndexed || scope.hasPrefix("/Volumes/"))
            }
            var collected = await Task.detached(priority: .userInitiated) {
                FeedSources.spotlight(since: since, scopes: scopes, rules: rules)
            }.value

            // 2. App media folders Spotlight skips (WhatsApp, Telegram).
            for folder in rules.knownFolders {
                collected += await FeedSources.scanFolder(folder.path, since: since, rules: rules)
            }

            // 3. Volumes Spotlight doesn't index: use their last scan, then replay
            //    file events since that scan.
            var needScan: [VolumeInfo] = []
            var replays: [(path: String, since: UInt64?)] = []
            for volume in unindexed {
                guard let session = analysis.sessions[volume.id] else { continue }
                await session.loadCacheIfNeeded()
                if let tree = session.tree {
                    let edits = session.edits
                    collected += await Task.detached(priority: .userInitiated) {
                        FeedSources.fromTree(tree, edits: edits, since: since, rules: rules)
                    }.value
                    replays.append((volume.isRoot ? "/" : volume.url.path, tree.eventID))
                } else {
                    needScan.append(volume)
                }
            }
            guard !Task.isCancelled else { return }

            self.rules = rules
            items = Dictionary(collected.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
            volumesNeedingScan = needScan
            recompute()
            isLoading = false
            hasLoaded = true

            // Live updates: the home folder, Applications, indexed volumes.
            var live = [rules.homeDirectory, "/Applications", "/Users/Shared"]
            live += others.filter { spotlightIndexed[$0.id] == true }.map(\.url.path)
            startWatchers(live: live, replays: replays)
        }
    }

    #if DEBUG
    /// Screenshot aid (Debug builds only): DISKSCOUT_DEMO_HOME=<folder> builds the feed
    /// from that folder alone, as if it were the home folder, without Spotlight or live
    /// updates, so screenshots don't show the real home folder.
    static var demoHome: String? {
        ProcessInfo.processInfo.environment["DISKSCOUT_DEMO_HOME"].map(PathGuard.canonical)
    }

    private func loadDemoFeed(home: String, since: Date, hidesDeveloperFolders: Bool) async {
        let whatsApp = home + "/Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Message/Media"
        let rules = FeedRules(homeDirectory: home,
                              knownFolders: [.init(path: whatsApp, source: FeedSource(id: "app:whatsapp", title: "WhatsApp", symbol: "message.fill"))],
                              hidesDeveloperFolders: hidesDeveloperFolders)
        var collected = await FeedSources.scanFolder(home, since: since, rules: rules)
        collected += await FeedSources.scanFolder(whatsApp, since: since, rules: rules)
        guard !Task.isCancelled else { return }
        self.rules = rules
        items = Dictionary(collected.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        volumesNeedingScan = []
        recompute()
        isLoading = false
        hasLoaded = true
        startWatchers(live: [home], replays: [])
    }
    #endif

    func scan(_ volume: VolumeInfo) {
        guard let session = analysis?.sessions[volume.id] else { return }
        scanningVolumeIDs.insert(volume.id)
        session.startScan()
        Task { [weak self] in
            while session.isScanning { try? await Task.sleep(for: .seconds(1)) }
            self?.scanningVolumeIDs.remove(volume.id)
            self?.reload()
        }
    }

    // MARK: Live updates

    private func startWatchers(live: [String], replays: [(path: String, since: UInt64?)]) {
        stopWatchers()
        let handler: FileEventWatcher.Handler = { [weak self] events in
            Task { @MainActor in self?.enqueue(events) }
        }
        let paths = live.filter { FileManager.default.fileExists(atPath: $0) }
        let liveWatcher = FileEventWatcher(paths: paths, latency: 0.5, handler: handler)
        if liveWatcher.start() { watchers.append(liveWatcher) }
        for replay in replays {
            let watcher = FileEventWatcher(paths: [replay.path], since: replay.since, latency: 0.5, handler: handler)
            if watcher.start() { watchers.append(watcher) }
        }
        isLive = !watchers.isEmpty
    }

    private func stopWatchers() {
        watchers.forEach { $0.stop() }
        watchers = []
        isLive = false
    }

    private func enqueue(_ events: [FileEventWatcher.Event]) {
        pendingEvents += events
        guard processTask == nil else { return }
        processTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            await self?.processPendingEvents()
        }
    }

    private func processPendingEvents() async {
        let events = pendingEvents
        pendingEvents = []
        processTask = nil
        let rules = rules
        let since = windowStart

        // Cheap string checks first: most events (app data in ~/Library) are dropped here.
        var latest: [String: FileEventWatcher.Event] = [:]
        for event in events where !event.isHistoryDone {
            let resolved = rules.includes(event.path) || event.mustScanSubDirs || items[event.path] != nil
                || (event.isDirectory && event.isRemoved)
            if resolved { latest[event.path] = event }
        }
        guard !latest.isEmpty else { return }

        let snapshot = latest
        let changes = await Task.detached(priority: .utility) { () -> (upserts: [FeedItem], removals: [String], rescans: [String]) in
            var upserts: [FeedItem] = []
            var removals: [String] = []
            var rescans: [String] = []
            for (path, event) in snapshot {
                if event.mustScanSubDirs {
                    rescans.append(path)
                } else if let item = FeedSources.item(atPath: path, since: since, rules: rules) {
                    upserts.append(item)
                } else if !FileManager.default.fileExists(atPath: path) {
                    removals.append(path)
                }
            }
            return (upserts, removals, rescans)
        }.value

        for path in changes.removals { removeItems(at: path) }
        for item in changes.upserts { items[item.path] = item }
        for folder in changes.rescans {
            for item in await FeedSources.scanFolder(folder, since: since, rules: rules) { items[item.path] = item }
        }
        recompute()
    }

    private func removeItems(at path: String) {
        items[path] = nil
        let prefix = path + "/"
        for key in items.keys where key.hasPrefix(prefix) { items[key] = nil }
    }

    private func remove(paths: [String]) {
        guard !paths.isEmpty else { return }
        paths.forEach(removeItems(at:))
        recompute()
    }

    private func recompute() {
        let cutoff = windowStart
        let current = items.values.filter { $0.date >= cutoff }
        sections = FeedGrouping.sections(for: current, rules: rules)
        itemCount = current.count
        totalBytes = current.reduce(0) { $0 + $1.size }
    }
}
