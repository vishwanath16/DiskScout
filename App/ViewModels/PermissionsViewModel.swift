import AppKit
import DiskScoutCore
import Observation

@MainActor
@Observable
final class PermissionsViewModel {
    private(set) var fullDiskAccess: FullDiskAccessStatus = .undetermined
    var isOnboardingPresented = false {
        didSet { isOnboardingPresented ? startPolling() : stopPolling() }
    }
    /// True once the user has been sent to System Settings this session. If
    /// access still reads as denied after that, we offer a relaunch.
    private(set) var didOpenSystemSettings = false

    @ObservationIgnored private let probe = FullDiskAccessProbe()
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var activationObserver: NSObjectProtocol?

    private static let onboardingSeenKey = "hasSeenFullDiskAccessOnboarding"

    init() {
        check()
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
    }

    var isGranted: Bool { fullDiskAccess == .granted }

    /// Onboarding appears automatically on first launch only. Afterwards, missing
    /// access is surfaced by the Home banner and the "Full Disk Access…" menu item.
    func onLaunch() {
        check()
        if !defaults.bool(forKey: Self.onboardingSeenKey) {
            isOnboardingPresented = true
        }
    }

    func presentOnboarding() {
        check()
        isOnboardingPresented = true
    }

    func dismissOnboarding() {
        defaults.set(true, forKey: Self.onboardingSeenKey)
        isOnboardingPresented = false
    }

    func check() {
        let status = probe.check()
        if status != fullDiskAccess { fullDiskAccess = status }
    }

    func openFullDiskAccessSettings() {
        didOpenSystemSettings = true
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
        ]
        for string in candidates {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    /// Some TCC changes only apply to a fresh process.
    func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                self?.check()
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }
}
