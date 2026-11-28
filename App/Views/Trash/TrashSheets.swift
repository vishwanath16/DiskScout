import DiskScoutCore
import SwiftUI

/// "Move N items (X GB) to the Trash?" with warnings and protected items.
struct TrashConfirmSheet: View {
    let flow: TrashFlow
    let request: TrashFlow.Request
    @Environment(\.dismiss) private var dismiss
    @State private var showProtected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: request.items.isEmpty ? "lock.shield" : "trash")
                    .font(.system(size: 30))
                    .foregroundStyle(request.items.isEmpty ? Color.secondary : Color.red)
                VStack(alignment: .leading, spacing: 2) {
                    if request.items.isEmpty {
                        Text("These items are protected").font(.title3.weight(.semibold))
                        Text("DiskScout won’t delete system files, top-level folders or files inside app-managed libraries.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Move \(request.items.count.formatted()) \(request.items.count == 1 ? "item" : "items") to the Trash?")
                            .font(.title3.weight(.semibold))
                        Text(ByteFormat.string(request.totalBytes)).font(.title2).monospacedDigit()
                    }
                }
            }

            if !request.items.isEmpty && request.items.count <= 6 {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(request.items, id: \.self) { item in
                        Text(item.url.path).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
            }

            ForEach(request.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !request.protectedItems.isEmpty {
                DisclosureGroup(isExpanded: $showProtected) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(request.protectedItems.prefix(50), id: \.self) { item in
                            VStack(alignment: .leading, spacing: 0) {
                                Text(item.name).font(.caption.weight(.medium))
                                Text(item.reason).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Label("\(request.protectedItems.count.formatted()) protected \(request.protectedItems.count == 1 ? "item" : "items") will be skipped",
                          systemImage: "lock.fill")
                }
            }

            if !request.items.isEmpty {
                Text(spaceNote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                if request.items.isEmpty {
                    Button("OK") { flow.request = nil }.keyboardShortcut(.defaultAction)
                } else {
                    // With a warning showing, Return means Cancel: moving must be a deliberate click.
                    if request.warnings.isEmpty {
                        Button("Cancel", role: .cancel) { flow.request = nil }.keyboardShortcut(.cancelAction)
                        Button("Move to Trash", role: .destructive) { flow.confirmMove() }
                            .keyboardShortcut(.defaultAction)
                    } else {
                        Button("Move to Trash Anyway", role: .destructive) { flow.confirmMove() }
                        Button("Cancel", role: .cancel) { flow.request = nil }
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    private var spaceNote: String {
        flow.volume.isRoot
            ? "You can put items back from the Trash. The space is freed when the Trash is emptied."
            : "Items go to the Trash on “\(flow.volume.name)”. The space on that drive is freed only when its Trash is emptied."
    }
}

/// After moving: what happened, the volume's Trash size, and Empty Trash.
struct TrashResultSheet: View {
    @Bindable var flow: TrashFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let report = flow.moveReport {
                HStack(spacing: 12) {
                    Image(systemName: report.movedCount > 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(report.movedCount > 0 ? .green : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(report.movedCount > 0
                             ? "Moved \(report.movedCount.formatted()) \(report.movedCount == 1 ? "item" : "items") to the Trash"
                             : "Nothing was moved")
                            .font(.title3.weight(.semibold))
                        if report.movedBytes > 0 {
                            Text(ByteFormat.string(report.movedBytes)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
                if report.skippedProtected > 0 {
                    Label("\(report.skippedProtected.formatted()) protected items were skipped.", systemImage: "lock.fill")
                        .foregroundStyle(.secondary)
                }
                if !report.failures.isEmpty {
                    failureList(report.failures, title: "\(report.failures.count.formatted()) couldn’t be moved")
                }
            } else {
                Label("Trash on “\(flow.volume.name)”", systemImage: "trash")
                    .font(.title3.weight(.semibold))
            }

            Divider()

            trashStatus

            if let empty = flow.emptyReport {
                emptyResult(empty)
            }
            if let error = flow.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }

            HStack {
                if flow.isWorking { ProgressView().controlSize(.small) }
                Spacer()
                if (flow.trashSize?.items ?? 0) > 0 {
                    Button("Empty Trash on “\(flow.volume.name)”…", role: .destructive) { flow.confirmEmpty = true }
                        .disabled(flow.isWorking)
                }
                Button("Done") { flow.isSheetPresented = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 500)
        .alert("Permanently erase the Trash on “\(flow.volume.name)”?", isPresented: $flow.confirmEmpty) {
            Button("Cancel", role: .cancel) {}
            Button("Empty Trash", role: .destructive) { flow.emptyTrash() }
        } message: {
            if let size = flow.trashSize {
                Text("\(size.items.formatted()) items (\(ByteFormat.string(size.bytes))) will be deleted. This can’t be undone.")
            } else {
                Text("This can’t be undone.")
            }
        }
    }

    @ViewBuilder
    private var trashStatus: some View {
        HStack(spacing: 8) {
            Image(systemName: "trash").foregroundStyle(.secondary)
            if flow.isMeasuring && flow.trashSize == nil {
                Text("Measuring the Trash…").foregroundStyle(.secondary)
            } else if let size = flow.trashSize {
                Text(size.items == 0
                     ? "The Trash on “\(flow.volume.name)” is empty."
                     : "The Trash on “\(flow.volume.name)” holds \(size.items.formatted()) items using \(ByteFormat.string(size.bytes)).")
                    .monospacedDigit()
            } else {
                Text("The Trash on “\(flow.volume.name)” is empty or can’t be read.").foregroundStyle(.secondary)
            }
        }
        if !flow.volume.isRoot, (flow.trashSize?.items ?? 0) > 0 {
            Text("Items deleted from “\(flow.volume.name)” stay on that drive (in its hidden .Trashes folder) until this Trash is emptied, so the drive doesn’t get space back until then.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if flow.volume.isRoot, (flow.trashSize?.items ?? 0) > 0 {
            Text("Space is freed when the Trash is emptied.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func emptyResult(_ report: TrashFlow.EmptyReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Erased \(report.removedItems.formatted()) items (\(ByteFormat.string(report.erasedBytes))).",
                  systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text("Free space on “\(flow.volume.name)” went up by \(ByteFormat.string(report.freedBytes)).")
                .monospacedDigit()
            if report.spaceHeldBack {
                Text("macOS hasn’t released all of the space yet. It may be held by a local Time Machine snapshot or still being reclaimed, and will be freed automatically.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !report.failures.isEmpty {
                failureList(report.failures, title: "\(report.failures.count.formatted()) items couldn’t be erased")
            }
        }
    }

    private func failureList(_ failures: [TrashService.Failure], title: String) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(failures.prefix(30), id: \.self) { failure in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(failure.url.lastPathComponent).font(.caption.weight(.medium))
                        Text(failure.message).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } label: {
            Label(title, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

/// Attaches the confirm + result sheets (and a progress overlay) for a volume's Trash flow.
private struct TrashSheetsModifier: ViewModifier {
    @Bindable var trash: TrashFlow

    func body(content: Content) -> some View {
        content
            .sheet(item: $trash.request) { request in
                TrashConfirmSheet(flow: trash, request: request)
            }
            .sheet(isPresented: $trash.isSheetPresented) {
                TrashResultSheet(flow: trash)
            }
            .overlay {
                if trash.isWorking && !trash.isSheetPresented {
                    ProgressView("Moving to Trash…")
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
    }
}

extension View {
    func trashSheets(_ trash: TrashFlow) -> some View {
        modifier(TrashSheetsModifier(trash: trash))
    }
}
