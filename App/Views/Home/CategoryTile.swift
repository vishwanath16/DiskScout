import DiskScoutCore
import SwiftUI

struct CategorySummary: Equatable {
    var count: Int
    var bytes: Int64
}

struct CategoryTile: View {
    let category: FileCategory
    /// `nil` until a scan has produced numbers (Phase 2).
    let summary: CategorySummary?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: category.symbolName)
                .font(.title2)
                .foregroundStyle(category.tint)
                .frame(width: 36, height: 36)
                .background(category.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text(category.displayName).font(.headline)

            if let summary {
                VStack(alignment: .leading, spacing: 1) {
                    Text(ByteFormat.string(summary.bytes)).font(.callout).monospacedDigit()
                    Text("\(summary.count.formatted()) items").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text("—").font(.callout)
                    Text("Not scanned yet").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
        .contentShape(Rectangle())
        .help(summary == nil ? "Analyze a volume to see how much space \(category.displayName.lowercased()) use." : "")
    }
}
