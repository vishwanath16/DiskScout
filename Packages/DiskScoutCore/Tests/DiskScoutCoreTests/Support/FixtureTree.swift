import Darwin
import Foundation

/// Builds a small folder hierarchy in a temp directory that exercises every
/// scanner rule. Always call `cleanup()`.
///
///   root/
///     a.txt              10 000 bytes
///     sub/b.jpg           5 000 bytes
///     sub/deeper/c.mp4        2 bytes
///     hard1.bin + hard2.bin   8 192 bytes, hard links to each other
///     orig.bin + clone.bin    1 MiB, APFS clone pair
///     link_to_sub -> sub      symlink (must not be followed)
///     Foo.app/Contents/{MacOS/foo, Info.plist}   package
///     sparse.img              100 MiB logical, ~0 allocated
///     locked/inside.txt       (when `includeLocked`) folder with mode 000
/// `realpath(3)`. Unlike `URL.resolvingSymlinksInPath()`, keeps the `/private`
/// prefix (`/private/var/...`), which is what the scanner reports.
func canonicalURL(_ url: URL) -> URL {
    guard let resolved = realpath(url.path, nil) else { return url }
    defer { free(resolved) }
    return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
}

struct FixtureTree {
    let root: URL
    let includeLocked: Bool

    init(includeLocked: Bool = false, includeClone: Bool = true) throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskScoutFixture-\(UUID().uuidString)", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        root = canonicalURL(base)
        self.includeLocked = includeLocked
        try fm.createDirectory(at: root.appendingPathComponent("sub/deeper"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("Foo.app/Contents/MacOS"), withIntermediateDirectories: true)

        try write("a.txt", count: 10_000)
        try write("sub/b.jpg", count: 5_000)
        try write("sub/deeper/c.mp4", count: 2)
        try write("hard1.bin", count: 8_192)
        try fm.linkItem(at: url("hard1.bin"), to: url("hard2.bin"))
        try write("orig.bin", count: 1_048_576)
        if includeClone {
            guard clonefile(url("orig.bin").path, url("clone.bin").path, 0) == 0 else {
                throw FixtureError("clonefile failed: \(String(cString: strerror(errno)))")
            }
        }
        try fm.createSymbolicLink(atPath: url("link_to_sub").path, withDestinationPath: "sub")
        try write("Foo.app/Contents/MacOS/foo", count: 20_000)
        try write("Foo.app/Contents/Info.plist", count: 100)

        let sparse = url("sparse.img")
        fm.createFile(atPath: sparse.path, contents: nil)
        let handle = try FileHandle(forWritingTo: sparse)
        try handle.truncate(atOffset: 100 * 1_048_576)
        try handle.close()

        if includeLocked {
            try fm.createDirectory(at: url("locked"), withIntermediateDirectories: true)
            try write("locked/inside.txt", count: 4_000)
            chmod(url("locked").path, 0o000)
        }
    }

    func url(_ relative: String) -> URL { root.appendingPathComponent(relative) }

    func allocated(_ relative: String) -> Int64 {
        var st = stat()
        guard lstat(url(relative).path, &st) == 0 else { return 0 }
        return Int64(st.st_blocks) * 512
    }

    func cleanup() {
        if includeLocked { chmod(url("locked").path, 0o755) }
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ relative: String, count: Int) throws {
        var bytes = [UInt8](repeating: 0, count: count)
        for i in bytes.indices { bytes[i] = UInt8(truncatingIfNeeded: i &* 31 &+ count) }
        try Data(bytes).write(to: url(relative))
    }
}
