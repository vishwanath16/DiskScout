import Charts
import DiskScoutCore
import SwiftUI

struct OverviewView: View {
    let session: VolumeAnalysis
    let tree: FileTree

    private struct Slice: Identifiable {
        let id: String
        let title: String
        let bytes: Int64
        let count: Int?
        let color: Color
        let category: FileCategory?
    }

    private var slices: [Slice] {
        let totals = session.categoryTotals
        var result = FileCategory.allCases.compactMap { category -> Slice? in
            let total = totals[category] ?? CategoryTotal()
            guard total.bytes > 0 else { return nil }
            return Slice(id: category.rawValue, title: category.displayName, bytes: total.bytes,
                         count: total.count, color: category.tint, category: category)
        }
        result.sort { $0.bytes > $1.bytes }
        let unscanned = session.unscannedBytes
        if unscanned > session.volume.usedBytes / 100 {
            result.append(Slice(id: "system", title: "System & other", bytes: unscanned, count: nil,
                                color: Color.secondary.opacity(0.35), category: nil))
        }
        return result
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .center, spacing: 32) {
                    donut
                    legend
                }
                .cardBackground()

                HStack(alignment: .top, spacing: 16) {
                    largestFolders
                    largestFiles
                }
            }
            .padding(20)
        }
    }

    private var donut: some View {
        let slices = slices
        let total = slices.reduce(0) { $0 + $1.bytes }
        return Chart(slices) { slice in
            SectorMark(angle: .value("Size", slice.bytes), innerRadius: .ratio(0.62), angularInset: 1.2)
                .cornerRadius(3)
                .foregroundStyle(slice.color)
        }
        .chartLegend(.hidden)
        .frame(width: 240, height: 240)
        .overlay {
            VStack(spacing: 2) {
                Text(ByteFormat.string(total)).font(.title2.weight(.semibold)).monospacedDigit()
                Text("used").font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel("Space used by category")
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(slices) { slice in
                Button {
                    if let category = slice.category { session.showCategory(category) }
                } label: {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 3).fill(slice.color).frame(width: 12, height: 12)
                        Text(slice.title).frame(width: 120, alignment: .leading)
                        Text(ByteFormat.string(slice.bytes)).monospacedDigit().frame(width: 90, alignment: .trailing)
                        if let count = slice.count {
                            Text("\(count.formatted()) items").foregroundStyle(.secondary).monospacedDigit()
                                .frame(width: 110, alignment: .trailing)
                        } else {
                            Image(systemName: "info.circle").foregroundStyle(.secondary)
                                .frame(width: 110, alignment: .trailing)
                                .help("Space used by macOS itself, local snapshots, purgeable data and folders DiskScout couldn’t read.")
                        }
                        if slice.category != nil {
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(slice.category == nil)
                .help(slice.category.map { "Show all \($0.displayName.lowercased())" } ?? "")
            }
        }
    }

    private var largestFolders: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Largest Folders").font(.headline)
            let folders = topFolders()
            ForEach(folders, id: \.self) { index in
                Button {
                    session.browse(to: index)
                } label: {
                    row(index, symbol: "folder.fill", tint: .accentColor, subtitle: parentPath(index))
                }
                .buttonStyle(.plain)
            }
            if folders.isEmpty {
                Text("No folders").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .cardBackground()
    }

    private var largestFiles: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Largest Files").font(.headline)
                Spacer()
                Button("Show All") { session.tab = .largeFiles }.buttonStyle(.link).controlSize(.small)
            }
            let files = tree.largeItems(minimumSize: 1, limit: 40)
                .filter { !session.edits.isRemoved($0, in: tree) }
                .prefix(8)
            ForEach(Array(files), id: \.self) { index in
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([tree.url(of: index)])
                } label: {
                    row(index, symbol: tree[index].symbolName, tint: tree[index].category.tint, subtitle: parentPath(index))
                }
                .buttonStyle(.plain)
                .help("Reveal in Finder")
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .cardBackground()
    }

    private func row(_ index: Int, symbol: String, tint: Color, subtitle: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(tree.name(of: index)).lineLimit(1).truncationMode(.middle)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            Spacer()
            Text(ByteFormat.string(session.edits.size(of: index, in: tree))).monospacedDigit()
        }
        .contentShape(Rectangle())
    }

    /// The biggest folders, descending until no single child dominates (so
    /// "Users" expands to the folders inside it that actually matter).
    private func topFolders(limit: Int = 8) -> [Int] {
        var candidates: [Int] = []
        var frontier = [FileTree.root]
        let minimum = max(session.scannedBytes / 200, 1)
        while let folder = frontier.popLast() {
            for child in tree.children(of: folder) where tree[child].kind == .directory {
                guard !session.edits.isRemoved(child, in: tree) else { continue }
                let size = session.edits.size(of: child, in: tree)
                guard size >= minimum else { continue }
                // Prefer a folder's biggest child when it holds most of the parent.
                let biggestChild = tree.children(of: child)
                    .filter { tree[$0].kind == .directory }
                    .max { tree[$0].size < tree[$1].size }
                if let biggestChild, tree[biggestChild].size > size * 6 / 10 {
                    frontier.append(child)
                } else {
                    candidates.append(child)
                }
            }
        }
        return Array(candidates.sorted { session.edits.size(of: $0, in: tree) > session.edits.size(of: $1, in: tree) }.prefix(limit))
    }

    private func parentPath(_ index: Int) -> String {
        tree.path(of: Int(tree[index].parent))
    }
}
