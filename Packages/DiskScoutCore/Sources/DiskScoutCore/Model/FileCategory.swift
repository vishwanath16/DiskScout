import Foundation

/// The buckets DiskScout sorts files into. Classification rules arrive with the
/// scanner in Phase 2.
public enum FileCategory: String, CaseIterable, Sendable, Codable, Identifiable {
    case images
    case videos
    case audio
    case documents
    case archives
    case installers
    case apps
    case other

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .images: "Images"
        case .videos: "Videos"
        case .audio: "Audio"
        case .documents: "Documents"
        case .archives: "Archives"
        case .installers: "Installers"
        case .apps: "Apps"
        case .other: "Other"
        }
    }

    /// SF Symbol name.
    public var symbolName: String {
        switch self {
        case .images: "photo"
        case .videos: "film"
        case .audio: "music.note"
        case .documents: "doc.text"
        case .archives: "archivebox"
        case .installers: "shippingbox"
        case .apps: "app.badge"
        case .other: "questionmark.folder"
        }
    }

    /// Categories shown as tiles on the Home dashboard.
    public static let dashboardTiles: [FileCategory] = [
        .images, .videos, .audio, .documents, .archives, .installers, .apps,
    ]
}
