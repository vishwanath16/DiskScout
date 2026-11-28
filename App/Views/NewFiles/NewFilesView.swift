import DiskScoutCore
import SwiftUI

struct NewFilesView: View {
    @Environment(NewFilesViewModel.self) private var feed
    @State private var path: [FeedGroup.ID] = []

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationDestination(for: FeedGroup.ID.self) { id in
                    FeedGroupDetailView(groupID: id)
                }
        }
        .navigationTitle("New Files")
        #if DEBUG
        // DISKSCOUT_FEED_GROUP=1 opens the first group once the feed has loaded.
        .onChange(of: feed.hasLoaded) { _, loaded in
            if loaded, ProcessInfo.processInfo.environment["DISKSCOUT_FEED_GROUP"] == "1",
               let first = feed.sections.first?.groups.first {
                path = [first.id]
            }
        }
        #endif
    }

    @ViewBuilder
    private var content: some View {
        @Bindable var feed = feed
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(feed: feed)

                ForEach(feed.volumesNeedingScan) { volume in
                    UnindexedVolumeCard(volume: volume, isScanning: feed.scanningVolumeIDs.contains(volume.id)) {
                        feed.scan(volume)
                    }
                }

                if feed.sections.isEmpty {
                    if feed.hasLoaded {
                        ContentUnavailableView("No New Files", systemImage: "clock",
                                               description: Text("Nothing new in the \(feed.window.title.lowercased())."))
                            .frame(maxWidth: .infinity, minHeight: 300)
                    } else {
                        ProgressView("Looking for new files…").frame(maxWidth: .infinity, minHeight: 300)
                    }
                }

                ForEach(feed.sections) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.bucket.title).font(.title3.weight(.semibold))
                        ForEach(section.groups) { group in
                            NavigationLink(value: group.id) {
                                FeedGroupCard(group: group)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func header(feed: NewFilesViewModel) -> some View {
        @Bindable var feed = feed
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(feed.itemCount.formatted()) new files · \(ByteFormat.string(feed.totalBytes))")
                    .font(.headline)
                    .monospacedDigit()
                HStack(spacing: 6) {
                    if feed.isLive {
                        Circle().fill(.green).frame(width: 7, height: 7)
                        Text("Updating live")
                    } else {
                        Text("Not watching for changes")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Picker("Period", selection: $feed.window) {
                ForEach(NewFilesViewModel.Window.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            Toggle("Hide developer folders", isOn: $feed.hidesDeveloperFolders)
                .toggleStyle(.checkbox)
                .help("Hide files inside node_modules, __pycache__, DerivedData, virtualenvs and similar folders.")
            if feed.isLoading {
                ProgressView().controlSize(.small)
            } else {
                Button {
                    feed.reload()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .controlSize(.small)
    }
}

private struct FeedGroupCard: View {
    let group: FeedGroup

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: group.source.symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 38, height: 38)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(group.title).font(.headline)
                Text("\(ByteFormat.string(group.totalBytes)) · \(timeLabel)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 12)

            HStack(spacing: 6) {
                ForEach(group.items.prefix(5)) { item in
                    ThumbnailView(url: item.url, side: 44)
                }
                if group.items.count > 5 {
                    Text("+\(group.items.count - 5)")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .cardBackground()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var timeLabel: String {
        switch group.bucket {
        case .momentAgo: group.newest.formatted(.relative(presentation: .named))
        case .today, .yesterday: group.newest.formatted(date: .omitted, time: .shortened)
        case .thisWeek: group.newest.formatted(.dateTime.weekday(.wide).hour().minute())
        case .older: group.newest.formatted(date: .abbreviated, time: .omitted)
        }
    }
}

private struct UnindexedVolumeCard: View {
    let volume: VolumeInfo
    let isScanning: Bool
    let scan: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass.circle").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("“\(volume.name)” isn’t indexed by Spotlight").font(.headline)
                Text("Scan it once to include its new files. After that, changes are picked up automatically.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if isScanning {
                ProgressView().controlSize(.small)
                Text("Scanning…").foregroundStyle(.secondary)
            } else {
                Button("Scan “\(volume.name)”", action: scan)
            }
        }
        .padding(14)
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
