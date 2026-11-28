import Foundation
import Testing
@testable import DiskScoutCore

private let installed = InstalledApps(apps: [
    InstalledApp(bundleID: "com.installed.App", name: "Installed", path: "/Applications/Installed.app"),
    InstalledApp(bundleID: "com.example.cachey", name: "Cachey", path: "/Applications/Cachey.app"),
    InstalledApp(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code",
                 path: "/Volumes/Softwares/Applications/Visual Studio Code.app", aliases: ["Code", "Electron"]),
    InstalledApp(bundleID: "com.docker.docker", name: "Docker", path: "/Applications/Docker.app"),
    InstalledApp(bundleID: "com.google.Chrome", name: "Google Chrome", path: "/Applications/Google Chrome.app"),
])

@Suite("Leftover detection")
struct LeftoverDetectorTests {
    let detector = LeftoverDetector(apps: installed, ownBundleID: "com.diskscout.DiskScout")
    let old = Date().addingTimeInterval(-200 * 86_400)
    let recent = Date().addingTimeInterval(-2 * 86_400)

    @Test(arguments: [
        ("com.installed.App", LeftoverDetector.Area.applicationSupport),
        ("com.installed.app", .containers),                       // case-insensitive
        ("com.installed.App.ShareExtension", .containers),        // extension of an installed app
        ("group.com.installed.App", .groupContainers),
        ("ABCDE12345.com.installed.App", .groupContainers),
        ("com.installed.App.savedState", .savedState),
        ("com.apple.Safari", .containers),                        // macOS
        ("group.com.apple.notes", .groupContainers),
        ("com.diskscout.DiskScout", .applicationSupport),         // DiskScout itself
    ])
    func notLeftovers(name: String, area: LeftoverDetector.Area) {
        #expect(!detector.verdict(folderName: name, area: area, lastModified: old).isLeftover, "\(name)")
    }

    @Test(arguments: [
        ("com.removed.App", LeftoverDetector.Area.applicationSupport),
        ("com.removed.App", .containers),
        ("group.com.removed.App", .groupContainers),
        ("ABCDE12345.com.removed.App", .groupContainers),
        ("com.removed.App.savedState", .savedState),
    ])
    func bundleIDLeftovers(name: String, area: LeftoverDetector.Area) {
        let verdict = detector.verdict(folderName: name, area: area, lastModified: recent)
        #expect(verdict.isLeftover, "\(name)")
        #expect(verdict.bundleID?.lowercased() == "com.removed.app")
    }

    @Test func sameDeveloperWarning() {
        let verdict = detector.verdict(folderName: "com.google.Drive", area: .containers, lastModified: old)
        #expect(verdict.isLeftover)
        #expect(verdict.reason.contains("Google Chrome"))
        let lone = detector.verdict(folderName: "com.removed.App", area: .containers, lastModified: old)
        #expect(!lone.reason.contains("Careful"))
    }

    @Test func plainNamesNeedToBeStaleAndUnmatched() {
        let v = { (name: String, date: Date?) in
            detector.verdict(folderName: name, area: .applicationSupport, lastModified: date).isLeftover
        }
        #expect(v("Blender", old))             // no such app, untouched for months
        #expect(!v("Blender", recent))         // recently used: maybe a CLI tool
        #expect(!v("Blender", nil))
        #expect(!v("Code", old))               // VS Code's folder (named after its internal name "Code")
        #expect(!v("cloud-code", old))         // VS Code extension data
        #expect(!v("Docker Desktop", old))     // contains an installed app's name
        #expect(!v("Google", old))             // vendor of an installed app
        #expect(!v("CrashReporter", old))      // macOS
        #expect(!v("homeenergyd", old))        // daemon
        #expect(!v("AB", old))                 // too short to judge
        // Plain names outside Application Support are never guessed at.
        #expect(!detector.verdict(folderName: "Blender", area: .containers, lastModified: old).isLeftover)
    }

    @Test func bundleIDParsing() {
        #expect(LeftoverDetector.bundleID(fromFolderName: "com.foo.Bar", area: .applicationSupport) == "com.foo.Bar")
        #expect(LeftoverDetector.bundleID(fromFolderName: "Foo Bar", area: .applicationSupport) == nil)
        #expect(LeftoverDetector.bundleID(fromFolderName: "foo.bar", area: .applicationSupport) == nil) // 2 parts
        #expect(LeftoverDetector.bundleID(fromFolderName: "default.store", area: .applicationSupport) == nil)
        #expect(LeftoverDetector.bundleID(fromFolderName: "com.foo.Bar.savedState", area: .savedState) == "com.foo.Bar")
        #expect(LeftoverDetector.bundleID(fromFolderName: "notes.txt", area: .savedState) == nil)
    }

    @Test func installedAppMatching() {
        #expect(installed.isInstalled(bundleID: "COM.DOCKER.DOCKER"))
        #expect(installed.isInstalled(bundleID: "com.google.Chrome.helper"))
        #expect(!installed.isInstalled(bundleID: "com.google.Drive"))
        #expect(installed.app(forBundleID: "com.google.Chrome.canary.helper")?.name == "Google Chrome")
    }
}

/// A fake home folder with one example of everything the junk scanner looks for.
private struct FakeHome {
    let root: URL
    let old = Date().addingTimeInterval(-300 * 86_400)

    init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("DSJunk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        root = canonicalURL(base)
        try file("Library/Caches/com.example.cachey/data.bin", 50_000)
        try file("Library/Caches/com.gone.tool/cache.db", 20_000)
        try file("Library/Caches/com.apple.something/x", 10_000)
        try FileManager.default.createDirectory(at: url("Library/Caches/empty"), withIntermediateDirectories: true)
        try file("Library/Logs/App/app.log", 30_000)
        try file("Library/Developer/Xcode/DerivedData/MyApp-bxkqzjnwflsdgaexkzbdbqyrmhmp/Build/x.o", 500_000)
        try file("Library/Developer/Xcode/Archives/2024-01-02/MyApp 2-1-24, 10.00.xcarchive/Info.plist", 200_000)
        try file("Library/Developer/Xcode/iOS DeviceSupport/17.2 (21C62)/Symbols/x", 300_000)
        try file("Downloads/Thing.dmg", 400_000)
        try file("Downloads/sub/Installer.pkg", 100_000)
        try file("Downloads/sub/deeper/hidden.pkg", 100_000)   // too deep
        try file("Downloads/notes.txt", 1_000)
        try file("Library/Application Support/com.installed.App/db", 200_000)
        try file("Library/Application Support/com.removed.App/db", 200_000)
        try file("Library/Application Support/OldThing/data", 200_000, date: old)
        try file("Library/Application Support/FreshThing/data", 200_000)
        try file("Library/Application Support/com.removed.Tiny/x", 100) // under 100 KB
        try file("Library/Containers/com.removed.App/Data/x", 150_000)
        try file("Library/Containers/com.apple.Notes/Data/x", 150_000)
    }

    func url(_ relative: String) -> URL { root.appendingPathComponent(relative) }

    func file(_ relative: String, _ size: Int, date: Date? = nil) throws {
        let target = url(relative)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: size).write(to: target)
        if let date {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: target.path)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: target.deletingLastPathComponent().path)
        }
    }

    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

@Suite("Junk scanner")
struct JunkScannerTests {
    private func scan(_ home: FakeHome) async -> [JunkCategoryID: JunkCategory] {
        var scanner = JunkScanner(home: home.root.path, apps: installed)
        scanner.simulatorProvider = {
            [SimulatorDevice(udid: "ABC-123", name: "iPhone 12", runtime: "iOS 15 0", dataPath: nil, availabilityError: "runtime profile not found")]
        }
        let categories = await scanner.scan()
        return Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
    }

    @Test func findsEachKindOfJunk() async throws {
        let home = try FakeHome()
        defer { home.cleanup() }
        let found = await scan(home)

        let caches = try #require(found[.userCaches])
        #expect(Set(caches.items.map(\.title)) == ["Cachey", "com.gone.tool", "com.apple.something"]) // empty folder skipped
        #expect(caches.items.first { $0.title == "com.gone.tool" }?.detail == "App not installed")
        #expect(caches.items.first { $0.title == "Cachey" }?.appPath == "/Applications/Cachey.app")
        #expect(caches.tier == .safe)

        #expect(found[.userLogs]?.items.map(\.title) == ["App"])
        #expect(found[.derivedData]?.items.map(\.title) == ["MyApp"])
        #expect(found[.xcodeArchives]?.items.map(\.title) == ["MyApp 2-1-24, 10.00"])
        #expect(found[.deviceSupport]?.items.map(\.title) == ["iOS 17.2 (21C62)"])
        #expect(Set(found[.oldInstallers]?.items.map(\.title) ?? []) == ["Thing.dmg", "Installer.pkg"])
        #expect(found[.unavailableSimulators]?.items.first?.simulatorUDID == "ABC-123")
        #expect(found[.unavailableSimulators]?.method == .deleteSimulators)
        #expect(found[.simulatorCaches] == nil) // nothing there → category omitted
    }

    @Test func leftoversAreConservative() async throws {
        let home = try FakeHome()
        defer { home.cleanup() }
        let leftovers = try #require(await scan(home)[.leftovers])
        let names = Set(leftovers.items.map(\.title))
        #expect(names == ["com.removed.App", "OldThing"])
        #expect(leftovers.items.filter { $0.title == "com.removed.App" }.count == 2) // App Support + Containers
        #expect(!names.contains("com.installed.App"))
        #expect(!names.contains("FreshThing"))       // used recently
        #expect(!names.contains("com.removed.Tiny")) // too small to bother
        #expect(!names.contains("com.apple.Notes"))
        #expect(leftovers.tier == .advanced)
        #expect(leftovers.items.allSatisfy { !$0.detail.isEmpty }) // every guess explains itself
    }

    @Test func derivedDataNames() {
        #expect(JunkScanner.projectName(fromDerivedData: "MyApp-bxkqzjnwflsdgaexkzbdbqyrmhmp") == "MyApp")
        #expect(JunkScanner.projectName(fromDerivedData: "ModuleCache.noindex") == "ModuleCache.noindex")
    }

    @Test func simctlJSONParsing() {
        let json = """
        {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-15-0":[
          {"udid":"U1","name":"iPhone 12","isAvailable":false,"dataPath":"/x/Devices/U1/data","availabilityError":"runtime profile not found"}
        ],"com.apple.CoreSimulator.SimRuntime.iOS-18-0":[
          {"udid":"U2","name":"iPhone 16","isAvailable":true,"dataPath":"/x/Devices/U2/data"}
        ]}}
        """
        let devices = Simulators.parse(Data(json.utf8))
        #expect(devices.map(\.udid) == ["U1"])
        #expect(devices.first?.runtime == "iOS 15 0")
        #expect(devices.first?.devicePath == "/x/Devices/U1")
    }

    @Test func rememberedAppsOnlyCountWhileTheirDriveIsAway() {
        let remembered = [
            InstalledApp(bundleID: "com.x.Gone", name: "Gone", path: "/Volumes/NotMounted-\(UUID())/Applications/Gone.app"),
            InstalledApp(bundleID: "com.x.Local", name: "Local", path: "/Applications/Local.app"),
        ]
        let kept = InstalledApps.rememberedStillRelevant(remembered)
        #expect(kept.map(\.name) == ["Gone"])
    }

    @Test func realInstalledAppsDiscovery() {
        let apps = InstalledApps.discover()
        #expect(apps.isInstalled(bundleID: "com.apple.Safari"))
        #expect(apps.apps.count > 5)
    }
}
