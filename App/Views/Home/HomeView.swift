import DiskScoutCore
import SwiftUI

struct HomeView: View {
    @Environment(VolumesViewModel.self) private var volumes
    @Environment(PermissionsViewModel.self) private var permissions
    @Environment(AnalysisStore.self) private var analysis
    @Environment(NavigationModel.self) private var navigation

    private let volumeColumns = [GridItem(.adaptive(minimum: 300, maximum: 520), spacing: 16)]
    private let tileColumns = [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if !permissions.isGranted {
                    AccessBanner()
                }

                section("Storage") {
                    if volumes.visibleVolumes.isEmpty {
                        if volumes.hasLoaded {
                            Text("No volumes found.").foregroundStyle(.secondary)
                        } else {
                            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                        }
                    } else {
                        LazyVGrid(columns: volumeColumns, alignment: .leading, spacing: 16) {
                            ForEach(volumes.visibleVolumes) { volume in
                                VolumeCard(volume: volume)
                            }
                        }
                    }
                }

                section("Categories", subtitle: categoriesSubtitle) {
                    let boot = analysis.bootSession
                    let totals = boot?.categoryTotals ?? [:]
                    LazyVGrid(columns: tileColumns, alignment: .leading, spacing: 12) {
                        ForEach(FileCategory.dashboardTiles) { category in
                            let summary = boot?.tree == nil ? nil : totals[category].map {
                                CategorySummary(count: $0.count, bytes: $0.bytes)
                            } ?? CategorySummary(count: 0, bytes: 0)
                            Button {
                                guard let boot else { return }
                                if boot.tree != nil {
                                    boot.showCategory(category)
                                    navigation.showVolume(boot.id)
                                } else {
                                    navigation.showVolume(boot.id, autoScan: true)
                                }
                            } label: {
                                CategoryTile(category: category, summary: summary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Home")
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await volumes.refresh() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Refresh volumes (⌘R)")
            }
        }
    }

    /// "On Macintosh HD · scanned 2 hours ago", or a hint to scan.
    private var categoriesSubtitle: String? {
        guard let boot = analysis.bootSession else { return nil }
        if boot.isScanning { return "Scanning \(boot.volume.name)…" }
        guard let tree = boot.tree else { return "Analyze \(boot.volume.name) to fill these in." }
        let relative = tree.scannedAt.formatted(.relative(presentation: .named))
        return "On \(boot.volume.name) · scanned \(relative)"
    }

    private func section<Content: View>(_ title: String, subtitle: String? = nil,
                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.title2.weight(.semibold))
                if let subtitle {
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                }
            }
            content()
        }
    }
}

struct AccessBanner: View {
    @Environment(PermissionsViewModel.self) private var permissions

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Limited access").font(.headline)
                Text("Without Full Disk Access, some folders can’t be scanned and sizes will be incomplete.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Grant Access…") { permissions.presentOnboarding() }
        }
        .padding(14)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.orange.opacity(0.35)))
    }
}
