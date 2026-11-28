import AppKit
import DiskScoutCore
import QuickLook
import SwiftUI

/// All files in one feed group, with the usual list actions.
struct FeedGroupDetailView: View {
    @Environment(NewFilesViewModel.self) private var feed
    @Environment(AnalysisStore.self) private var analysis
    let groupID: FeedGroup.ID

    var body: some View {
        if let group = feed.group(id: groupID) {
            if let session = analysis.session(containing: group.items.first?.path ?? "/") {
                FeedGroupContent(group: group, session: session)
            } else {
                Text("The volume isn’t available.").foregroundStyle(.secondary)
            }
        } else {
            ContentUnavailableView("Nothing Here Now", systemImage: "tray",
                                   description: Text("These files were moved or deleted."))
        }
    }
}

private struct FeedGroupContent: View {
    let group: FeedGroup
    let session: VolumeAnalysis

    @State private var selection: Set<FeedItem.ID> = []
    @State private var sortOrder = [KeyPathComparator(\FeedItem.date, order: .reverse)]
    @State private var previewURL: URL?

    private var items: [FeedItem] { group.items.sorted(using: sortOrder) }
    private var selectedItems: [FeedItem] { group.items.filter { selection.contains($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            table
            Divider()
            footer
        }
        .navigationTitle(group.source.title)
        .trashSheets(session.trash)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: group.source.symbol)
                .font(.title2)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title).font(.headline)
                Text("\(group.bucket.title) · \(ByteFormat.string(group.totalBytes))")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            if let folder = commonFolder {
                Button {
                    NSWorkspace.shared.open(URL(fileURLWithPath: folder, isDirectory: true))
                } label: {
                    Label("Open Folder", systemImage: "folder")
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var table: some View {
        Table(items, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { item in
                HStack(spacing: 8) {
                    ThumbnailView(url: item.url, side: 22, cornerRadius: 3)
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    if session.pathGuard.verdict(forPath: item.path).isBlocked {
                        Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .width(min: 220, ideal: 360)
            TableColumn("Size", value: \.size) { item in
                Text(ByteFormat.string(item.size)).monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 80, ideal: 100, max: 140)
            TableColumn("Kind", value: \.kindTitle) { item in
                Text(item.kindTitle).foregroundStyle(.secondary)
            }
            .width(min: 70, ideal: 100, max: 150)
            TableColumn("Added", value: \.date) { item in
                Text(item.date.formatted(date: .abbreviated, time: .shortened))
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            .width(min: 120, ideal: 160, max: 200)
            TableColumn("Location", value: \.parentPath) { item in
                Text(item.parentPath.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    .help(item.parentPath)
            }
            .width(min: 120, ideal: 240)
        }
        .contextMenu(forSelectionType: FeedItem.ID.self) { ids in
            let chosen = group.items.filter { ids.contains($0.id) }
            if !chosen.isEmpty {
                Button("Quick Look") { selection = ids; previewURL = chosen.first?.url }
                Button("Open") { chosen.forEach { NSWorkspace.shared.open($0.url) } }
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting(chosen.map(\.url)) }
                Button(chosen.count == 1 ? "Copy Path" : "Copy Paths") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(chosen.map(\.path).joined(separator: "\n"), forType: .string)
                }
                Divider()
                Button("Move to Trash…", role: .destructive) { trash(chosen) }
            }
        } primaryAction: { ids in
            for item in group.items where ids.contains(item.id) {
                if item.isPackage {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                } else {
                    NSWorkspace.shared.open(item.url)
                }
            }
        }
        .onKeyPress(.space) {
            previewURL = previewURL == nil ? selectedItems.first?.url : nil
            return .handled
        }
        .quickLookPreview($previewURL, in: selectedItems.map(\.url))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if selection.isEmpty {
                Text("\(group.items.count.formatted()) files • \(ByteFormat.string(group.totalBytes))")
                    .foregroundStyle(.secondary).monospacedDigit()
            } else {
                let bytes = selectedItems.reduce(0) { $0 + $1.size }
                Text("\(selection.count.formatted()) selected • \(ByteFormat.string(bytes))")
                    .font(.callout.weight(.semibold)).monospacedDigit()
                Button("Deselect") { selection = [] }.buttonStyle(.link)
            }
            Spacer()
            if !selection.isEmpty {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting(selectedItems.map(\.url))
                } label: {
                    Label("Reveal", systemImage: "folder")
                }
                Button(role: .destructive) {
                    trash(selectedItems)
                } label: {
                    Label("Move to Trash…", systemImage: "trash")
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .help("Move to Trash (⌘⌫)")
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.bar)
    }

    private func trash(_ items: [FeedItem]) {
        session.trash.prepare(paths: items.map { ($0.url, $0.size) })
    }

    /// The folder all files share, if any (for "Open Folder").
    private var commonFolder: String? {
        let parents = Set(group.items.map(\.parentPath))
        return parents.count == 1 ? parents.first : nil
    }
}

extension FeedItem {
    var kindTitle: String {
        if isPackage { return category == .apps ? "Application" : "Package" }
        if category == .other {
            let ext = (path as NSString).pathExtension
            return ext.isEmpty ? "File" : "\(ext.uppercased()) file"
        }
        return category.singularName
    }
}
