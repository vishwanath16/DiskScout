import DiskScoutCore
import SwiftUI

/// Search + type/size/date filters above a file list. ⌘F focuses search.
struct FilterBar: View {
    @Environment(NavigationModel.self) private var navigation
    @Bindable var model: FileListModel
    var showsSizeFilter = true
    var showsDateFilter = true

    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search names", text: $model.searchText)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onExitCommand { model.searchText = ""; searchFocused = false }
                if !model.searchText.isEmpty {
                    Button {
                        model.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
            .frame(maxWidth: 260)

            Menu {
                ForEach(FileCategory.allCases) { category in
                    Toggle(isOn: Binding(
                        get: { model.filter.categories.contains(category) },
                        set: { isOn in
                            if isOn { model.filter.categories.insert(category) } else { model.filter.categories.remove(category) }
                        }
                    )) {
                        Label(category.displayName, systemImage: category.symbolName)
                    }
                }
                if !model.filter.categories.isEmpty {
                    Divider()
                    Button("Any Type") { model.filter.categories = [] }
                }
            } label: {
                Text(typeLabel)
            }
            .fixedSize()

            if showsSizeFilter {
                Picker("Size", selection: $model.sizePreset) {
                    ForEach(FileListModel.SizePreset.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }

            if showsDateFilter {
                Picker("Date", selection: $model.datePreset) {
                    ForEach(FileListModel.DatePreset.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                if model.datePreset != .any {
                    Picker("Date field", selection: $model.dateField) {
                        Text("Created").tag(DateField.created)
                        Text("Modified").tag(DateField.modified)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            if model.hasActiveFilters {
                Button("Clear") { model.clearFilters() }
                    .help("Remove all filters")
            }
            Spacer(minLength: 0)
            if model.isLoading {
                ProgressView().controlSize(.small)
            }
        }
        .controlSize(.small)
        .onChange(of: navigation.findRequests) { _, _ in searchFocused = true }
    }

    private var typeLabel: String {
        switch model.filter.categories.count {
        case 0: "Any Type"
        case 1: model.filter.categories.first!.displayName
        default: "\(model.filter.categories.count) Types"
        }
    }
}

/// Footer: totals, or the selection with actions (⌘⌫ moves to Trash).
struct SelectionBar: View {
    let tree: FileTree
    let edits: TreeEdits
    @Bindable var model: FileListModel
    var onTrash: (Set<Int>) -> Void

    var body: some View {
        HStack(spacing: 12) {
            if model.selection.isEmpty {
                Text(summary)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if model.result.isTruncated {
                    Text("Showing the first \(model.result.indices.count.formatted()). Use filters to narrow it down.")
                        .foregroundStyle(.orange)
                }
            } else {
                let bytes = model.selectedBytes(tree: tree, edits: edits)
                Text("\(model.selection.count.formatted()) selected • \(ByteFormat.string(bytes))")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                Button("Deselect") { model.selection = [] }
                    .buttonStyle(.link)
            }
            Spacer()
            if !model.selection.isEmpty {
                let urls = model.selection.map { tree.url(of: $0) }
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                } label: {
                    Label("Reveal", systemImage: "folder")
                }
                Button(role: .destructive) {
                    onTrash(model.selection)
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

    private var summary: String {
        let count = model.result.matchCount
        return "\(count.formatted()) \(count == 1 ? "item" : "items") • \(ByteFormat.string(model.result.matchBytes))"
    }
}
