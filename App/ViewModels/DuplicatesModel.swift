import DiskScoutCore
import Foundation
import Observation

/// Duplicate finder state for one volume. Uses the volume's scan to find
/// same-size candidates, then compares contents.
@MainActor
@Observable
final class DuplicatesModel {
    enum Phase: Equatable {
        case idle
        case running
        case done
        case failed(String)
    }

    struct Summary: Equatable {
        let candidates: Int
        let unreadable: Int
        let duration: TimeInterval
        let finishedAt: Date
    }

    private enum Key {
        static let minimumSize = "duplicatesMinimumSize"
        static let includeLibrary = "duplicatesIncludeLibrary"
        static let includeDeveloper = "duplicatesIncludeDeveloper"
    }

    static let sizePresets: [Int64] = [100_000, 1_000_000, 10_000_000, 100_000_000]

    var minimumSize: Int64 { didSet { UserDefaults.standard.set(minimumSize, forKey: Key.minimumSize) } }
    var includeLibrary: Bool { didSet { UserDefaults.standard.set(includeLibrary, forKey: Key.includeLibrary) } }
    var includeDeveloper: Bool { didSet { UserDefaults.standard.set(includeDeveloper, forKey: Key.includeDeveloper) } }
    /// Folder to search; nil = the whole volume.
    var scopePath: String?

    private(set) var phase: Phase = .idle
    private(set) var progress: DuplicateProgress.Snapshot?
    private(set) var groups: [DuplicateGroup] = []
    private(set) var summary: Summary?
    /// Files marked for the Trash.
    var selection: Set<String> = []
    /// Row highlighted in the list (Quick Look target).
    var focused: String?

    @ObservationIgnored weak var analysis: VolumeAnalysis?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var trashObserver: NSObjectProtocol?

    init() {
        let defaults = UserDefaults.standard
        let savedSize = Int64(defaults.integer(forKey: Key.minimumSize))
        minimumSize = savedSize > 0 ? savedSize : 1_000_000
        includeLibrary = defaults.bool(forKey: Key.includeLibrary)
        includeDeveloper = defaults.bool(forKey: Key.includeDeveloper)
        trashObserver = NotificationCenter.default.addObserver(forName: .diskScoutDidTrash, object: nil, queue: .main) { [weak self] note in
            let paths = note.userInfo?["paths"] as? [String] ?? []
            Task { @MainActor in self?.handleTrashed(paths) }
        }
    }

    var isRunning: Bool { phase == .running }
    var wastedBytes: Int64 { groups.reduce(0) { $0 + $1.wastedBytes } }
    var extraCopies: Int { groups.reduce(0) { $0 + $1.files.count - 1 } }

    /// Space the current selection frees (clone-aware).
    var selectedBytes: Int64 {
        guard !selection.isEmpty else { return 0 }
        return groups.reduce(0) { total, group in
            let chosen = Set(group.files.map(\.path)).intersection(selection)
            return chosen.isEmpty ? total : total + group.freedBytes(removing: chosen)
        }
    }

    // MARK: Running

    func run() {
        guard let analysis, let tree = analysis.tree, !isRunning else { return }
        let edits = analysis.edits
        let scope = scopePath.flatMap { tree.index(forPath: $0) } ?? FileTree.root
        let options = DuplicateOptions(minimumSize: minimumSize, includeLibraryFolders: includeLibrary,
                                       includeHiddenAndDeveloperFolders: includeDeveloper)
        phase = .running
        groups = []
        selection = []
        focused = nil
        let liveProgress = DuplicateProgress()
        progress = liveProgress.snapshot

        task = Task { [weak self] in
            let poll = Task { [weak self] in
                while !Task.isCancelled {
                    self?.progress = liveProgress.snapshot
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
            defer { poll.cancel() }
            do {
                let candidates = await Task.detached(priority: .userInitiated) {
                    DuplicateFinder.candidates(in: tree, edits: edits, under: scope, options: options)
                }.value
                try Task.checkCancellation()
                let report = try await DuplicateFinder().findDuplicates(in: candidates, progress: liveProgress)
                guard let self else { return }
                groups = report.groups
                summary = Summary(candidates: report.candidatesConsidered, unreadable: report.unreadableFiles,
                                  duration: report.duration, finishedAt: Date())
                phase = .done
            } catch is CancellationError {
                self?.phase = .idle
            } catch {
                self?.phase = .failed(error.localizedDescription)
            }
            self?.progress = nil
        }
    }

    func cancel() {
        task?.cancel()
    }

    // MARK: Selection

    func autoSelect(_ strategy: KeepStrategy) {
        let pathGuard = analysis?.pathGuard ?? PathGuard.current()
        selection = DuplicateSelection.filesToRemove(in: groups, keeping: strategy) {
            pathGuard.verdict(forPath: $0).isBlocked
        }
    }

    /// Whether a row's checkbox can be ticked (never every copy in a group).
    func canSelect(_ file: DuplicateFile, in group: DuplicateGroup) -> Bool {
        selection.contains(file.path) || DuplicateSelection.canSelect(file.path, in: group, selection: selection)
    }

    func setSelected(_ selected: Bool, file: DuplicateFile, in group: DuplicateGroup) {
        if selected {
            guard canSelect(file, in: group) else { return }
            selection.insert(file.path)
        } else {
            selection.remove(file.path)
        }
    }

    func trashSelection() {
        guard let analysis, !selection.isEmpty else { return }
        let files = groups.flatMap(\.files).filter { selection.contains($0.path) }
        analysis.trash.prepare(paths: files.map { ($0.url, $0.allocatedSize) })
    }

    private func handleTrashed(_ paths: [String]) {
        let gone = Set(paths)
        guard !gone.isEmpty, !groups.isEmpty else { return }
        groups = groups.compactMap { group in
            var updated = group
            updated.files.removeAll { gone.contains($0.path) }
            return updated.files.count > 1 ? updated : nil
        }
        selection.subtract(gone)
        if let focused, gone.contains(focused) { self.focused = nil }
    }
}
