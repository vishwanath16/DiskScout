import Foundation
import Testing
@testable import DiskScoutCore

private let rules = FeedRules(
    homeDirectory: "/Users/alex",
    screenshotsFolder: "/Users/alex/Desktop",
    knownFolders: [.init(path: "/Users/alex/Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Message/Media",
                         source: FeedRules.whatsApp)],
    volumes: [.init(path: "/Volumes/USB", name: "USB")]
)

@Suite("New Files rules")
struct FeedRulesTests {
    @Test(arguments: [
        "/Users/alex/Downloads/movie.mp4",
        "/Users/alex/Desktop/Screenshot 2026-11-28 at 10.00.00.png",
        "/Users/alex/Documents/Taxes/2026.pdf",
        "/Users/alex/Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Message/Media/x/IMG_1.jpg",
        "/Users/alex/Library/Mobile Documents/com~apple~CloudDocs/Notes.pages",
        "/Users/alex/Library/CloudStorage/Dropbox/photo.jpg",
        "/Applications/Xcode.app",
        "/Applications/Utilities/Thing.app",
        "/Volumes/USB/DCIM/100/IMG_0001.HEIC",
        "/Users/Shared/installer.pkg",
    ])
    func included(path: String) {
        #expect(rules.includes(path), "\(path) should be in the feed")
    }

    @Test(arguments: [
        "/Users/alex/Library/Application Support/Code/state.json",
        "/Users/alex/Library/Caches/x",
        "/Users/alex/.cache/pip/wheel",
        "/Users/alex/Documents/app/node_modules/react/index.js",
        "/Users/alex/Documents/app/.git/objects/ab/cdef",
        "/Applications/Xcode.app/Contents/Info.plist",
        "/Users/alex/Pictures/Photos Library.photoslibrary/originals/1.heic",
        "/Library/Frameworks/Python.framework/x",
        "/System/Library/foo",
        "/private/var/log/x",
        "/Users/alex",
        "/Volumes/USB",
        "/Volumes/USB/.Trashes/501/old.mov",
    ])
    func excluded(path: String) {
        #expect(!rules.includes(path), "\(path) should be hidden")
    }

    @Test func developerFoldersCanBeShown() {
        var relaxed = rules
        relaxed.hidesDeveloperFolders = false
        #expect(relaxed.includes("/Users/alex/Documents/app/node_modules/react/index.js"))
        #expect(!relaxed.includes("/Users/alex/Documents/app/.git/HEAD")) // hidden folders stay hidden
    }

    @Test(arguments: [
        ("/Users/alex/Desktop/Screenshot 2026-11-28 at 10.00.00.png", "Screenshots"),
        ("/Users/alex/Desktop/notes.txt", "Desktop"),
        ("/Users/alex/Downloads/a/b/c.zip", "Downloads"),
        ("/Users/alex/Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Message/Media/x/IMG_1.jpg", "WhatsApp"),
        ("/Users/alex/Library/Mobile Documents/com~apple~CloudDocs/a.pdf", "iCloud Drive"),
        ("/Users/alex/Library/CloudStorage/GoogleDrive-alex@example.com/My Drive/x.doc", "GoogleDrive"),
        ("/Applications/Xcode.app", "Applications"),
        ("/Users/alex/Projects/site/index.html", "Projects"),
        ("/Volumes/USB/DCIM/100/IMG_0001.HEIC", "USB › DCIM"),
        ("/Volumes/USB/movie.mov", "USB"),
    ])
    func sources(path: String, title: String) {
        #expect(rules.source(for: path).title == title)
    }
}

@Suite("New Files grouping")
struct FeedGroupingTests {
    // Fixed "now": Saturday 28 Nov 2026, 15:00 local time.
    let calendar = Calendar.current
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 28, hour: 15))! }

    private func item(_ path: String, minutesAgo: Double, category: FileCategory = .images, size: Int64 = 100) -> FeedItem {
        FeedItem(path: path, size: size, date: now.addingTimeInterval(-minutesAgo * 60), category: category)
    }

    @Test func buckets() {
        #expect(FeedGrouping.bucket(for: now.addingTimeInterval(-60), now: now) == .momentAgo)
        #expect(FeedGrouping.bucket(for: now.addingTimeInterval(60), now: now) == .momentAgo) // clock skew
        #expect(FeedGrouping.bucket(for: now.addingTimeInterval(-3 * 3600), now: now) == .today)
        #expect(FeedGrouping.bucket(for: now.addingTimeInterval(-20 * 3600), now: now) == .yesterday)
        #expect(FeedGrouping.bucket(for: now.addingTimeInterval(-4 * 86_400), now: now) == .thisWeek)
        #expect(FeedGrouping.bucket(for: now.addingTimeInterval(-10 * 86_400), now: now) == .older)
    }

    @Test func groupsByBucketThenSource() {
        let items = [
            item("/Users/alex/Desktop/Screenshot 1.png", minutesAgo: 2),
            item("/Users/alex/Desktop/Screenshot 2.png", minutesAgo: 5),
            item("/Users/alex/Downloads/a.zip", minutesAgo: 120, category: .archives),
            item("/Users/alex/Downloads/b.pdf", minutesAgo: 180, category: .documents),
            item("/Users/alex/Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Message/Media/v.mp4",
                 minutesAgo: 60 * 24, category: .videos),
        ]
        let sections = FeedGrouping.sections(for: items, rules: rules, now: now)
        #expect(sections.map(\.bucket) == [.momentAgo, .today, .yesterday])
        #expect(sections[0].groups.map(\.title) == ["2 images from Screenshots"])
        #expect(sections[0].groups[0].items.first?.name == "Screenshot 1.png") // newest first
        #expect(sections[1].groups.map(\.title) == ["2 files from Downloads"])
        #expect(sections[1].groups[0].totalBytes == 200)
        #expect(sections[2].groups.map(\.title) == ["1 video from WhatsApp"])
    }
}

@Suite("New Files sources")
struct FeedSourceTests {
    @Test func itemFromPathAndPackageRoot() throws {
        let fixture = try FixtureTree(includeClone: false)
        defer { fixture.cleanup() }
        let local = FeedRules(homeDirectory: fixture.root.path)
        let since = Date().addingTimeInterval(-3600)

        let jpg = try #require(FeedSources.item(atPath: fixture.url("sub/b.jpg").path, since: since, rules: local))
        #expect(jpg.category == .images)
        #expect(jpg.size == fixture.allocated("sub/b.jpg"))
        #expect(abs(jpg.date.timeIntervalSinceNow) < 300)

        // A file inside a package reports the package.
        let app = try #require(FeedSources.item(atPath: fixture.url("Foo.app/Contents/MacOS/foo").path, since: since, rules: local))
        #expect(app.path == fixture.url("Foo.app").path)
        #expect(app.isPackage)
        #expect(app.category == .apps)
        #expect(app.size > 20_000)

        // Folders, symlinks, missing files and old files are not items.
        #expect(FeedSources.item(atPath: fixture.url("sub").path, since: since, rules: local) == nil)
        #expect(FeedSources.item(atPath: fixture.url("link_to_sub").path, since: since, rules: local) == nil)
        #expect(FeedSources.item(atPath: fixture.url("missing.txt").path, since: since, rules: local) == nil)
        #expect(FeedSources.item(atPath: fixture.url("a.txt").path, since: Date().addingTimeInterval(3600), rules: local) == nil)
    }

    @Test func fromScanTree() async throws {
        let fixture = try FixtureTree(includeClone: false)
        defer { fixture.cleanup() }
        let tree = try await Scanner().scan(fixture.root)
        let local = FeedRules(homeDirectory: fixture.root.path)
        let items = FeedSources.fromTree(tree, since: Date().addingTimeInterval(-3600), rules: local)
        #expect(Set(items.map(\.name)) == ["a.txt", "b.jpg", "c.mp4", "hard1.bin", "hard2.bin", "orig.bin", "Foo.app", "sparse.img"])
        #expect(FeedSources.fromTree(tree, since: Date().addingTimeInterval(3600), rules: local).isEmpty)
    }

    @Test func scanEventIDIsRecordedAndCached() async throws {
        let fixture = try FixtureTree(includeClone: false)
        defer { fixture.cleanup() }
        let before = FileEventWatcher.currentEventID
        let tree = try await Scanner().scan(fixture.root)
        let eventID = try #require(tree.eventID)
        #expect(eventID >= before)

        let store = ScanStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("DSFeed-\(UUID())"))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try store.save(tree, key: "k")
        #expect(try store.load(key: "k")?.eventID == eventID)
    }

    @Test func spotlightQueryRunsWithoutCrashing() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let items = FeedSources.spotlight(since: Date().addingTimeInterval(-86_400), scopes: [home],
                                          rules: FeedRules(homeDirectory: PathGuard.canonical(home)), limit: 50)
        #expect(items.count <= 50)
        #expect(items.allSatisfy { !$0.path.contains("/Library/Caches/") })
    }
}

@Suite("File events", .serialized)
struct FileEventWatcherTests {
    final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [FileEventWatcher.Event] = []
        func add(_ new: [FileEventWatcher.Event]) { lock.withLock { events += new } }
        var all: [FileEventWatcher.Event] { lock.withLock { events } }
    }

    private func waitFor(_ collector: Collector, _ condition: ([FileEventWatcher.Event]) -> Bool) async -> Bool {
        for _ in 0..<60 {
            if condition(collector.all) { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition(collector.all)
    }

    @Test func reportsCreatedAndRemovedFiles() async throws {
        let fixture = try FixtureTree(includeClone: false)
        defer { fixture.cleanup() }
        let collector = Collector()
        let watcher = FileEventWatcher(paths: [fixture.root.path], latency: 0.1) { collector.add($0) }
        #expect(watcher.start())
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(300))

        let newFile = fixture.url("sub/new-photo.jpg")
        try Data(count: 1000).write(to: newFile)
        #expect(await waitFor(collector) { $0.contains { $0.path == newFile.path && $0.isCreated && $0.isFile } })

        try FileManager.default.removeItem(at: newFile)
        #expect(await waitFor(collector) { $0.contains { $0.path == newFile.path && $0.isRemoved } })
    }

    @Test func replaysHistorySinceAnEventID() async throws {
        let fixture = try FixtureTree(includeClone: false)
        defer { fixture.cleanup() }
        let since = FileEventWatcher.currentEventID
        let file = fixture.url("made-while-not-watching.pdf")
        try Data(count: 10).write(to: file)
        try await Task.sleep(for: .seconds(1.5)) // let fseventsd record it

        let collector = Collector()
        let watcher = FileEventWatcher(paths: [fixture.root.path], since: since, latency: 0.1) { collector.add($0) }
        #expect(watcher.start())
        defer { watcher.stop() }
        #expect(await waitFor(collector) { $0.contains(where: \.isHistoryDone) })
        #expect(collector.all.contains { $0.path == file.path && $0.isCreated })
    }
}
