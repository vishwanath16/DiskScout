import AppKit
import DiskScoutCore
import QuickLook
import SwiftUI

/// Picks the volume (last one opened, else the boot volume) for the Duplicates tool.
struct DuplicatesHost: View {
    @Environment(VolumesViewModel.self) private var volumes
    @Environment(AnalysisStore.self) private var analysis
    let volumeID: String?

    var body: some View {
        if let volumeID, let volume = volumes.volume(id: volumeID), let session = analysis.sessions[volumeID] {
            DuplicatesView(volume: volume, session: session, model: session.duplicates)
                .id(volumeID)
                .task(id: volumeID) { await session.loadCacheIfNeeded() }
        } else {
            ContentUnavailableView("No Volume", systemImage: "externaldrive.badge.questionmark")
        }
    }
}

struct DuplicatesView: View {
    @Environment(VolumesViewModel.self) private var volumes
    @Environment(NavigationModel.self) private var navigation
    let volume: VolumeInfo
    let session: VolumeAnalysis
    @Bindable var model: DuplicatesModel

    var body: some View {
        VStack(spacing: 0) {
            if session.tree != nil {
                optionsBar
                Divider()
            }
            content
        }
        .navigationTitle("Duplicates")
        .navigationSubtitle(volume.name)
        .toolbar {
            ToolbarItem {
                Menu {
                    ForEach(volumes.visibleVolumes) { other in
                        Button {
                            navigation.focusedVolumeID = other.id
                        } label: {
                            Label(other.name, systemImage: other.kind.symbolName)
                        }
                    }
                } label: {
                    Label(volume.name, systemImage: volume.kind.symbolName)
                }
                .help("Search a different volume")
            }
        }
        .trashSheets(session.trash)
    }

    // MARK: Options

    private var optionsBar: some View {
        HStack(spacing: 10) {
            Text("Look in").foregroundStyle(.secondary)
            Menu {
                Button("All of “\(volume.name)”") { model.scopePath = nil }
                Button("Choose Folder…") { chooseScope() }
            } label: {
                Label(scopeTitle, systemImage: "folder")
            }
            .fixedSize()

            Text("Files over").foregroundStyle(.secondary)
            Picker("Minimum size", selection: $model.minimumSize) {
                ForEach(DuplicatesModel.sizePresets, id: \.self) { Text(ByteFormat.string($0)).tag($0) }
            }
            .labelsHidden()
            .fixedSize()

            Toggle("App data (~/Library)", isOn: $model.includeLibrary)
                .toggleStyle(.checkbox)
                .help("Also compare files in ~/Library. Deleting copies there can break apps.")
            Toggle("Hidden & developer folders", isOn: $model.includeDeveloper)
                .toggleStyle(.checkbox)
                .help("Also compare files in hidden folders and node_modules, site-packages, virtualenvs… These copies are usually needed by your projects.")

            Spacer()
            if model.isRunning {
                Button("Cancel") { model.cancel() }
            } else {
                Button(model.phase == .done ? "Search Again" : "Find Duplicates") { model.run() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(session.isScanning)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .disabled(model.isRunning && false)
    }

    private var scopeTitle: String {
        guard let path = model.scopePath else { return "All of “\(volume.name)”" }
        return (path as NSString).lastPathComponent
    }

    private func chooseScope() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Search Here"
        panel.message = "Choose a folder on “\(volume.name)” to search for duplicates."
        panel.directoryURL = URL(fileURLWithPath: model.scopePath ?? (volume.isRoot ? NSHomeDirectory() : volume.url.path))
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = PathGuard.canonical(url.path)
        if session.tree?.index(forPath: path) != nil {
            model.scopePath = path
        } else {
            let alert = NSAlert()
            alert.messageText = "That folder isn’t on “\(volume.name)”"
            alert.informativeText = "Choose a folder on this volume, or switch volumes with the toolbar menu."
            alert.runModal()
        }
    }

    // MARK: States

    @ViewBuilder
    private var content: some View {
        if session.tree == nil {
            if session.isScanning {
                ScanProgressView(volume: volume, progress: session.progress) { session.cancelScan() }
            } else if session.phase == .loadingCache {
                ProgressView("Loading last scan…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("Scan “\(volume.name)” First", systemImage: "doc.on.doc")
                } description: {
                    Text("The duplicate finder uses the scan to find files of the same size, then compares their contents.")
                } actions: {
                    Button("Start Scan") { session.startScan() }.buttonStyle(.borderedProminent)
                }
            }
        } else {
            switch model.phase {
            case .idle:
                ContentUnavailableView {
                    Label("Find Duplicate Files", systemImage: "doc.on.doc")
                } description: {
                    Text("Files are grouped by size, then compared by their beginning, middle and end, and finally byte-for-byte (SHA-256). Only identical files are shown. iCloud and other cloud files are never read.")
                } actions: {
                    Button("Find Duplicates") { model.run() }.buttonStyle(.borderedProminent)
                }
            case .running:
                DuplicateProgressView(progress: model.progress) { model.cancel() }
            case let .failed(message):
                ContentUnavailableView("Search Failed", systemImage: "exclamationmark.triangle", description: Text(message))
            case .done:
                if model.groups.isEmpty {
                    ContentUnavailableView {
                        Label("No Duplicates", systemImage: "checkmark.circle")
                    } description: {
                        Text(noDuplicatesText)
                    }
                } else {
                    DuplicateResultsView(model: model, pathGuard: session.pathGuard)
                }
            }
        }
    }

    private var noDuplicatesText: String {
        var text = "No identical files over \(ByteFormat.string(model.minimumSize)) in \(scopeTitle)."
        if let summary = model.summary, summary.unreadable > 0 {
            text += " \(summary.unreadable.formatted()) files couldn’t be read."
        }
        return text
    }
}

// MARK: - Progress

private struct DuplicateProgressView: View {
    let progress: DuplicateProgress.Snapshot?
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            ProgressView(value: progress?.fraction ?? 0)
                .frame(width: 360)
            Text(title).font(.title3.weight(.semibold))
            Text(detail).foregroundStyle(.secondary).monospacedDigit()
            Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var title: String {
        switch progress?.stage {
        case .quickCompare: "Comparing beginnings and ends…"
        case .fullCompare: "Comparing full contents…"
        case .finished: "Finishing…"
        default: "Finding files of the same size…"
        }
    }

    private var detail: String {
        guard let progress else { return "" }
        switch progress.stage {
        case .quickCompare:
            return "\(progress.filesDone.formatted()) of \(progress.filesTotal.formatted()) files"
        case .fullCompare:
            return "\(ByteFormat.string(progress.bytesDone)) of \(ByteFormat.string(progress.bytesTotal)) · \(progress.filesDone.formatted()) of \(progress.filesTotal.formatted()) files"
        default:
            return ""
        }
    }
}

// MARK: - Results

private struct DuplicateResultsView: View {
    @Bindable var model: DuplicatesModel
    let pathGuard: PathGuard
    @State private var previewURL: URL?

    var body: some View {
        VStack(spacing: 0) {
            summaryBar
            Divider()
            List(selection: $model.focused) {
                ForEach(model.groups) { group in
                    Section {
                        ForEach(group.files) { file in
                            DuplicateRow(model: model, group: group, file: file,
                                         isProtected: pathGuard.verdict(forPath: file.path).isBlocked)
                                .tag(file.path)
                        }
                    } header: {
                        GroupHeader(group: group)
                    }
                }
            }
            .listStyle(.inset)
            .contextMenu(forSelectionType: String.self) { paths in
                if let path = paths.first {
                    let url = URL(fileURLWithPath: path)
                    Button("Quick Look") { previewURL = url }
                    Button("Open") { NSWorkspace.shared.open(url) }
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    Button("Copy Path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(path, forType: .string)
                    }
                }
            } primaryAction: { paths in
                paths.forEach { NSWorkspace.shared.open(URL(fileURLWithPath: $0)) }
            }
            .onKeyPress(.space) {
                previewURL = previewURL == nil ? model.focused.map { URL(fileURLWithPath: $0) } : nil
                return .handled
            }
            .quickLookPreview($previewURL, in: focusedGroupURLs)
            Divider()
            footer
        }
    }

    /// Quick Look pages through the copies in the focused row's group.
    private var focusedGroupURLs: [URL] {
        guard let focused = model.focused,
              let group = model.groups.first(where: { $0.files.contains { $0.path == focused } }) else { return [] }
        return group.files.map(\.url)
    }

    private var summaryBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(model.groups.count.formatted()) groups · \(model.extraCopies.formatted()) extra copies")
                    .font(.headline)
                Text("\(ByteFormat.string(model.wastedBytes)) can be freed by keeping one copy of each")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            Spacer()
            Menu {
                Button("Keep Newest Copy") { model.autoSelect(.newest) }
                Button("Keep Oldest Copy") { model.autoSelect(.oldest) }
                Button("Keep the Copy in a Folder…") { chooseKeepFolder() }
                Divider()
                Button("Deselect All") { model.selection = [] }
            } label: {
                Label("Auto-Select", systemImage: "checklist")
            }
            .fixedSize()
            .help("Select every copy except one per group")
        }
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if model.selection.isEmpty {
                Text("Tick the copies to remove, or use Auto-Select. One copy of every file is always kept.")
                    .foregroundStyle(.secondary)
            } else {
                Text("\(model.selection.count.formatted()) selected • frees \(ByteFormat.string(model.selectedBytes))")
                    .font(.callout.weight(.semibold)).monospacedDigit()
                Button("Deselect All") { model.selection = [] }.buttonStyle(.link)
            }
            Spacer()
            Button(role: .destructive) {
                model.trashSelection()
            } label: {
                Label("Move to Trash…", systemImage: "trash")
            }
            .disabled(model.selection.isEmpty)
            .keyboardShortcut(.delete, modifiers: .command)
            .help("Move the selected copies to the Trash (⌘⌫)")
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.bar)
    }

    private func chooseKeepFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Keep Copies Here"
        panel.message = "In each group, the copy inside this folder is kept and the others are selected. Groups with no copy here are left alone."
        if let first = model.groups.first?.files.first { panel.directoryURL = URL(fileURLWithPath: first.parentPath) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.autoSelect(.inFolder(PathGuard.canonical(url.path)))
    }
}

private struct GroupHeader: View {
    let group: DuplicateGroup

    var body: some View {
        HStack(spacing: 8) {
            Text(group.files.first?.name ?? "")
                .font(.callout.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Text("\(group.files.count) copies · \(ByteFormat.string(group.size)) each")
                .foregroundStyle(.secondary)
            Spacer()
            Text("\(ByteFormat.string(group.wastedBytes)) can be freed")
                .foregroundStyle(group.wastedBytes > 0 ? Color.orange : Color.secondary)
        }
        .font(.caption)
        .monospacedDigit()
    }
}

private struct DuplicateRow: View {
    @Bindable var model: DuplicatesModel
    let group: DuplicateGroup
    let file: DuplicateFile
    let isProtected: Bool

    var body: some View {
        let isSelected = model.selection.contains(file.path)
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { isSelected },
                set: { model.setSelected($0, file: file, in: group) }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(isProtected || !model.canSelect(file, in: group))
            .help(isProtected ? "Protected" : (model.canSelect(file, in: group) ? "Move this copy to the Trash"
                                                : "At least one copy is always kept"))

            ThumbnailView(url: file.url, side: 28, cornerRadius: 4)

            VStack(alignment: .leading, spacing: 1) {
                Text(file.name).lineLimit(1).truncationMode(.middle)
                    .strikethrough(isSelected, color: .secondary)
                Text(file.parentPath.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.head)
                    .help(file.parentPath)
            }
            Spacer(minLength: 8)

            if isProtected {
                Label("Protected", systemImage: "lock.fill").labelStyle(.iconOnly)
                    .foregroundStyle(.secondary).help("Protected location")
            }
            if file.isClone {
                Text("Clone")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.purple.opacity(0.15), in: Capsule())
                    .foregroundStyle(.purple)
                    .help("APFS clone: shares its data with another file, so deleting it frees only \(ByteFormat.string(file.reclaimableBytes)).")
            }
            if !isSelected {
                Text("Keep")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.green.opacity(0.15), in: Capsule())
                    .foregroundStyle(.green)
            }
            Text(file.date, format: .dateTime.year().month(.abbreviated).day())
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                .frame(width: 90, alignment: .trailing)
                .help("Modified \(file.date.formatted(date: .complete, time: .shortened))")
        }
        .padding(.vertical, 2)
    }
}
