import AppKit
import DiskScoutCore
import QuickLook
import SwiftUI

/// Sort descriptor handed to `Table`. Sorting itself happens in the query, so
/// `compare` is never used for ordering.
struct FileSortComparator: SortComparator, Hashable {
    var key: SortKey
    var order: SortOrder = .forward

    func compare(_ lhs: FileRow, _ rhs: FileRow) -> ComparisonResult { .orderedSame }
}

/// The shared file table: sortable columns, multi-select, Quick Look (space),
/// context menu, double-click to open/drill in.
struct FileListView: View {
    let tree: FileTree
    let edits: TreeEdits
    @Bindable var model: FileListModel
    let pathGuard: PathGuard
    var onOpenFolder: ((Int) -> Void)?
    var onShowInMap: ((Int) -> Void)? = nil
    var onTrash: (Set<Int>) -> Void

    @State private var sortOrder: [FileSortComparator] = []
    @State private var previewURL: URL?

    var body: some View {
        Table(model.rows, selection: $model.selection, sortOrder: $sortOrder) {
            TableColumn("Name", sortUsing: FileSortComparator(key: .name)) { row in
                NameCell(tree: tree, index: row.id, verdict: pathGuard.verdict(forPath: tree.path(of: row.id)))
            }
            .width(min: 200, ideal: 340)

            TableColumn("Size", sortUsing: FileSortComparator(key: .size, order: .reverse)) { row in
                SizeCell(size: edits.size(of: row.id, in: tree),
                         fraction: model.isFlat ? nil : fraction(of: row.id))
            }
            .width(min: 110, ideal: 140, max: 200)

            TableColumn("Kind", sortUsing: FileSortComparator(key: .kind)) { row in
                Text(kindLabel(row.id)).foregroundStyle(.secondary)
            }
            .width(min: 70, ideal: 100, max: 160)

            TableColumn(model.isFlat ? "Location" : "Items") { row in
                if model.isFlat {
                    Text(location(of: row.id))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .help(tree.path(of: Int(tree[row.id].parent)))
                } else if tree[row.id].kind == .directory || tree[row.id].kind == .package {
                    Text(edits.itemCount(of: row.id, in: tree).formatted())
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .width(min: 70, ideal: model.isFlat ? 220 : 90)

            TableColumn("Created", sortUsing: FileSortComparator(key: .created, order: .reverse)) { row in
                DateCell(date: tree[row.id].createdDate)
            }
            .width(min: 90, ideal: 110, max: 170)

            TableColumn("Modified", sortUsing: FileSortComparator(key: .modified, order: .reverse)) { row in
                DateCell(date: tree[row.id].modifiedDate)
            }
            .width(min: 90, ideal: 110, max: 170)
        }
        .contextMenu(forSelectionType: Int.self) { ids in
            contextMenu(for: ids)
        } primaryAction: { ids in
            open(ids)
        }
        .onKeyPress(.space) {
            togglePreview()
            return .handled
        }
        .quickLookPreview($previewURL, in: selectedURLs)
        .onAppear {
            sortOrder = [FileSortComparator(key: model.sortKey, order: model.ascending ? .forward : .reverse)]
        }
        .onChange(of: sortOrder) { _, newValue in
            guard let first = newValue.first else { return }
            model.sortKey = first.key
            model.ascending = first.order == .forward
        }
        .overlay {
            if model.rows.isEmpty && !model.isLoading {
                ContentUnavailableView(
                    model.hasActiveFilters ? "No Matches" : "Nothing Here",
                    systemImage: model.hasActiveFilters ? "line.3.horizontal.decrease.circle" : "tray",
                    description: Text(model.hasActiveFilters ? "Try different filters." : "")
                )
            }
        }
    }

    // MARK: Helpers

    private var selectedURLs: [URL] {
        model.rows.lazy.filter { model.selection.contains($0.id) }.map { tree.url(of: $0.id) }
    }

    private func fraction(of index: Int) -> Double? {
        let parent = Int(tree[index].parent)
        guard parent >= 0 else { return nil }
        let total = edits.size(of: parent, in: tree)
        guard total > 0 else { return 0 }
        return Double(edits.size(of: index, in: tree)) / Double(total)
    }

    private func location(of index: Int) -> String {
        let parent = tree.path(of: Int(tree[index].parent))
        let root = tree.rootPath == "/" ? "" : tree.rootPath
        let relative = parent.hasPrefix(root) ? String(parent.dropFirst(root.count)) : parent
        return relative.isEmpty ? "/" : relative
    }

    private func togglePreview() {
        if previewURL != nil {
            previewURL = nil
        } else {
            previewURL = selectedURLs.first
        }
    }

    private func open(_ ids: Set<Int>) {
        if ids.count == 1, let id = ids.first, tree[id].kind == .directory, let onOpenFolder {
            onOpenFolder(id)
            return
        }
        for id in ids {
            let url = tree.url(of: id)
            switch tree[id].kind {
            case .package, .directory:
                NSWorkspace.shared.activateFileViewerSelecting([url]) // don't launch apps by accident
            default:
                NSWorkspace.shared.open(url)
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<Int>) -> some View {
        if !ids.isEmpty {
            let urls = ids.map { tree.url(of: $0) }
            if ids.count == 1, let id = ids.first, tree[id].kind == .directory {
                if onOpenFolder != nil { Button("Open Folder") { onOpenFolder?(id) } }
                if onShowInMap != nil { Button("Show in Storage Map") { onShowInMap?(id) } }
            }
            Button("Quick Look") {
                model.selection = ids
                previewURL = urls.first
            }
            Button("Open") { urls.forEach { NSWorkspace.shared.open($0) } }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
            Button(ids.count == 1 ? "Copy Path" : "Copy Paths") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
            }
            Divider()
            Button("Move to Trash…", role: .destructive) { onTrash(ids) }
        }
    }

    private func kindLabel(_ index: Int) -> String {
        let node = tree[index]
        if node.kind == .file, node.category == .other {
            let ext = (tree.name(of: index) as NSString).pathExtension
            return ext.isEmpty ? "File" : "\(ext.uppercased()) file"
        }
        return switch node.kind {
        case .directory: node.flags.contains(.mountPoint) ? "Volume" : "Folder"
        case .package: node.category == .apps ? "Application" : "Package"
        case .symlink: "Alias (link)"
        case .other: "Special file"
        case .file: node.category.singularName
        }
    }
}

// MARK: - Cells

private struct NameCell: View {
    let tree: FileTree
    let index: Int
    let verdict: PathGuard.Verdict

    var body: some View {
        let node = tree[index]
        HStack(spacing: 6) {
            Image(systemName: node.symbolName)
                .foregroundStyle(node.kind == .directory ? Color.accentColor : node.category.tint)
                .frame(width: 18)
            Text(tree.name(of: index))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(node.flags.contains(.hidden) ? .secondary : .primary)
            if case let .blocked(reason) = verdict {
                Image(systemName: "lock.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .help("Protected: \(reason)")
            } else if case let .warning(message) = verdict {
                Image(systemName: "icloud")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .help(message)
            }
            if node.flags.contains(.unreadable) || node.flags.contains(.partiallyUnreadable) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .help("Couldn’t read everything inside; the size may be larger.")
            }
            if node.flags.contains(.dataless) {
                Image(systemName: "icloud.and.arrow.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .help("Stored in the cloud, not on this disk.")
            }
            if node.flags.contains(.hardLinkDuplicate) || node.flags.contains(.cloneShared) {
                Image(systemName: "link")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .help(node.flags.contains(.hardLinkDuplicate)
                          ? "Hard link: shares its data with another file, so it adds no extra space."
                          : "APFS clone: shares most of its data with another file.")
            }
        }
    }
}

private struct SizeCell: View {
    let size: Int64
    let fraction: Double?

    var body: some View {
        HStack(spacing: 6) {
            if let fraction {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.15))
                        Capsule().fill(Color.accentColor.opacity(0.7))
                            .frame(width: max(2, geometry.size.width * min(1, fraction)))
                    }
                }
                .frame(width: 28, height: 5)
            }
            Spacer(minLength: 0)
            Text(ByteFormat.string(size)).monospacedDigit()
        }
    }
}

private struct DateCell: View {
    let date: Date?

    var body: some View {
        if let date {
            Text(date, format: .dateTime.year().month(.abbreviated).day())
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .help(date.formatted(date: .complete, time: .standard))
        } else {
            Text("—").foregroundStyle(.tertiary)
        }
    }
}

extension FileNode {
    var symbolName: String {
        switch kind {
        case .directory: flags.contains(.mountPoint) ? "externaldrive" : "folder.fill"
        case .package: category == .apps ? "app.fill" : "shippingbox.fill"
        case .symlink: "arrowshape.turn.up.right"
        case .other: "doc.badge.gearshape"
        case .file: category == .other ? "doc" : category.symbolName
        }
    }
}

extension FileCategory {
    var singularName: String {
        switch self {
        case .images: "Image"
        case .videos: "Video"
        case .audio: "Audio"
        case .documents: "Document"
        case .archives: "Archive"
        case .installers: "Installer"
        case .apps: "Application"
        case .other: "Document"
        }
    }
}
