import AppKit
import Foundation
import Observation

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var symbolName: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    var next: AppearanceMode {
        switch self {
        case .system: .light
        case .light: .dark
        case .dark: .system
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// User preferences, persisted in UserDefaults.
@MainActor
@Observable
final class AppSettings {
    private enum Key {
        static let showDiskImages = "showDiskImages"
        static let showNetworkVolumes = "showNetworkVolumes"
        static let appearance = "appearance"
    }

    @ObservationIgnored private let defaults: UserDefaults

    var showDiskImages: Bool {
        didSet { defaults.set(showDiskImages, forKey: Key.showDiskImages) }
    }

    var showNetworkVolumes: Bool {
        didSet { defaults.set(showNetworkVolumes, forKey: Key.showNetworkVolumes) }
    }

    /// Light / Dark / follow the system. Applies to every DiskScout window.
    var appearance: AppearanceMode {
        didSet {
            defaults.set(appearance.rawValue, forKey: Key.appearance)
            applyAppearance()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showDiskImages = defaults.bool(forKey: Key.showDiskImages)
        showNetworkVolumes = defaults.bool(forKey: Key.showNetworkVolumes)
        appearance = defaults.string(forKey: Key.appearance).flatMap(AppearanceMode.init(rawValue:)) ?? .system
    }

    /// Call once the app has launched (NSApp doesn't exist during `init`).
    func applyAppearance() {
        NSApp?.appearance = appearance.nsAppearance
    }

    func cycleAppearance() {
        appearance = appearance.next
    }
}
