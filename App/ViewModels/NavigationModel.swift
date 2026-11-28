import Foundation
import Observation

enum SidebarItem: Hashable {
    case home
    case newFiles
    case analyzer
    case largeFiles
    case duplicates
    case junk
    case storageMap
    case volume(id: String)

    static let primaryItems: [SidebarItem] = [.home, .newFiles]
    static let toolItems: [SidebarItem] = [.analyzer, .largeFiles, .duplicates, .junk, .storageMap]

    var title: String {
        switch self {
        case .home: "Home"
        case .newFiles: "New Files"
        case .analyzer: "Analyzer"
        case .largeFiles: "Large Files"
        case .duplicates: "Duplicates"
        case .junk: "Junk"
        case .storageMap: "Storage Map"
        case .volume: "Volume"
        }
    }

    var symbolName: String {
        switch self {
        case .home: "house"
        case .newFiles: "clock"
        case .analyzer: "chart.pie"
        case .largeFiles: "arrow.up.doc"
        case .duplicates: "doc.on.doc"
        case .junk: "wand.and.stars"
        case .storageMap: "target"
        case .volume: "internaldrive"
        }
    }

    /// The phase in which each placeholder screen gets built.
    var plannedPhase: Int? {
        switch self {
        case .home, .analyzer, .largeFiles, .volume, .newFiles, .duplicates, .junk, .storageMap: nil
        }
    }
}

@MainActor
@Observable
final class NavigationModel {
    var selection: SidebarItem? = .home {
        didSet {
            if case let .volume(id) = selection { focusedVolumeID = id }
        }
    }

    /// Volume the Analyzer / Large Files tools work on (last one opened).
    var focusedVolumeID: String?

    /// Incremented by ⌘F; search fields watch it and take focus.
    private(set) var findRequests = 0

    /// Volume whose analyzer should start scanning when opened (Home "Analyze").
    @ObservationIgnored private var autoScanVolumeID: String?

    func showVolume(_ id: String, autoScan: Bool = false) {
        if autoScan { autoScanVolumeID = id }
        selection = .volume(id: id)
    }

    func consumeAutoScan(for id: String) -> Bool {
        guard autoScanVolumeID == id else { return false }
        autoScanVolumeID = nil
        return true
    }

    func requestFind() {
        findRequests += 1
    }
}
