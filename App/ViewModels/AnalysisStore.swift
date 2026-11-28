import DiskScoutCore
import Foundation
import Observation

enum AnalyzerTab: String, CaseIterable, Identifiable {
    case overview, allFiles, largeFiles, recent, map

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .allFiles: "All Files"
        case .largeFiles: "Large Files"
        case .recent: "Recent"
        case .map: "Map"
        }
    }

    var symbolName: String {
        switch self {
        case .overview: "chart.pie"
        case .allFiles: "folder"
        case .largeFiles: "arrow.up.doc"
        case .recent: "clock"
        case .map: "target"
        }
    }
}

/// One `VolumeAnalysis` per volume, created as volumes appear.
@MainActor
@Observable
final class AnalysisStore {
    private(set) var sessions: [String: VolumeAnalysis] = [:]
    private(set) var volumeRoots: [String] = ["/"]
    private(set) var bootVolumeID: String?

    /// Called after files are trashed or a Trash is emptied, so volume free
    /// space refreshes.
    @ObservationIgnored var onDiskChanged: (() -> Void)?

    var bootSession: VolumeAnalysis? { bootVolumeID.flatMap { sessions[$0] } }

    func update(volumes: [VolumeInfo]) {
        volumeRoots = volumes.map(\.url.path)
        bootVolumeID = volumes.first(where: \.isRoot)?.id
        for volume in volumes {
            if let existing = sessions[volume.id] {
                existing.updateVolume(volume)
            } else {
                sessions[volume.id] = VolumeAnalysis(volume: volume, store: self)
            }
        }
    }

    var pathGuard: PathGuard { PathGuard.current(volumeRoots: volumeRoots) }

    /// The session for the volume containing `path` (longest mount-point match).
    func session(containing path: String) -> VolumeAnalysis? {
        let candidates = sessions.values.filter { session in
            let root = session.volume.isRoot ? "/" : session.volume.url.path
            return PathGuard.isSame(path, orInside: root)
        }
        return candidates.max { lhs, rhs in
            let l = lhs.volume.isRoot ? 1 : lhs.volume.url.path.count
            let r = rhs.volume.isRoot ? 1 : rhs.volume.url.path.count
            return l < r
        }
    }
}

/// Scan state, results and list models for one volume.
@MainActor
@Observable
final class VolumeAnalysis {
    enum Phase: Equatable {
        case idle
        case loadingCache
        case scanning
        case ready
        case failed(String)
    }

    private(set) var volume: VolumeInfo
    private(set) var phase: Phase = .idle
    private(set) var tree: FileTree?
    private(set) var edits = TreeEdits()
    private(set) var progress: ScanProgress.Snapshot?
    var tab: AnalyzerTab = .overview
    /// Folder at the center of the storage map.
    var mapFolder = FileTree.root

    let allFiles: FileListModel
    let largeFiles: FileListModel
    let recentFiles: FileListModel
    let duplicates = DuplicatesModel()
    @ObservationIgnored private(set) var trash: TrashFlow!

    @ObservationIgnored private weak var store: AnalysisStore?
    @ObservationIgnored private let scanStore = ScanStore()
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var didTryCache = false

    init(volume: VolumeInfo, store: AnalysisStore) {
        self.volume = volume
        self.store = store
        allFiles = FileListModel(kind: .allFiles)
        largeFiles = FileListModel(kind: .largeFiles)
        recentFiles = FileListModel(kind: .recentFiles)
        for list in lists { list.analysis = self }
        duplicates.analysis = self
        trash = TrashFlow(analysis: self)
    }

    var id: String { volume.id }
    private var lists: [FileListModel] { [allFiles, largeFiles, recentFiles] }
    var isScanning: Bool { phase == .scanning }
    var pathGuard: PathGuard { store?.pathGuard ?? PathGuard.current() }

    /// Folder the scan starts from: "/" for the boot volume (firmlinks cover
    /// the Data volume), otherwise the mount point.
    var scanRoot: URL { volume.isRoot ? URL(fileURLWithPath: "/") : volume.url }

    var scannedBytes: Int64 {
        guard let tree else { return 0 }
        return edits.size(of: FileTree.root, in: tree)
    }

    /// Used space the scan couldn't attribute: macOS system volumes, local
    /// snapshots, purgeable data, unreadable folders.
    var unscannedBytes: Int64 { max(0, volume.usedBytes - scannedBytes) }

    var categoryTotals: [FileCategory: CategoryTotal] {
        guard let tree else { return [:] }
        return edits.categoryTotals(in: tree)
    }

    func updateVolume(_ volume: VolumeInfo) {
        if volume != self.volume { self.volume = volume }
    }

    // MARK: Loading & scanning

    func loadCacheIfNeeded() async {
        guard !didTryCache, tree == nil, phase == .idle else { return }
        didTryCache = true
        phase = .loadingCache
        let scanStore = scanStore
        let key = volume.id
        let loaded: (FileTree, TreeEdits)? = await Task.detached(priority: .userInitiated) {
            guard let tree = try? scanStore.load(key: key) else { return nil }
            return (tree, scanStore.loadEdits(key: key))
        }.value
        guard phase == .loadingCache else { return } // a scan started meanwhile
        if let loaded {
            install(loaded.0, edits: loaded.1)
        } else {
            phase = .idle
        }
    }

    func startScan() {
        guard !isScanning else { return }
        phase = .scanning
        let liveProgress = ScanProgress()
        progress = liveProgress.snapshot
        let options = ScanOptions(threadCount: volume.kind == .network ? 4 : nil, volumeID: volume.id)
        let root = scanRoot

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.progress = liveProgress.snapshot
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        scanTask = Task { [weak self] in
            do {
                let tree = try await Scanner(options: options).scan(root, progress: liveProgress)
                guard let self else { return }
                self.pollTask?.cancel()
                self.install(tree, edits: TreeEdits())
                let scanStore = self.scanStore
                let key = self.volume.id
                Task.detached(priority: .utility) { try? scanStore.save(tree, key: key) }
            } catch {
                guard let self else { return }
                self.pollTask?.cancel()
                if error is CancellationError {
                    self.phase = self.tree == nil ? .idle : .ready
                } else {
                    self.phase = .failed(error.localizedDescription)
                }
            }
            self?.progress = nil
        }
    }

    func cancelScan() {
        scanTask?.cancel()
    }

    private func install(_ tree: FileTree, edits: TreeEdits) {
        self.tree = tree
        self.edits = edits
        phase = .ready
        allFiles.resetForNewTree()
        largeFiles.resetForNewTree()
        recentFiles.resetForNewTree()
    }

    // MARK: Edits

    /// Marks trashed paths as gone (looking them up in the tree when no index is known).
    func applyRemovals(paths: [String], knownIndices: [String: Int]) {
        guard let tree else { return }
        let indices = paths.compactMap { knownIndices[$0] ?? tree.index(forPath: $0) }
        if indices.isEmpty {
            store?.onDiskChanged?()
        } else {
            applyRemovals(indices)
        }
    }

    /// Marks trashed items as gone and refreshes every list.
    func applyRemovals(_ indices: [Int]) {
        guard let tree, !indices.isEmpty else { return }
        var updated = edits
        for index in indices { updated.remove(index, in: tree) }
        edits = updated
        for list in lists {
            list.selection.subtract(indices)
            list.refresh()
        }
        let scanStore = scanStore
        let key = volume.id
        Task.detached(priority: .utility) { try? scanStore.saveEdits(updated, key: key) }
        store?.onDiskChanged?()
    }

    func diskChanged() {
        store?.onDiskChanged?()
    }

    // MARK: Navigation helpers

    func showCategory(_ category: FileCategory) {
        allFiles.browseFolder = FileTree.root
        allFiles.clearFilters()
        allFiles.filter.categories = [category]
        tab = .allFiles
    }

    func showInMap(_ folder: Int) {
        mapFolder = folder
        tab = .map
    }

    func browse(to folder: Int) {
        allFiles.clearFilters()
        allFiles.browseFolder = folder
        tab = .allFiles
    }
}
