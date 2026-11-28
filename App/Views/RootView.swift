import DiskScoutCore
import SwiftUI

struct RootView: View {
    @Environment(NavigationModel.self) private var navigation
    @Environment(VolumesViewModel.self) private var volumes
    @Environment(PermissionsViewModel.self) private var permissions
    @Environment(AnalysisStore.self) private var analysis
    @Environment(NewFilesViewModel.self) private var newFiles
    @Environment(JunkModel.self) private var junk
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var permissions = permissions
        @Bindable var volumes = volumes

        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
        } detail: {
            detail
        }
        .sheet(isPresented: $permissions.isOnboardingPresented) {
            OnboardingView()
        }
        .alert(
            "Eject “\(volumes.pendingEject?.volume.name ?? "")”?",
            isPresented: Binding(
                get: { volumes.pendingEject != nil },
                set: { if !$0 { volumes.pendingEject = nil } }
            ),
            presenting: volumes.pendingEject
        ) { _ in
            Button("Eject All") { volumes.confirmPendingEject() }
            Button("Cancel", role: .cancel) { volumes.pendingEject = nil }
        } message: { pending in
            let names = pending.alsoEjecting.map { "“\($0.name)”" }.formatted(.list(type: .and))
            Text("It’s on the same physical disk as \(names), so \(pending.alsoEjecting.count == 1 ? "that volume" : "those volumes") will be ejected too.")
        }
        .alert(
            "Couldn’t Eject",
            isPresented: Binding(
                get: { volumes.ejectErrorMessage != nil },
                set: { if !$0 { volumes.ejectErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(volumes.ejectErrorMessage ?? "")
        }
        .task {
            settings.applyAppearance()
            await volumes.refresh()
            analysis.update(volumes: volumes.allVolumes)
            newFiles.start(volumes: volumes.allVolumes, analysis: analysis)
            permissions.onLaunch()
            // Home's category tiles come from the boot volume's last scan.
            await analysis.bootSession?.loadCacheIfNeeded()
            #if DEBUG
            applyDebugLaunchOptions()
            #endif
        }
        .onChange(of: volumes.allVolumes) { _, newVolumes in
            analysis.update(volumes: newVolumes)
            newFiles.start(volumes: newVolumes, analysis: analysis)
            Task { await analysis.bootSession?.loadCacheIfNeeded() }
            // If the volume being viewed disappears, go back Home.
            if case let .volume(id) = navigation.selection, !newVolumes.contains(where: { $0.id == id }) {
                navigation.selection = .home
            }
        }
    }

    #if DEBUG
    /// Development aid (Debug builds only), e.g.
    ///   open --env DISKSCOUT_OPEN=boot --env DISKSCOUT_TAB=largeFiles build/DiskScout.app
    /// DISKSCOUT_OPEN: "boot" or a volume name. DISKSCOUT_SCAN=1 scans if there's no cached scan.
    /// DISKSCOUT_SEARCH: text for the list's search field.
    private func applyDebugLaunchOptions() {
        let env = ProcessInfo.processInfo.environment
        guard let target = env["DISKSCOUT_OPEN"] else { return }
        if target == "junk" {
            navigation.selection = .junk
            if env["DISKSCOUT_JUNK_SCAN"] == "1" { junk.scan() }
            if env["DISKSCOUT_JUNK_EXPAND"] == "1" { junk.expanded = [.userCaches, .leftovers] }
            if env["DISKSCOUT_JUNK_SELECT_SAFE"] == "1" {
                Task {
                    while junk.phase != .done { try? await Task.sleep(for: .milliseconds(200)) }
                    junk.selectSafeItems()
                }
            }
            return
        }
        if target == "newFiles" {
            navigation.selection = .newFiles
            return
        }
        if target == "duplicates",
           let boot = env["DISKSCOUT_DUPES_VOLUME"].flatMap({ name in
               volumes.allVolumes.first { $0.name == name }.flatMap { analysis.sessions[$0.id] }
           }) ?? analysis.bootSession {
            let model = boot.duplicates
            navigation.focusedVolumeID = boot.id
            if let scope = env["DISKSCOUT_DUPES_SCOPE"] { model.scopePath = PathGuard.canonical(scope) }
            if let min = env["DISKSCOUT_DUPES_MIN"].flatMap(Int64.init) { model.minimumSize = min }
            navigation.selection = .duplicates
            if env["DISKSCOUT_DUPES_RUN"] == "1" {
                Task {
                    await boot.loadCacheIfNeeded()
                    if boot.tree == nil { boot.startScan() }
                    while boot.isScanning || boot.tree == nil { try? await Task.sleep(for: .milliseconds(200)) }
                    model.run()
                    while model.isRunning { try? await Task.sleep(for: .milliseconds(200)) }
                    if env["DISKSCOUT_DUPES_SELECT"] == "newest" { model.autoSelect(.newest) }
                }
            }
            return
        }
        let volume = target == "boot"
            ? volumes.allVolumes.first(where: \.isRoot)
            : volumes.allVolumes.first { $0.name == target }
        guard let volume, let session = analysis.sessions[volume.id] else { return }
        if let tab = env["DISKSCOUT_TAB"].flatMap(AnalyzerTab.init(rawValue:)) { session.tab = tab }
        if let mapPath = env["DISKSCOUT_MAP_PATH"], let index = session.tree?.index(forPath: mapPath) {
            session.mapFolder = index
        }
        if let search = env["DISKSCOUT_SEARCH"] {
            switch session.tab {
            case .largeFiles: session.largeFiles.searchText = search
            case .recent: session.recentFiles.searchText = search
            default: session.allFiles.searchText = search
            }
        }
        navigation.showVolume(volume.id, autoScan: env["DISKSCOUT_SCAN"] == "1")
    }
    #endif

    @ViewBuilder
    private var detail: some View {
        switch navigation.selection ?? .home {
        case .home:
            HomeView()
        case let .volume(id):
            AnalyzerHost(volumeID: id, requestedTab: nil)
        case .analyzer:
            AnalyzerHost(volumeID: navigation.focusedVolumeID ?? analysis.bootVolumeID, requestedTab: .overview)
        case .largeFiles:
            AnalyzerHost(volumeID: navigation.focusedVolumeID ?? analysis.bootVolumeID, requestedTab: .largeFiles)
        case .newFiles:
            NewFilesView()
        case .duplicates:
            DuplicatesHost(volumeID: navigation.focusedVolumeID ?? analysis.bootVolumeID)
        case .junk:
            JunkView()
        case .storageMap:
            AnalyzerHost(volumeID: navigation.focusedVolumeID ?? analysis.bootVolumeID, requestedTab: .map)
        case let item:
            ComingSoonView(item: item)
        }
    }
}
