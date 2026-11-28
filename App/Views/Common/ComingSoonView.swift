import SwiftUI

/// Placeholder for screens built in later phases.
struct ComingSoonView: View {
    let item: SidebarItem

    var body: some View {
        ContentUnavailableView {
            Label(item.title, systemImage: item.symbolName)
        } description: {
            if let phase = item.plannedPhase {
                Text("Coming in Phase \(phase).")
            }
        }
        .navigationTitle(item.title)
    }
}
