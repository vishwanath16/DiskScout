import DiskScoutCore
import SwiftUI

/// Filter bar + table + selection bar, shared by every list tab.
private struct FileListScreen<Header: View>: View {
    let session: VolumeAnalysis
    let tree: FileTree
    let model: FileListModel
    var showsSizeFilter = true
    var showsDateFilter = true
    var onOpenFolder: ((Int) -> Void)?
    var onShowInMap: ((Int) -> Void)?
    @ViewBuilder var header: Header

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                header
                FilterBar(model: model, showsSizeFilter: showsSizeFilter, showsDateFilter: showsDateFilter)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            FileListView(
                tree: tree, edits: session.edits, model: model, pathGuard: session.pathGuard,
                onOpenFolder: onOpenFolder,
                onShowInMap: { session.showInMap($0) },
                onTrash: { session.trash.prepare($0) }
            )
            Divider()
            SelectionBar(tree: tree, edits: session.edits, model: model) { session.trash.prepare($0) }
        }
        .task(id: ObjectIdentifier(tree)) { model.refresh() }
    }
}

struct AllFilesView: View {
    let session: VolumeAnalysis
    let tree: FileTree

    var body: some View {
        let model = session.allFiles
        FileListScreen(session: session, tree: tree, model: model, onOpenFolder: { model.browseFolder = $0 }) {
            HStack {
                Breadcrumbs(tree: tree, volumeName: session.volume.name, folder: model.browseFolder,
                            isFlat: model.isFlat) { model.browseFolder = $0 }
                Spacer()
                Button {
                    session.showInMap(model.browseFolder)
                } label: {
                    Label("Show in Map", systemImage: "target")
                }
                .controlSize(.small)
                .help("See this folder as a storage map")
            }
        }
    }
}

struct LargeFilesView: View {
    let session: VolumeAnalysis
    let tree: FileTree

    var body: some View {
        @Bindable var model = session.largeFiles
        FileListScreen(session: session, tree: tree, model: model, showsSizeFilter: false) {
            HStack(spacing: 8) {
                Text("Files and apps larger than").foregroundStyle(.secondary)
                Picker("Threshold", selection: $model.largeThreshold) {
                    ForEach(thresholds, id: \.self) { Text(ByteFormat.string($0)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                TextField("MB", value: thresholdMB, format: .number)
                    .frame(width: 70)
                    .multilineTextAlignment(.trailing)
                    .help("Custom threshold in megabytes")
                Text("MB").foregroundStyle(.secondary)
            }
            .controlSize(.small)
        }
    }

    private var thresholds: [Int64] {
        let current = session.largeFiles.largeThreshold
        var values = FileListModel.thresholdPresets
        if !values.contains(current) { values.append(current); values.sort() }
        return values
    }

    private var thresholdMB: Binding<Int> {
        Binding(
            get: { Int(session.largeFiles.largeThreshold / 1_000_000) },
            set: { session.largeFiles.largeThreshold = Int64(max(1, $0)) * 1_000_000 }
        )
    }
}

struct RecentFilesView: View {
    let session: VolumeAnalysis
    let tree: FileTree

    var body: some View {
        @Bindable var model = session.recentFiles
        FileListScreen(session: session, tree: tree, model: model, showsDateFilter: false) {
            HStack(spacing: 8) {
                Text("Created in the").foregroundStyle(.secondary)
                Picker("Window", selection: $model.recentWindow) {
                    ForEach(FileListModel.RecentWindow.allCases) { Text($0.title.lowercased()).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                Spacer()
                Text("\(model.result.matchCount.formatted()) files · \(ByteFormat.string(model.result.matchBytes)) total")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
            }
            .controlSize(.small)
        }
    }
}

/// Path from the volume root to the current folder. ⌘↑ goes up one level.
private struct Breadcrumbs: View {
    let tree: FileTree
    let volumeName: String
    let folder: Int
    let isFlat: Bool
    let navigate: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button {
                navigate(Int(tree[folder].parent))
            } label: {
                Image(systemName: "chevron.up")
            }
            .disabled(folder == FileTree.root)
            .keyboardShortcut(.upArrow, modifiers: .command)
            .help("Enclosing folder (⌘↑)")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(tree.lineage(of: folder), id: \.self) { index in
                        if index != FileTree.root {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        Button(index == FileTree.root ? volumeName : tree.name(of: index)) { navigate(index) }
                            .buttonStyle(.plain)
                            .fontWeight(index == folder ? .semibold : .regular)
                            .foregroundStyle(index == folder ? .primary : .secondary)
                    }
                }
            }
            if isFlat {
                Text("— all matching files in this folder and its subfolders")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .controlSize(.small)
        .font(.callout)
    }
}
