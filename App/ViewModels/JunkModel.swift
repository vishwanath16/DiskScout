import AppKit
import DiskScoutCore
import Foundation
import Observation

/// Junk & cache cleaner. Scans on request, never selects or cleans anything
/// by itself. Cleaning goes through the boot volume's Trash flow (confirmation,
/// protection, report); simulators are deleted with simctl after a separate
/// confirmation.
@MainActor
@Observable
final class JunkModel {
    enum Phase: Equatable {
        case idle
        case scanning(String)
        case done
    }

    private(set) var phase: Phase = .idle
    private(set) var categories: [JunkCategory] = []
    private(set) var scannedAt: Date?
    var selection: Set<String> = []
    var expanded: Set<JunkCategoryID> = []
    private(set) var runningBundleIDs: Set<String> = []
    /// Simulators awaiting the "delete permanently" confirmation.
    var simulatorsToDelete: [JunkItem]?
    private(set) var isDeletingSimulators = false
    var errorMessage: String?

    @ObservationIgnored weak var analysis: AnalysisStore?
    @ObservationIgnored private var trashObserver: NSObjectProtocol?
    private static let rememberedAppsKey = "junkRememberedExternalApps"

    init() {
        trashObserver = NotificationCenter.default.addObserver(forName: .diskScoutDidTrash, object: nil, queue: .main) { [weak self] note in
            let paths = note.userInfo?["paths"] as? [String] ?? []
            Task { @MainActor in self?.handleTrashed(paths) }
        }
    }

    var isScanning: Bool { if case .scanning = phase { true } else { false } }
    var totalBytes: Int64 { categories.reduce(0) { $0 + $1.totalBytes } }

    var selectedItems: [JunkItem] {
        categories.flatMap(\.items).filter { selection.contains($0.id) }
    }

    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.bytes } }

    /// Running apps among the selection (cleaning their data while they run can misbehave).
    var runningAppsInSelection: [String] {
        let names = selectedItems.filter(isRunning).map(\.title)
        return Array(Set(names)).sorted()
    }

    /// Whether the item's app is open. macOS's own processes (com.apple.*) are
    /// always running and handle cache removal, so they're never flagged.
    func isRunning(_ item: JunkItem) -> Bool {
        guard let id = item.bundleID?.lowercased(), !id.hasPrefix("com.apple.") else { return false }
        return runningBundleIDs.contains(id)
    }

    // MARK: Scanning

    func scan() {
        guard !isScanning else { return }
        phase = .scanning("Looking for apps")
        refreshRunningApps()
        let remembered = Self.loadRememberedApps()
        let progress: JunkScanner.Progress = { [weak self] step in
            Task { @MainActor in
                if self?.isScanning == true { self?.phase = .scanning(step) }
            }
        }
        Task { [weak self] in
            let apps = await Task.detached { InstalledApps.discover(remembered: remembered) }.value
            Self.saveRememberedApps(apps.externalApps, merging: remembered)
            var scanner = JunkScanner(apps: apps)
            #if DEBUG
            // Screenshot aid (Debug builds only): scan a demo home folder instead of the real one.
            if let home = NewFilesViewModel.demoHome {
                scanner = JunkScanner(home: home, apps: apps)
                scanner.simulatorProvider = { [] }
            }
            #endif
            let found = await scanner.scan(progress: progress)
            guard let self else { return }
            categories = found
            selection.formIntersection(Set(found.flatMap(\.items).map(\.id)))
            scannedAt = Date()
            phase = .done
        }
    }

    func refreshRunningApps() {
        runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
    }

    // MARK: Selection

    enum CheckState { case none, some, all }

    func state(of category: JunkCategory) -> CheckState {
        let chosen = category.items.filter { selection.contains($0.id) }.count
        return chosen == 0 ? .none : (chosen == category.items.count ? .all : .some)
    }

    func toggle(_ category: JunkCategory) {
        let ids = category.items.map(\.id)
        if state(of: category) == .all {
            selection.subtract(ids)
        } else {
            selection.formUnion(ids)
        }
    }

    func toggle(_ item: JunkItem) {
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    /// Ticks every item in the "Safe" tier, except data of apps that are open
    /// right now. Never touches Review/Advanced.
    func selectSafeItems() {
        refreshRunningApps()
        for category in categories where category.tier == .safe {
            selection.formUnion(category.items.filter { !isRunning($0) }.map(\.id))
        }
    }

    // MARK: Cleaning

    func cleanSelected() {
        let chosen = selectedItems
        let simulators = chosen.filter { $0.simulatorUDID != nil }
        let files = chosen.filter { $0.simulatorUDID == nil }
        if !files.isEmpty, let boot = analysis?.bootSession {
            boot.trash.prepare(paths: files.map { (URL(fileURLWithPath: $0.path), $0.bytes) })
        }
        if !simulators.isEmpty {
            simulatorsToDelete = simulators
        }
    }

    func deleteSimulators() {
        guard let items = simulatorsToDelete else { return }
        simulatorsToDelete = nil
        isDeletingSimulators = true
        let udids = items.compactMap(\.simulatorUDID)
        Task {
            do {
                try await Task.detached { try Simulators.delete(udids: udids) }.value
                remove(ids: Set(items.map(\.id)))
            } catch {
                errorMessage = "Couldn’t delete simulators: \(error.localizedDescription)"
            }
            isDeletingSimulators = false
            analysis?.onDiskChanged?()
        }
    }

    private func handleTrashed(_ paths: [String]) {
        let gone = Set(paths)
        let ids = categories.flatMap(\.items).filter { gone.contains($0.path) }.map(\.id)
        remove(ids: Set(ids))
    }

    private func remove(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        categories = categories.compactMap { category in
            var updated = category
            updated.items.removeAll { ids.contains($0.id) }
            return updated.items.isEmpty ? nil : updated
        }
        selection.subtract(ids)
    }

    // MARK: Remembered apps (for drives that are ejected)

    private static func loadRememberedApps() -> [InstalledApp] {
        guard let data = UserDefaults.standard.data(forKey: rememberedAppsKey),
              let apps = try? JSONDecoder().decode([InstalledApp].self, from: data) else { return [] }
        return apps
    }

    private static func saveRememberedApps(_ current: [InstalledApp], merging old: [InstalledApp]) {
        var byPath = Dictionary(old.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        // Drop old entries for drives that are mounted now (the live search covers them).
        for app in old {
            let parts = app.path.split(separator: "/")
            if parts.count >= 2, FileManager.default.fileExists(atPath: "/Volumes/\(parts[1])") {
                byPath[app.path] = nil
            }
        }
        for app in current { byPath[app.path] = app }
        if let data = try? JSONEncoder().encode(Array(byPath.values)) {
            UserDefaults.standard.set(data, forKey: rememberedAppsKey)
        }
    }
}
