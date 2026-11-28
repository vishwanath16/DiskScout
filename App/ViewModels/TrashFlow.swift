import DiskScoutCore
import Foundation
import Observation

extension Notification.Name {
    /// userInfo["paths"]: [String] of items just moved to the Trash.
    static let diskScoutDidTrash = Notification.Name("DiskScoutDidTrash")
}

/// Move-to-Trash and Empty-Trash flow for one volume: confirmation → move →
/// report → (optional) empty that volume's Trash → space freed.
@MainActor
@Observable
final class TrashFlow {
    struct ProtectedItem: Hashable {
        let name: String
        let reason: String
    }

    struct Request: Identifiable {
        let id = UUID()
        let items: [TrashService.Item]
        let indexByPath: [String: Int]
        let protectedItems: [ProtectedItem]
        let warnings: [String]
        var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    }

    struct MoveReport {
        let movedCount: Int
        let movedBytes: Int64
        let failures: [TrashService.Failure]
        let skippedProtected: Int
    }

    struct EmptyReport {
        let removedItems: Int
        let erasedBytes: Int64
        /// Measured change in free space; may lag behind (APFS frees
        /// asynchronously and local snapshots can hold blocks).
        let freedBytes: Int64
        let failures: [TrashService.Failure]
        var spaceHeldBack: Bool { erasedBytes > 50_000_000 && freedBytes < erasedBytes / 2 }
    }

    var request: Request?
    var isSheetPresented = false
    private(set) var moveReport: MoveReport?
    private(set) var emptyReport: EmptyReport?
    private(set) var trashSize: (bytes: Int64, items: Int)?
    private(set) var isMeasuring = false
    private(set) var isWorking = false
    var confirmEmpty = false
    private(set) var errorMessage: String?

    @ObservationIgnored private unowned let analysis: VolumeAnalysis

    init(analysis: VolumeAnalysis) {
        self.analysis = analysis
    }

    var volume: VolumeInfo { analysis.volume }

    var trashFolder: URL {
        TrashService.trashFolder(forVolumeRoot: volume.url.path, isBootVolume: volume.isRoot)
    }

    // MARK: Move to Trash

    func prepare(_ indices: some Collection<Int>) {
        guard let tree = analysis.tree, !indices.isEmpty else { return }
        let pathGuard = analysis.pathGuard
        var items: [TrashService.Item] = []
        var indexByPath: [String: Int] = [:]
        var protectedItems: [ProtectedItem] = []
        var warnings: [String] = []

        for index in indices where !analysis.edits.isRemoved(index, in: tree) {
            let path = tree.path(of: index)
            switch pathGuard.verdict(forPath: path) {
            case let .blocked(reason):
                protectedItems.append(ProtectedItem(name: tree.name(of: index), reason: reason))
                continue
            case let .warning(message):
                if !warnings.contains(message) { warnings.append(message) }
            case .allowed:
                break
            }
            items.append(TrashService.Item(url: tree.url(of: index), bytes: analysis.edits.size(of: index, in: tree)))
            indexByPath[path] = index
        }
        guard !items.isEmpty || !protectedItems.isEmpty else { return }
        request = Request(items: items, indexByPath: indexByPath, protectedItems: protectedItems, warnings: warnings)
    }

    /// Path-based variant (New Files feed). Sizes come from the caller.
    func prepare(paths: [(url: URL, bytes: Int64)]) {
        guard !paths.isEmpty else { return }
        let pathGuard = analysis.pathGuard
        var items: [TrashService.Item] = []
        var protectedItems: [ProtectedItem] = []
        var warnings: [String] = []
        for entry in paths {
            switch pathGuard.verdict(forPath: entry.url.path) {
            case let .blocked(reason):
                protectedItems.append(ProtectedItem(name: entry.url.lastPathComponent, reason: reason))
                continue
            case let .warning(message):
                if !warnings.contains(message) { warnings.append(message) }
            case .allowed:
                break
            }
            items.append(TrashService.Item(url: entry.url, bytes: entry.bytes))
        }
        request = Request(items: items, indexByPath: [:], protectedItems: protectedItems, warnings: warnings)
    }

    func confirmMove() {
        guard let request, !request.items.isEmpty else {
            self.request = nil
            return
        }
        self.request = nil
        isWorking = true
        errorMessage = nil
        let service = TrashService(pathGuard: analysis.pathGuard)
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { service.moveToTrash(request.items) }.value
            let trashedPaths = outcome.trashed.map(\.url.path)
            analysis.applyRemovals(paths: trashedPaths, knownIndices: request.indexByPath)
            NotificationCenter.default.post(name: .diskScoutDidTrash, object: nil, userInfo: ["paths": trashedPaths])
            moveReport = MoveReport(
                movedCount: outcome.trashed.count, movedBytes: outcome.bytesMoved,
                failures: outcome.failed + outcome.blocked, skippedProtected: request.protectedItems.count
            )
            emptyReport = nil
            isWorking = false
            isSheetPresented = true
            await measureTrash()
        }
    }

    // MARK: Trash folder

    /// Opens the Trash sheet without a preceding move (e.g. from the toolbar).
    func showTrash() {
        moveReport = nil
        emptyReport = nil
        errorMessage = nil
        isSheetPresented = true
        Task { await measureTrash() }
    }

    func measureTrash() async {
        isMeasuring = true
        let folder = trashFolder
        trashSize = await TrashService.measure(folder)
        isMeasuring = false
    }

    func emptyTrash() {
        confirmEmpty = false
        isWorking = true
        errorMessage = nil
        let folder = trashFolder
        let service = TrashService(pathGuard: analysis.pathGuard)
        let volumeID = volume.id
        let erased = trashSize?.bytes ?? 0
        Task {
            let before = await Self.strictlyFree(volumeID)
            do {
                let outcome = try await Task.detached(priority: .userInitiated) { try service.emptyTrash(at: folder) }.value
                // APFS releases blocks asynchronously; give it a moment.
                var after = await Self.strictlyFree(volumeID)
                for _ in 0..<6 where after - before < erased * 9 / 10 {
                    try? await Task.sleep(for: .milliseconds(500))
                    after = await Self.strictlyFree(volumeID)
                }
                emptyReport = EmptyReport(
                    removedItems: outcome.removedItems, erasedBytes: erased,
                    freedBytes: max(0, after - before), failures: outcome.failed
                )
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
            await measureTrash()
            analysis.diskChanged()
        }
    }

    private static func strictlyFree(_ volumeID: String) async -> Int64 {
        await Task.detached {
            VolumeService().currentVolumes().first { $0.id == volumeID }?.strictlyFreeBytes ?? 0
        }.value
    }
}
