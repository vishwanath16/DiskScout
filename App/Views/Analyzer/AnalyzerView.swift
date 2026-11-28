import DiskScoutCore
import SwiftUI

/// Resolves which volume to analyse and hands its session to `AnalyzerView`.
struct AnalyzerHost: View {
    @Environment(VolumesViewModel.self) private var volumes
    @Environment(AnalysisStore.self) private var analysis
    @Environment(NavigationModel.self) private var navigation
    let volumeID: String?
    /// Tab to switch to when this screen is opened from the sidebar.
    let requestedTab: AnalyzerTab?

    var body: some View {
        if let volumeID, let volume = volumes.volume(id: volumeID), let session = analysis.sessions[volumeID] {
            AnalyzerView(volume: volume, session: session)
                .id(volumeID)
                .task(id: volumeID) {
                    if let requestedTab { session.tab = requestedTab }
                    await session.loadCacheIfNeeded()
                    if navigation.consumeAutoScan(for: volumeID), session.tree == nil, !session.isScanning {
                        session.startScan()
                    }
                }
                .onChange(of: requestedTab) { _, tab in
                    if let tab { session.tab = tab }
                }
        } else {
            ContentUnavailableView("No Volume", systemImage: "externaldrive.badge.questionmark",
                                   description: Text("The volume isn’t available."))
        }
    }
}

struct AnalyzerView: View {
    @Environment(VolumesViewModel.self) private var volumes
    @Environment(NavigationModel.self) private var navigation
    let volume: VolumeInfo
    @Bindable var session: VolumeAnalysis

    var body: some View {
        VStack(spacing: 0) {
            AnalyzerHeader(volume: volume, session: session)
            Divider()
            content
        }
        .navigationTitle(volume.name)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $session.tab) {
                    ForEach(AnalyzerTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(session.tree == nil)
            }
            ToolbarItem {
                Menu {
                    ForEach(volumes.visibleVolumes) { other in
                        Button {
                            navigation.showVolume(other.id)
                        } label: {
                            Label(other.name, systemImage: other.kind.symbolName)
                        }
                    }
                } label: {
                    Label(volume.name, systemImage: volume.kind.symbolName)
                }
                .help("Switch volume")
            }
        }
        .trashSheets(session.trash)
    }

    @ViewBuilder
    private var content: some View {
        if let tree = session.tree {
            VStack(spacing: 0) {
                if session.isScanning, let progress = session.progress {
                    ScanProgressBanner(progress: progress) { session.cancelScan() }
                    Divider()
                }
                switch session.tab {
                case .overview:
                    OverviewView(session: session, tree: tree)
                case .allFiles:
                    AllFilesView(session: session, tree: tree)
                case .largeFiles:
                    LargeFilesView(session: session, tree: tree)
                case .recent:
                    RecentFilesView(session: session, tree: tree)
                case .map:
                    StorageMapView(session: session, tree: tree)
                }
            }
        } else {
            switch session.phase {
            case .loadingCache:
                ProgressView("Loading last scan…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .scanning:
                ScanProgressView(volume: volume, progress: session.progress) { session.cancelScan() }
            case let .failed(message):
                ContentUnavailableView {
                    Label("Scan Failed", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") { session.startScan() }
                }
            case .idle, .ready:
                NotScannedView(volume: volume) { session.startScan() }
            }
        }
    }
}

// MARK: - Header

private struct AnalyzerHeader: View {
    @Environment(PermissionsViewModel.self) private var permissions
    let volume: VolumeInfo
    let session: VolumeAnalysis
    @State private var showSkipped = false

    var body: some View {
        HStack(spacing: 12) {
            VolumeIcon(volume: volume, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(volume.name).font(.headline)
                HStack(spacing: 6) {
                    Text("\(ByteFormat.string(volume.usedBytes)) used of \(ByteFormat.string(volume.totalBytes)) · \(ByteFormat.string(volume.availableBytes)) free")
                    if let tree = session.tree {
                        Text("·")
                        Text("Scanned \(tree.scannedAt, format: .relative(presentation: .named))")
                            .help(tree.scannedAt.formatted(date: .complete, time: .standard))
                        Text("· \(tree.stats.files.formatted()) files")
                        if tree.stats.skippedDirectoryCount > 0 {
                            Button {
                                showSkipped = true
                            } label: {
                                Label("\(tree.stats.skippedDirectoryCount.formatted()) folders skipped", systemImage: "exclamationmark.triangle")
                                    .labelStyle(.titleAndIcon)
                            }
                            .buttonStyle(.link)
                            .popover(isPresented: $showSkipped, arrowEdge: .bottom) {
                                SkippedFoldersView(stats: tree.stats, hasFullDiskAccess: permissions.isGranted)
                            }
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            Spacer()
            if session.tree != nil {
                Button {
                    session.trash.showTrash()
                } label: {
                    Label("Trash", systemImage: "trash")
                }
                .help("Show and empty the Trash on “\(volume.name)”")
                if session.isScanning {
                    Button("Cancel Scan") { session.cancelScan() }
                } else {
                    Button {
                        session.startScan()
                    } label: {
                        Label("Rescan", systemImage: "arrow.clockwise")
                    }
                    .help("Scan “\(volume.name)” again")
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

private struct SkippedFoldersView: View {
    let stats: ScanStats
    let hasFullDiskAccess: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(stats.skippedDirectoryCount.formatted()) folders couldn’t be read").font(.headline)
            Text(hasFullDiskAccess
                 ? "These belong to macOS or other users. Their sizes count toward “System & other”."
                 : "Give DiskScout Full Disk Access to include most of them.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List(stats.skippedDirectories, id: \.self) { item in
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.path).font(.caption).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Text(item.reason).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(height: 240)
            if stats.skippedDirectoryCount > stats.skippedDirectories.count {
                Text("Showing the first \(stats.skippedDirectories.count.formatted()).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 460)
    }
}

// MARK: - Scan states

private struct NotScannedView: View {
    let volume: VolumeInfo
    let start: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Analyze “\(volume.name)”", systemImage: "chart.pie")
        } description: {
            Text("DiskScout reads the names, sizes and dates of everything on this volume to show where the space goes. Nothing is changed.")
        } actions: {
            Button("Start Scan", action: start)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }
}

struct ScanProgressView: View {
    let volume: VolumeInfo
    let progress: ScanProgress.Snapshot?
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            ProgressView()
                .controlSize(.large)
            Text("Scanning “\(volume.name)”…").font(.title3.weight(.semibold))
            if let progress {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    GridRow {
                        Text("Files").foregroundStyle(.secondary)
                        Text(progress.files.formatted()).monospacedDigit()
                    }
                    GridRow {
                        Text("Folders").foregroundStyle(.secondary)
                        Text(progress.directories.formatted()).monospacedDigit()
                    }
                    GridRow {
                        Text("Size found").foregroundStyle(.secondary)
                        Text(ByteFormat.string(progress.bytes)).monospacedDigit()
                    }
                    GridRow {
                        Text("Elapsed").foregroundStyle(.secondary)
                        Text(Duration.seconds(progress.elapsed), format: .time(pattern: .minuteSecond)).monospacedDigit()
                    }
                    if progress.skippedDirectories > 0 {
                        GridRow {
                            Text("Skipped").foregroundStyle(.secondary)
                            Text("\(progress.skippedDirectories.formatted()) folders (no permission)").monospacedDigit()
                        }
                    }
                }
                Text(progress.currentPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 520)
            }
            Button("Cancel", action: cancel)
                .keyboardShortcut(.cancelAction)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Slim progress strip shown above existing results during a rescan.
private struct ScanProgressBanner: View {
    let progress: ScanProgress.Snapshot
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Rescanning… \(progress.files.formatted()) files · \(ByteFormat.string(progress.bytes))")
                .monospacedDigit()
            Text(progress.currentPath)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button("Cancel", action: cancel)
        }
        .font(.caption)
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.08))
    }
}
