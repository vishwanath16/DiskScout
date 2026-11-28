import Foundation

public enum FullDiskAccessStatus: Sendable, Equatable {
    case granted
    case denied
    /// None of the probe files exist, so we can't tell either way.
    case undetermined
}

/// macOS has no API that reports whether an app has Full Disk Access. The
/// accepted technique is to try opening files that TCC only lets FDA apps read.
/// Opening them also makes DiskScout appear (switched off) in the Full Disk
/// Access list in System Settings.
public struct FullDiskAccessProbe: Sendable {
    /// Returns 0 if the file opened, otherwise the `errno` value.
    public typealias Opener = @Sendable (String) -> Int32

    public let probePaths: [String]
    private let opener: Opener

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        opener: @escaping Opener = FullDiskAccessProbe.posixOpen
    ) {
        let home = homeDirectory.path
        self.probePaths = [
            "\(home)/Library/Application Support/com.apple.TCC/TCC.db",
            "/Library/Application Support/com.apple.TCC/TCC.db",
            "\(home)/Library/Safari/Bookmarks.plist",
            "\(home)/Library/Safari/CloudTabs.db",
        ]
        self.opener = opener
    }

    public init(probePaths: [String], opener: @escaping Opener) {
        self.probePaths = probePaths
        self.opener = opener
    }

    public func check() -> FullDiskAccessStatus {
        for path in probePaths {
            switch opener(path) {
            case 0:
                return .granted
            case EPERM, EACCES:
                return .denied
            default:
                continue // ENOENT etc. — try the next probe
            }
        }
        return .undetermined
    }

    public static let posixOpen: Opener = { path in
        let fd = open(path, O_RDONLY | O_NONBLOCK)
        if fd >= 0 {
            close(fd)
            return 0
        }
        return errno
    }
}
