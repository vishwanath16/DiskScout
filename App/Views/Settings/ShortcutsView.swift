import SwiftUI

/// Help → Keyboard Shortcuts.
struct ShortcutsView: View {
    private struct Shortcut: Identifiable {
        let keys: String
        let action: String
        var id: String { keys + action }
    }

    private let sections: [(String, [Shortcut])] = [
        ("Navigation", [
            Shortcut(keys: "⌘1 … ⌘7", action: "Home, New Files, Analyzer, Large Files, Duplicates, Junk, Storage Map"),
            Shortcut(keys: "⌘↑", action: "Enclosing folder (All Files) / zoom out (Storage Map)"),
            Shortcut(keys: "⌘R", action: "Refresh volumes"),
            Shortcut(keys: "⌘,", action: "Settings"),
        ]),
        ("Files", [
            Shortcut(keys: "Space", action: "Quick Look the selected file"),
            Shortcut(keys: "Return / double-click", action: "Open file, or open folder in All Files"),
            Shortcut(keys: "⌘A", action: "Select all in a list"),
            Shortcut(keys: "⌘⌫", action: "Move selected items to the Trash (always asks first)"),
            Shortcut(keys: "⌘F", action: "Search names in the current list"),
            Shortcut(keys: "Esc", action: "Clear the search field"),
        ]),
        ("Appearance", [
            Shortcut(keys: "⇧⌘L", action: "Switch between System, Light and Dark"),
            Shortcut(keys: "⌘/", action: "This list"),
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(sections, id: \.0) { title, shortcuts in
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.headline)
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                        ForEach(shortcuts) { shortcut in
                            GridRow {
                                Text(shortcut.keys)
                                    .font(.system(.callout, design: .rounded).weight(.semibold))
                                    .frame(minWidth: 150, alignment: .leading)
                                Text(shortcut.action).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 560)
        .fixedSize()
    }
}
