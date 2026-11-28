import AppKit
import DiskScoutCore
import Observation

/// Mounted volumes, kept live via NSWorkspace mount notifications plus a slow
/// poll (free space changes without any notification).
@MainActor
@Observable
final class VolumesViewModel {
    struct EjectConfirmation: Identifiable {
        let volume: VolumeInfo
        let alsoEjecting: [VolumeInfo]
        var id: String { volume.id }
    }

    private(set) var allVolumes: [VolumeInfo] = []
    private(set) var hasLoaded = false
    private(set) var ejectingIDs: Set<String> = []
    var pendingEject: EjectConfirmation?
    var ejectErrorMessage: String?

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let service = VolumeService()
    @ObservationIgnored private var refreshGeneration = 0
    @ObservationIgnored private var appliedGeneration = 0
    // Lives for the whole app session, so observers are never removed.
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    static let pollInterval: Duration = .seconds(20)

    init(settings: AppSettings) {
        self.settings = settings
        startObserving()
    }

    var visibleVolumes: [VolumeInfo] {
        VolumeFilter.visible(
            allVolumes,
            showDiskImages: settings.showDiskImages,
            showNetworkVolumes: settings.showNetworkVolumes
        )
    }

    func volume(id: String) -> VolumeInfo? {
        allVolumes.first { $0.id == id }
    }

    func refresh() async {
        refreshGeneration += 1
        let generation = refreshGeneration
        let service = service
        let volumes = await Task.detached(priority: .userInitiated) {
            service.currentVolumes()
        }.value
        // An older result may arrive after a newer one; only skip it if a newer
        // one has already been applied. Never return without data on first load.
        guard generation >= appliedGeneration || !hasLoaded else { return }
        appliedGeneration = generation
        if volumes != allVolumes { allVolumes = volumes }
        hasLoaded = true
    }

    // MARK: Eject

    func requestEject(_ volume: VolumeInfo) {
        let siblings = VolumeFilter.siblings(of: volume, in: allVolumes)
        if siblings.isEmpty {
            Task { await eject(volume) }
        } else {
            pendingEject = EjectConfirmation(volume: volume, alsoEjecting: siblings)
        }
    }

    func confirmPendingEject() {
        guard let pending = pendingEject else { return }
        pendingEject = nil
        Task { await eject(pending.volume) }
    }

    private func eject(_ volume: VolumeInfo) async {
        let affected = [volume] + VolumeFilter.siblings(of: volume, in: allVolumes)
        ejectingIDs.formUnion(affected.map(\.id))
        defer { ejectingIDs.subtract(affected.map(\.id)) }
        do {
            try await service.eject(volume)
        } catch let failure as EjectFailure {
            ejectErrorMessage = Self.describe(failure)
        } catch {
            ejectErrorMessage = error.localizedDescription
        }
        await refresh()
    }

    private static func describe(_ failure: EjectFailure) -> String {
        if let pid = failure.blockingProcessID,
           let app = NSRunningApplication(processIdentifier: pid),
           let name = app.localizedName {
            return "“\(failure.volumeName)” couldn’t be ejected because “\(name)” is using it. Quit \(name) and try again."
        }
        return "“\(failure.volumeName)” couldn’t be ejected. \(failure.message)"
    }

    // MARK: Observation

    private func startObserving() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didMountNotification,
            NSWorkspace.didUnmountNotification,
            NSWorkspace.didRenameVolumeNotification,
        ]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.refresh() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        })

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                guard let self else { return }
                if NSApp.isActive { await self.refresh() }
            }
        }
    }
}
