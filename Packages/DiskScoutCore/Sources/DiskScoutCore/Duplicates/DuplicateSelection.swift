import Foundation

/// Which copy of each duplicate group to keep when auto-selecting.
public enum KeepStrategy: Sendable, Hashable {
    case newest
    case oldest
    /// Keep a copy inside this folder; groups with no copy there are left alone.
    case inFolder(String)
}

public enum DuplicateSelection {
    /// Paths to move to the Trash so that exactly one copy per group remains.
    /// Protected files are never selected, and no group ever loses every copy.
    public static func filesToRemove(in groups: [DuplicateGroup], keeping strategy: KeepStrategy,
                                     isProtected: (String) -> Bool = { _ in false }) -> Set<String> {
        var selected = Set<String>()
        for group in groups where group.files.count > 1 {
            guard let keeper = keeper(in: group, strategy: strategy) else { continue }
            for file in group.files where file.path != keeper.path && !isProtected(file.path) {
                selected.insert(file.path)
            }
        }
        return selected
    }

    static func keeper(in group: DuplicateGroup, strategy: KeepStrategy) -> DuplicateFile? {
        // Ties: shorter path wins (usually the "original" location).
        func newer(_ a: DuplicateFile, _ b: DuplicateFile) -> Bool {
            a.date != b.date ? a.date > b.date : a.path.count < b.path.count
        }
        switch strategy {
        case .newest:
            return group.files.min(by: newer)
        case .oldest:
            return group.files.min { a, b in a.date != b.date ? a.date < b.date : a.path.count < b.path.count }
        case let .inFolder(folder):
            let inside = group.files.filter { PathGuard.isSame($0.path, orInside: folder) }
            return inside.min(by: newer)
        }
    }

    /// Whether `path` can be added to `selection` without selecting every copy in its group.
    public static func canSelect(_ path: String, in group: DuplicateGroup, selection: Set<String>) -> Bool {
        let remaining = group.files.filter { $0.path != path && !selection.contains($0.path) }
        return !remaining.isEmpty
    }
}
