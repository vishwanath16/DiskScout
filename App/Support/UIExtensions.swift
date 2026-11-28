import AppKit
import DiskScoutCore
import SwiftUI

extension VolumeInfo.Kind {
    var symbolName: String {
        switch self {
        case .internalDisk: "internaldrive"
        case .external: "externaldrive"
        case .diskImage: "opticaldiscdrive"
        case .network: "server.rack"
        }
    }

    var label: String {
        switch self {
        case .internalDisk: "Internal"
        case .external: "External"
        case .diskImage: "Disk Image"
        case .network: "Network"
        }
    }
}

extension FileCategory {
    var tint: Color {
        switch self {
        case .images: .pink
        case .videos: .purple
        case .audio: .orange
        case .documents: .blue
        case .archives: .brown
        case .installers: .teal
        case .apps: .indigo
        case .other: .gray
        }
    }
}

/// The volume's real Finder icon (falls back to an SF Symbol for network mounts,
/// where fetching the icon can block on a slow server).
struct VolumeIcon: View {
    let volume: VolumeInfo
    var size: CGFloat = 40

    var body: some View {
        Group {
            if volume.kind == .network {
                Image(systemName: volume.kind.symbolName)
                    .font(.system(size: size * 0.6))
                    .foregroundStyle(.secondary)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: volume.url.path))
                    .resizable()
                    .interpolation(.high)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension View {
    /// The standard rounded "card" surface used across the dashboard.
    func cardBackground() -> some View {
        padding(16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
            )
    }
}
