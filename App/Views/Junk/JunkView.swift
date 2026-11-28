import AppKit
import DiskScoutCore
import SwiftUI

struct JunkView: View {
    @Environment(JunkModel.self) private var junk
    @Environment(AnalysisStore.self) private var analysis
    @Environment(VolumesViewModel.self) private var volumes

    var body: some View {
        @Bindable var junk = junk
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    switch junk.phase {
                    case .idle:
                        ContentUnavailableView {
                            Label("Find Junk & Caches", systemImage: "wand.and.stars")
                        } description: {
                            Text("DiskScout looks for caches, logs, Xcode build data, old installers, unusable simulators and data left behind by removed apps. Nothing is selected or removed until you choose.")
                        } actions: {
                            Button("Scan for Junk") { junk.scan() }.buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity, minHeight: 280)
                    case let .scanning(step):
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("Checking \(step.lowercased())…").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 280)
                    case .done:
                        if junk.categories.isEmpty {
                            ContentUnavailableView("No Junk Found", systemImage: "checkmark.seal")
                                .frame(maxWidth: .infinity, minHeight: 200)
                        }
                        ForEach(junk.categories) { category in
                            JunkCategoryCard(category: category)
                        }
                    }
                    TrashSection()
                }
                .padding(20)
            }
            Divider()
            footer
        }
        .navigationTitle("Junk")
        .background {
            // Each volume's Trash dialogs (confirm / result / empty).
            ForEach(Array(analysis.sessions.values), id: \.id) { session in
                Color.clear.trashSheets(session.trash)
            }
        }
        .alert("Delete \(junk.simulatorsToDelete?.count ?? 0) simulators permanently?",
               isPresented: Binding(get: { junk.simulatorsToDelete != nil }, set: { if !$0 { junk.simulatorsToDelete = nil } })) {
            Button("Cancel", role: .cancel) { junk.simulatorsToDelete = nil }
            Button("Delete", role: .destructive) { junk.deleteSimulators() }
        } message: {
            let bytes = junk.simulatorsToDelete?.reduce(0) { $0 + $1.bytes } ?? 0
            Text("Xcode’s simctl tool deletes them (\(ByteFormat.string(bytes))). They don’t go to the Trash and can’t be restored, but Xcode can create new simulators at any time.")
        }
        .alert("Something Went Wrong", isPresented: Binding(get: { junk.errorMessage != nil }, set: { if !$0 { junk.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(junk.errorMessage ?? "")
        }
        .onAppear { junk.refreshRunningApps() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if junk.phase == .done {
                    Text("\(ByteFormat.string(junk.totalBytes)) of junk found").font(.title2.weight(.semibold)).monospacedDigit()
                } else {
                    Text("Junk & Caches").font(.title2.weight(.semibold))
                }
                Text("Nothing is cleaned automatically. Cleaned items go to the Trash, so you can put them back until it’s emptied.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    TierBadge(tier: .safe); Text("rebuilt automatically").font(.caption).foregroundStyle(.secondary)
                    TierBadge(tier: .review); Text("check before removing").font(.caption).foregroundStyle(.secondary)
                    TierBadge(tier: .advanced); Text("educated guesses").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }
            Spacer()
            if junk.phase == .done {
                Button {
                    junk.scan()
                } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(junk.isScanning)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if junk.selection.isEmpty {
                Text(junk.phase == .done ? "Tick what you want to clean." : " ").foregroundStyle(.secondary)
            } else {
                Text("\(junk.selection.count.formatted()) selected • \(ByteFormat.string(junk.selectedBytes))")
                    .font(.callout.weight(.semibold)).monospacedDigit()
                Button("Deselect All") { junk.selection = [] }.buttonStyle(.link)
                let running = junk.runningAppsInSelection
                if !running.isEmpty {
                    Label("Quit \(running.formatted(.list(type: .and))) first for best results", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
            }
            Spacer()
            if junk.phase == .done {
                Button("Select All Safe Items") { junk.selectSafeItems() }
                    .help("Ticks caches, logs and build data, except those of apps that are open. Review and Advanced items are never selected automatically.")
            }
            if junk.isDeletingSimulators { ProgressView().controlSize(.small) }
            Button(role: .destructive) {
                junk.cleanSelected()
            } label: {
                Label("Clean…", systemImage: "trash")
            }
            .disabled(junk.selection.isEmpty)
            .keyboardShortcut(.delete, modifiers: .command)
            .help("Move the selected items to the Trash (⌘⌫)")
        }
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

private struct TierBadge: View {
    let tier: JunkTier

    var color: Color {
        switch tier {
        case .safe: .green
        case .review: .orange
        case .advanced: .red
        }
    }

    var body: some View {
        Text(tier.title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}

private struct JunkCategoryCard: View {
    @Environment(JunkModel.self) private var junk
    let category: JunkCategory

    private var isExpanded: Bool { junk.expanded.contains(category.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    junk.toggle(category)
                } label: {
                    Image(systemName: checkSymbol).font(.title3)
                        .foregroundStyle(junk.state(of: category) == .none ? Color.secondary : Color.accentColor)
                }
                .buttonStyle(.plain)
                .help("Select or deselect everything in \(category.title)")

                Image(systemName: category.symbol).font(.title3).foregroundStyle(.tint).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(category.title).font(.headline)
                        TierBadge(tier: category.tier)
                    }
                    Text(category.explanation).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(ByteFormat.string(category.totalBytes)).font(.headline).monospacedDigit()
                    Text("\(category.items.count.formatted()) items").font(.caption).foregroundStyle(.secondary)
                }
                Button {
                    if isExpanded { junk.expanded.remove(category.id) } else { junk.expanded.insert(category.id) }
                } label: {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded ? "Hide items" : "Show items")
            }
            .padding(14)

            if isExpanded {
                Divider()
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(category.items) { item in
                        JunkItemRow(item: item)
                        Divider().padding(.leading, 48)
                    }
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }

    private var checkSymbol: String {
        switch junk.state(of: category) {
        case .none: "square"
        case .some: "minus.square.fill"
        case .all: "checkmark.square.fill"
        }
    }
}

private struct JunkItemRow: View {
    @Environment(JunkModel.self) private var junk
    let item: JunkItem

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { junk.selection.contains(item.id) }, set: { _ in junk.toggle(item) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
            icon
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1).truncationMode(.middle)
                if !item.detail.isEmpty {
                    Text(item.detail).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if junk.isRunning(item) {
                Text("Running")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.orange.opacity(0.15), in: Capsule())
                    .foregroundStyle(.orange)
                    .help("This app is open. Quit it before cleaning its data.")
            }
            if let date = item.lastModified {
                Text(date, format: .dateTime.year().month(.abbreviated).day())
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .frame(width: 90, alignment: .trailing)
                    .help("Last changed \(date.formatted(date: .complete, time: .shortened))")
            }
            Text(ByteFormat.string(item.bytes)).monospacedDigit().frame(width: 80, alignment: .trailing)
            if !item.path.isEmpty {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                } label: {
                    Image(systemName: "magnifyingglass.circle").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Reveal in Finder")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .contextMenu {
            if !item.path.isEmpty {
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.path, forType: .string)
                }
            }
        }
    }

    @ViewBuilder
    private var icon: some View {
        if let appPath = item.appPath {
            Image(nsImage: NSWorkspace.shared.icon(forFile: appPath)).resizable().frame(width: 22, height: 22)
        } else if item.simulatorUDID != nil {
            Image(systemName: "iphone").frame(width: 22)
        } else {
            Image(systemName: "folder").foregroundStyle(.secondary).frame(width: 22)
        }
    }
}

/// The Trash on each volume, with its size and an Empty button.
private struct TrashSection: View {
    @Environment(VolumesViewModel.self) private var volumes
    @Environment(AnalysisStore.self) private var analysis
    @State private var sizes: [String: (bytes: Int64, items: Int)] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "trash").font(.title3).foregroundStyle(.tint).frame(width: 26)
                Text("Trash").font(.headline)
                Text("Moving items to the Trash frees space only when the Trash is emptied.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(volumes.visibleVolumes) { volume in
                HStack {
                    VolumeIcon(volume: volume, size: 18)
                    Text(volume.name)
                    Spacer()
                    if let size = sizes[volume.id] {
                        Text(size.items == 0 ? "Empty" : "\(size.items.formatted()) items · \(ByteFormat.string(size.bytes))")
                            .foregroundStyle(.secondary).monospacedDigit()
                    } else {
                        Text("—").foregroundStyle(.tertiary)
                    }
                    Button("Empty…") { analysis.sessions[volume.id]?.trash.showTrash() }
                        .controlSize(.small)
                        .disabled((sizes[volume.id]?.items ?? 0) == 0)
                }
                .padding(.leading, 34)
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        .task(id: volumes.allVolumes) { await measure() }
        .onReceive(NotificationCenter.default.publisher(for: .diskScoutDidTrash)) { _ in Task { await measure() } }
    }

    private func measure() async {
        for volume in volumes.visibleVolumes {
            let folder = TrashService.trashFolder(forVolumeRoot: volume.url.path, isBootVolume: volume.isRoot)
            let size = await TrashService.measure(folder) ?? (0, 0)
            sizes[volume.id] = size
        }
    }
}
