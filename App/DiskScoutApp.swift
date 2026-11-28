import DiskScoutCore
import SwiftUI

/// Owns the app-lifetime view models and wires their dependencies.
@MainActor
final class AppModels {
    let settings: AppSettings
    let navigation: NavigationModel
    let volumes: VolumesViewModel
    let permissions: PermissionsViewModel
    let analysis: AnalysisStore
    let newFiles: NewFilesViewModel
    let junk: JunkModel

    init() {
        settings = AppSettings()
        navigation = NavigationModel()
        volumes = VolumesViewModel(settings: settings)
        permissions = PermissionsViewModel()
        analysis = AnalysisStore()
        newFiles = NewFilesViewModel()
        junk = JunkModel()
        junk.analysis = analysis
        analysis.onDiskChanged = { [volumes] in Task { await volumes.refresh() } }
    }
}

@main
struct DiskScoutApp: App {
    @State private var models = AppModels()

    var body: some Scene {
        Window("DiskScout", id: "main") {
            RootView()
                .environment(models.settings)
                .environment(models.navigation)
                .environment(models.volumes)
                .environment(models.permissions)
                .environment(models.analysis)
                .environment(models.newFiles)
                .environment(models.junk)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1240, height: 800)
        .commands {
            AppCommands(volumes: models.volumes, permissions: models.permissions, navigation: models.navigation,
                        settings: models.settings)
        }

        Settings {
            SettingsView()
                .environment(models.settings)
                .environment(models.permissions)
        }

        Window("Keyboard Shortcuts", id: "shortcuts") {
            ShortcutsView()
        }
        .windowResizability(.contentSize)
    }
}

struct AppCommands: Commands {
    let volumes: VolumesViewModel
    let permissions: PermissionsViewModel
    let navigation: NavigationModel
    let settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("DiskScout Keyboard Shortcuts") { openWindow(id: "shortcuts") }
                .keyboardShortcut("/", modifiers: .command)
        }
        CommandGroup(after: .appSettings) {
            Button("Full Disk Access…") { permissions.presentOnboarding() }
        }
        CommandGroup(after: .textEditing) {
            Button("Find…") { navigation.requestFind() }
                .keyboardShortcut("f", modifiers: .command)
        }
        CommandGroup(after: .sidebar) {
            Menu("Appearance") {
                ForEach(AppearanceMode.allCases) { mode in
                    Toggle(mode.title, isOn: Binding(
                        get: { settings.appearance == mode },
                        set: { if $0 { settings.appearance = mode } }
                    ))
                }
                Divider()
                Button("Switch Appearance") { settings.cycleAppearance() }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
            }
            Divider()
            Button("Refresh Volumes") { Task { await volumes.refresh() } }
                .keyboardShortcut("r", modifiers: .command)
            Divider()
            ForEach(Array((SidebarItem.primaryItems + SidebarItem.toolItems).enumerated()), id: \.element) { index, item in
                Button(item.title) { navigation.selection = item }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
        }
    }
}
