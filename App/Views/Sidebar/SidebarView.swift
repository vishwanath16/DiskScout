import DiskScoutCore
import SwiftUI

struct SidebarView: View {
    @Environment(NavigationModel.self) private var navigation
    @Environment(VolumesViewModel.self) private var volumes

    var body: some View {
        @Bindable var navigation = navigation

        List(selection: $navigation.selection) {
            Section {
                ForEach(SidebarItem.primaryItems, id: \.self) { item in
                    Label(item.title, systemImage: item.symbolName).tag(item)
                }
            }

            Section("Tools") {
                ForEach(SidebarItem.toolItems, id: \.self) { item in
                    Label(item.title, systemImage: item.symbolName).tag(item)
                }
            }

            Section("Volumes") {
                ForEach(volumes.visibleVolumes) { volume in
                    SidebarVolumeRow(volume: volume)
                        .tag(SidebarItem.volume(id: volume.id))
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 8) {
                AppearanceSwitcher()
                DonateButton()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
    }
}

/// Optional donation link next to the appearance switcher. It only opens the
/// page in the default browser; the app itself still makes no network requests.
private struct DonateButton: View {
    static let url = URL(string: "https://buymeacoffee.com/vishwanath")!
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            openURL(Self.url)
        } label: {
            Image(systemName: "cup.and.saucer.fill")
                .foregroundStyle(.brown)
        }
        .buttonStyle(.bordered)
        .fixedSize()
        .help("Buy me a coffee: support DiskScout (opens buymeacoffee.com in your browser)")
        .accessibilityLabel("Buy me a coffee")
    }
}

/// Light / Dark / System toggle pinned to the bottom of the sidebar.
private struct AppearanceSwitcher: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Picker("Appearance", selection: $settings.appearance) {
            ForEach(AppearanceMode.allCases) { mode in
                Image(systemName: mode.symbolName)
                    .help(mode.title)
                    .accessibilityLabel(mode.title)
                    .tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .help("Appearance: System, Light or Dark (⇧⌘L to switch)")
    }
}

private struct SidebarVolumeRow: View {
    @Environment(VolumesViewModel.self) private var volumes
    let volume: VolumeInfo

    var body: some View {
        HStack(spacing: 6) {
            Label {
                Text(volume.name).lineLimit(1)
            } icon: {
                Image(systemName: volume.kind.symbolName)
            }
            Spacer(minLength: 4)
            if volumes.ejectingIDs.contains(volume.id) {
                ProgressView().controlSize(.small)
            } else if volume.canEject {
                Button {
                    volumes.requestEject(volume)
                } label: {
                    Image(systemName: "eject.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Eject “\(volume.name)”")
                .accessibilityLabel("Eject \(volume.name)")
            }
        }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([volume.url]) }
            if volume.canEject {
                Button("Eject “\(volume.name)”") { volumes.requestEject(volume) }
            }
        }
    }
}
