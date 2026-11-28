import DiskScoutCore
import SwiftUI

struct OnboardingView: View {
    @Environment(PermissionsViewModel.self) private var permissions

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Image(systemName: "externaldrive.badge.checkmark")
                    .font(.system(size: 38))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Give DiskScout Full Disk Access").font(.title2.weight(.semibold))
                    Text("So it can see everything that’s using your storage.")
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                reason("folder.badge.questionmark",
                       "Accurate sizes",
                       "macOS hides folders like Mail, Messages, Safari and app containers from apps without this permission. Those are often where the space went.")
                reason("externaldrive",
                       "External drives without repeated prompts",
                       "Without it, macOS asks separately the first time DiskScout reads each removable drive.")
                reason("hand.raised",
                       "Stays on your Mac",
                       "DiskScout only reads file names, sizes and dates. Nothing is uploaded. File contents are read only when you run the duplicate finder.")
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("How to turn it on").font(.headline)
                step(1, "Click **Open System Settings**.")
                step(2, "Switch on **DiskScout** in the list. If it’s missing, click **+** and choose the DiskScout app.")
                step(3, "Come back here. The status below updates automatically.")
            }

            statusRow

            HStack {
                if permissions.isGranted {
                    Spacer()
                    Button("Done") { permissions.dismissOnboarding() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Continue Without Access") { permissions.dismissOnboarding() }
                    Spacer()
                    if permissions.didOpenSystemSettings {
                        Button("Relaunch DiskScout") { permissions.relaunch() }
                            .help("Some changes only take effect after the app restarts.")
                    }
                    Button("Open System Settings") { permissions.openFullDiskAccessSettings() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(28)
        .frame(width: 540)
        .interactiveDismissDisabled()
    }

    @ViewBuilder
    private var statusRow: some View {
        HStack(spacing: 8) {
            switch permissions.fullDiskAccess {
            case .granted:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Full Disk Access is on.")
            case .denied:
                Image(systemName: "xmark.circle.fill").foregroundStyle(.orange)
                Text(permissions.didOpenSystemSettings
                     ? "Not detected yet. If you’ve switched it on, try Relaunch."
                     : "Full Disk Access is off.")
            case .undetermined:
                Image(systemName: "questionmark.circle.fill").foregroundStyle(.secondary)
                Text("Couldn’t determine access status.")
            }
        }
        .font(.callout)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .animation(.default, value: permissions.fullDiskAccess)
    }

    private func reason(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .frame(width: 22)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number).").monospacedDigit().foregroundStyle(.secondary)
            Text(text)
        }
        .font(.callout)
    }
}
