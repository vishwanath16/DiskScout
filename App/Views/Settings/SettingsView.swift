import DiskScoutCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(PermissionsViewModel.self) private var permissions

    var body: some View {
        @Bindable var settings = settings

        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.symbolName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }
            Section("Volumes") {
                Toggle("Show mounted disk images", isOn: $settings.showDiskImages)
                Toggle("Show network volumes", isOn: $settings.showNetworkVolumes)
                Text("Scanning network volumes can be slow.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Permissions") {
                LabeledContent("Full Disk Access") {
                    HStack {
                        Text(permissions.isGranted ? "On" : "Off")
                            .foregroundStyle(permissions.isGranted ? .green : .orange)
                        Button("Manage…") { permissions.presentOnboarding() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize()
        .onAppear { permissions.check() }
    }
}
