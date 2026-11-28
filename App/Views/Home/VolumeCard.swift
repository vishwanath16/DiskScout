import DiskScoutCore
import SwiftUI

struct VolumeCard: View {
    @Environment(NavigationModel.self) private var navigation
    @Environment(VolumesViewModel.self) private var volumes
    let volume: VolumeInfo

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            UsageRing(fraction: volume.usedFraction)
                .frame(width: 84, height: 84)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    VolumeIcon(volume: volume, size: 22)
                    Text(volume.name)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text("\(volume.kind.label) · \(volume.fileSystem)\(volume.isReadOnly ? " · Read-only" : "")")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("\(ByteFormat.string(volume.usedBytes)) used of \(ByteFormat.string(volume.totalBytes))")
                    .font(.callout)
                    .monospacedDigit()
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(ByteFormat.string(volume.availableBytes)) free")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    if volume.purgeableBytes > 0 {
                        Text("includes \(ByteFormat.string(volume.purgeableBytes)) purgeable")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .monospacedDigit()
                            .help("Space macOS counts as free because it can delete caches, local snapshots, or downloaded iCloud copies when it needs room.")
                    }
                }

                HStack(spacing: 8) {
                    Button("Analyze") { navigation.showVolume(volume.id, autoScan: true) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    if volume.canEject {
                        if volumes.ejectingIDs.contains(volume.id) {
                            ProgressView().controlSize(.small)
                        } else {
                            Button {
                                volumes.requestEject(volume)
                            } label: {
                                Label("Eject", systemImage: "eject")
                            }
                            .controlSize(.small)
                            .help("Eject “\(volume.name)”")
                        }
                    }
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .cardBackground()
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([volume.url]) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(volume.url.path, forType: .string)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(volume.name), \(Int((volume.usedFraction * 100).rounded())) percent used")
    }
}

struct UsageRing: View {
    let fraction: Double
    var lineWidth: CGFloat = 10

    private var tint: Color {
        switch fraction {
        case 0.9...: .red
        case 0.75...: .orange
        default: .accentColor
        }
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int((fraction * 100).rounded()))%")
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .monospacedDigit()
        }
        .padding(lineWidth / 2)
        .animation(.easeOut(duration: 0.4), value: fraction)
        .accessibilityHidden(true)
    }
}
