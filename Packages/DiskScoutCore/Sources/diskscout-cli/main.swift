import DiskScoutCore
import Foundation

// diskscout-cli — exercise the DiskScout engine from the terminal.
//
//   diskscout-cli scan PATH [--threads N] [--reader bulk|fm] [--top N] [--cache] [--du]
//
// Read-only: it never modifies, moves or deletes anything.

func usage() -> Never {
    let text = """
    usage: diskscout-cli scan PATH [options]
           diskscout-cli new [DAYS]   (New Files feed, default 7 days)
           diskscout-cli dupes PATH [MIN_MB]   (duplicate finder, default 1 MB)
           diskscout-cli junk                  (junk & cache report)

    options:
      --threads N     directory-reading threads (default \(ScanOptions.defaultThreadCount))
      --reader NAME   bulk (getattrlistbulk, default) or fm (FileManager, slower reference)
      --top N         how many largest items/files to list (default 15)
      --cache         save the scan to a temp file, reload it, and report timings
      --du            also run `du -skx PATH` and compare totals
      --skipped N     how many skipped folders to list (default 10)
      --bench-queries time typical file-list queries on the result
      --no-clones     don't ask APFS for clone info (faster, may double-count clones)
    """
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(2)
}

struct Arguments {
    var path = ""
    var threads: Int?
    var reader = "bulk"
    var top = 15
    var cache = false
    var du = false
    var skipped = 10
    var clones = true
    var benchQueries = false

    init(_ argv: [String]) {
        var args = argv.dropFirst()
        guard args.first == "scan" else { usage() }
        args = args.dropFirst()
        while let arg = args.first {
            args = args.dropFirst()
            func value() -> String {
                guard let v = args.first else { usage() }
                args = args.dropFirst()
                return v
            }
            switch arg {
            case "--threads": threads = Int(value()) ?? { usage() }()
            case "--reader": reader = value()
            case "--top": top = Int(value()) ?? 15
            case "--cache": cache = true
            case "--du": du = true
            case "--no-clones": clones = false
            case "--bench-queries": benchQueries = true
            case "--skipped": skipped = Int(value()) ?? 10
            case "-h", "--help": usage()
            default:
                if arg.hasPrefix("-") || !path.isEmpty { usage() }
                path = arg
            }
        }
        if path.isEmpty { usage() }
    }
}

func bytes(_ value: Int64) -> String {
    "\(ByteFormat.string(value)) (\(value.formatted()) bytes)"
}

func pad(_ s: String, _ width: Int) -> String {
    s.count >= width ? s : String(repeating: " ", count: width - s.count) + s
}

func peakMemory() -> Int64 {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Int64(usage.ru_maxrss) // bytes on macOS
}

func runDu(_ path: String) -> Int64? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
    process.arguments = ["-skx", path]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self)
    guard let kb = text.split(separator: "\t").first.flatMap({ Int64($0) }) else { return nil }
    return kb * 1024
}

// diskscout-cli new [DAYS] — print the New Files feed (Spotlight-indexed locations).
if CommandLine.arguments.dropFirst().first == "new" {
    let days = CommandLine.arguments.dropFirst(2).first.flatMap(Double.init) ?? 7
    let volumes = VolumeService().currentVolumes().filter { !$0.isRoot }
        .map { FeedRules.Volume(path: $0.url.path, name: $0.name) }
    let rules = FeedRules.current(volumes: volumes)
    let since = Date().addingTimeInterval(-days * 86_400)
    let scopes = rules.spotlightScopes()
    let start = Date()
    var items = FeedSources.spotlight(since: since, scopes: scopes, rules: rules)
    for folder in rules.knownFolders {
        items += await FeedSources.scanFolder(folder.path, since: since, rules: rules)
    }
    let elapsed = Date().timeIntervalSince(start)
    print("New files in the last \(Int(days)) days: \(items.count) (\(String(format: "%.0f", elapsed * 1000)) ms)")
    print("Screenshots folder: \(rules.screenshotsFolder); app folders: \(rules.knownFolders.map(\.source.title))\n")
    for section in FeedGrouping.sections(for: items, rules: rules) {
        print(section.bucket.title.uppercased())
        for group in section.groups.prefix(12) {
            print("  \(group.title.padding(toLength: 52, withPad: " ", startingAt: 0)) \(ByteFormat.string(group.totalBytes))")
        }
        if section.groups.count > 12 { print("  … \(section.groups.count - 12) more groups") }
    }
    exit(0)
}

// diskscout-cli dupes PATH [MIN_MB] — duplicate finder (read-only).
if CommandLine.arguments.dropFirst().first == "dupes" {
    let args = Array(CommandLine.arguments.dropFirst(2))
    guard let path = args.first else { usage() }
    let minMB = args.dropFirst().first.flatMap(Double.init) ?? 1
    let t0 = Date()
    let tree = try await Scanner().scan(URL(fileURLWithPath: path))
    let t1 = Date()
    let options = DuplicateOptions(minimumSize: Int64(minMB * 1_000_000))
    let candidates = DuplicateFinder.candidates(in: tree, options: options)
    let progress = DuplicateProgress()
    let report = try await DuplicateFinder().findDuplicates(in: candidates, progress: progress)
    print("Scan: \(String(format: "%.1f", t1.timeIntervalSince(t0))) s · \(tree.stats.files.formatted()) files")
    print("Duplicates ≥ \(minMB) MB: \(String(format: "%.1f", report.duration)) s · \(candidates.count.formatted()) same-size candidates · \(report.filesHashed.formatted()) quick-hashed · \(ByteFormat.string(report.bytesHashed)) fully hashed · \(report.unreadableFiles) unreadable")
    print("\(report.groups.count.formatted()) groups · \(report.duplicateFileCount.formatted()) extra copies · \(ByteFormat.string(report.wastedBytes)) reclaimable\n")
    for group in report.groups.prefix(12) {
        let clones = group.files.filter(\.isClone).count
        print("  \(ByteFormat.string(group.wastedBytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(group.files.count)× \(group.files[0].name)\(clones > 0 ? "  (\(clones) APFS clones)" : "")")
    }
    exit(0)
}

// diskscout-cli junk — junk & cache report (read-only).
if CommandLine.arguments.dropFirst().first == "junk" {
    let t0 = Date()
    let apps = InstalledApps.discover()
    let t1 = Date()
    let categories = await JunkScanner(apps: apps).scan()
    print("Installed apps found: \(apps.apps.count) (\(String(format: "%.1f", t1.timeIntervalSince(t0))) s); junk scan \(String(format: "%.1f", Date().timeIntervalSince(t1))) s\n")
    for category in categories {
        print("[\(category.tier.title)] \(category.title): \(ByteFormat.string(category.totalBytes)) in \(category.items.count) items")
        for item in category.items.prefix(category.id == .leftovers ? 40 : 6) {
            print("    \(ByteFormat.string(item.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(item.title)\(item.detail.isEmpty ? "" : "  — \(item.detail)")")
        }
    }
    exit(0)
}

let arguments = Arguments(CommandLine.arguments)
let reader: any DirectoryReader = arguments.reader == "fm" ? FileManagerReader() : BulkAttributeReader(cloneTracking: arguments.clones)
let scanner = Scanner(reader: reader, options: ScanOptions(threadCount: arguments.threads))
let progress = ScanProgress()
let isTTY = isatty(STDERR_FILENO) != 0

FileHandle.standardError.write(Data("Scanning \(arguments.path) with \(scanner.options.threadCount) threads (\(arguments.reader))…\n".utf8))

let ticker = Task {
    while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(250))
        guard isTTY else { continue }
        let s = progress.snapshot
        let line = "\r\u{1B}[K  \(s.files.formatted()) files · \(s.directories.formatted()) folders · \(ByteFormat.string(s.bytes)) · \(String(format: "%.1f", s.elapsed)) s"
        FileHandle.standardError.write(Data(line.utf8))
    }
}

let tree: FileTree
do {
    tree = try await scanner.scan(URL(fileURLWithPath: arguments.path), progress: progress)
} catch {
    ticker.cancel()
    FileHandle.standardError.write(Data("\nerror: \(error.localizedDescription)\n".utf8))
    exit(1)
}
ticker.cancel()
if isTTY { FileHandle.standardError.write(Data("\r\u{1B}[K".utf8)) }

let stats = tree.stats
let seconds = stats.duration
print("""

Scanned \(tree.rootPath)
  Time:              \(String(format: "%.2f", seconds)) s  (\(Int(Double(stats.files) / max(seconds, 0.001)).formatted()) files/s, \(stats.threadCount) threads, \(stats.readerName))
  Files:             \(stats.files.formatted())
  Folders:           \(stats.directories.formatted())
  Packages:          \(stats.packages.formatted())  (counted as single items)
  Symlinks:          \(stats.symlinks.formatted())  (not followed)
  Size on disk:      \(bytes(tree.totalSize))
  Logical size:      \(bytes(tree.totalLogicalSize))
  Hard links:        \(stats.hardLinkDuplicates.formatted()) duplicate links counted once
  APFS clones:       \(stats.cloneFiles.formatted()) clone files, \(ByteFormat.string(stats.cloneSharedBytes)) shared space counted once
  Mount points:      \(stats.mountPointsSkipped.formatted()) skipped (other volumes)
  Cloud folders:     \(stats.datalessDirectoriesSkipped.formatted()) not-downloaded folders left closed
  Skipped folders:   \(stats.skippedDirectoryCount.formatted())
  Tree items:        \(tree.count.formatted())
  Peak memory:       \(ByteFormat.string(peakMemory()))
""")

if !stats.skippedDirectories.isEmpty, arguments.skipped > 0 {
    print("\nSkipped folders (first \(min(arguments.skipped, stats.skippedDirectories.count))):")
    for skipped in stats.skippedDirectories.prefix(arguments.skipped) {
        print("  \(skipped.path)  — \(skipped.reason)")
    }
}

print("\nLargest items in \(tree.rootPath):")
for index in tree.largestChildren(of: FileTree.root, limit: arguments.top) {
    let node = tree[index]
    let suffix = node.kind == .directory ? "/" : ""
    print("  \(pad(ByteFormat.string(node.size), 10))  \(tree.name(of: index))\(suffix)")
}

print("\nLargest files:")
for index in tree.largeItems(minimumSize: 1, limit: arguments.top) {
    print("  \(pad(ByteFormat.string(tree[index].size), 10))  \(tree.path(of: index))")
}

print("\nCategories:")
for category in FileCategory.allCases {
    let total = tree.categoryTotals[category] ?? CategoryTotal()
    print("  \(category.displayName.padding(toLength: 11, withPad: " ", startingAt: 0)) \(pad(ByteFormat.string(total.bytes), 10))  \(total.count.formatted()) items")
}

if arguments.cache {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("diskscout-cli-\(getpid())")
    let store = ScanStore(directory: folder)
    defer { try? FileManager.default.removeItem(at: folder) }
    let t0 = Date()
    try store.save(tree, key: "cli")
    let t1 = Date()
    let loaded = try store.load(key: "cli")
    let t2 = Date()
    let fileSize = (try? FileManager.default.attributesOfItem(atPath: store.fileURL(forKey: "cli").path)[.size] as? Int64) ?? 0
    let same = loaded.map { $0.count == tree.count && $0.totalSize == tree.totalSize } ?? false
    print("""

    Cache round-trip:
      Saved:   \(ByteFormat.string(fileSize)) in \(String(format: "%.0f", t1.timeIntervalSince(t0) * 1000)) ms
      Loaded:  in \(String(format: "%.0f", t2.timeIntervalSince(t1) * 1000)) ms — \(same ? "identical" : "MISMATCH")
    """)
}

if arguments.du {
    FileHandle.standardError.write(Data("\nRunning du -skx (may take a while)…\n".utf8))
    if let duBytes = runDu(tree.rootPath) {
        let diff = tree.totalSize - duBytes
        let pct = duBytes > 0 ? Double(diff) / Double(duBytes) * 100 : 0
        print("""

        Compared with du -skx:
          du:          \(bytes(duBytes))
          DiskScout:   \(bytes(tree.totalSize))
          Difference:  \(ByteFormat.string(abs(diff))) \(diff >= 0 ? "more" : "less") (\(String(format: "%+.2f", pct))%)
          (du stays on one device and counts folder metadata; DiskScout follows firmlinks,
           counts APFS clones once, and skips unreadable folders — small differences are expected.)
        """)
    } else {
        print("\n(du failed)")
    }
}

if arguments.benchQueries {
    func time(_ label: String, _ body: () -> QueryResult) {
        let start = Date()
        let result = body()
        let ms = Date().timeIntervalSince(start) * 1000
        print("  \(label.padding(toLength: 44, withPad: " ", startingAt: 0)) \(pad(String(format: "%.0f ms", ms), 8))  \(result.matchCount.formatted()) matches")
    }
    print("\nQuery timings (\(tree.count.formatted()) items):")
    var large = FileFilter(); large.minSize = 100_000_000
    time("Large files ≥ 100 MB, by size") { FileQuery(source: .subtree(of: 0), filter: large).run(on: tree) }
    var recent = FileFilter(); recent.since = Date().addingTimeInterval(-30 * 86400)
    time("Created in last 30 days, by date") { FileQuery(source: .subtree(of: 0), filter: recent, sort: .created).run(on: tree) }
    var search = FileFilter(); search.nameContains = "report"
    time("Name contains \"report\"") { FileQuery(source: .subtree(of: 0), filter: search).run(on: tree) }
    var images = FileFilter(); images.categories = [.images]
    time("All images, by size") { FileQuery(source: .subtree(of: 0), filter: images).run(on: tree) }
    time("All files, by size") { FileQuery(source: .subtree(of: 0)).run(on: tree) }
    time("All files, by name") { FileQuery(source: .subtree(of: 0), sort: .name, ascending: true).run(on: tree) }
    time("Root children, by size") { FileQuery(source: .children(of: 0)).run(on: tree) }
    do {
        let start = Date()
        let layout = Sunburst.layout(tree: tree, center: FileTree.root)
        let ms = Date().timeIntervalSince(start) * 1000
        print("  \("Storage map layout (root, 5 rings)".padding(toLength: 44, withPad: " ", startingAt: 0)) \(pad(String(format: "%.0f ms", ms), 8))  \(layout.arcs.count.formatted()) arcs")
    }
    var edits = TreeEdits()
    for i in tree.largeItems(minimumSize: 50_000_000).prefix(200) { edits.remove(i, in: tree) }
    time("All files by size, with 200 trashed items") { FileQuery(source: .subtree(of: 0)).run(on: tree, edits: edits) }
}
