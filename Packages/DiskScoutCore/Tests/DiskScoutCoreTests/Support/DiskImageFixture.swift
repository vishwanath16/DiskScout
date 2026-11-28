import Foundation

/// Integration tests that mount disk images can be skipped with
/// `DISKSCOUT_SKIP_INTEGRATION=1 swift test`.
let integrationTestsEnabled = ProcessInfo.processInfo.environment["DISKSCOUT_SKIP_INTEGRATION"] == nil

/// A small throwaway disk image mounted at a private mount point inside a temp
/// folder (never under /Volumes, never visible in Finder). Used to test eject
/// and mount-point handling without touching any real drive.
struct DiskImageFixture {
    let folder: URL
    let mountPoint: URL
    /// Whole-disk device of the image, e.g. /dev/disk12.
    let wholeDisk: String

    static func make(name: String = "DSTest", sizeMB: Int = 8, mountPoint: URL? = nil) throws -> DiskImageFixture {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiskScoutImage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let image = folder.appendingPathComponent("\(name).dmg")
        let mount = mountPoint ?? folder.appendingPathComponent("mnt", isDirectory: true)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)

        try run("/usr/bin/hdiutil", ["create", "-quiet", "-size", "\(sizeMB)m", "-fs", "APFS",
                                     "-volname", name, image.path])
        let plistData = try run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-noautoopen", "-owners", "on",
                                                     "-mountpoint", mount.path, "-plist", image.path])
        guard let plist = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]] else {
            throw FixtureError("hdiutil attach returned no entities")
        }
        let devs = entities.compactMap { $0["dev-entry"] as? String }
        // The shortest dev entry is the whole image disk (/dev/diskN).
        guard let whole = devs.min(by: { $0.count < $1.count }) else {
            throw FixtureError("no dev-entry from hdiutil")
        }
        return DiskImageFixture(folder: folder, mountPoint: canonicalURL(mount), wholeDisk: whole)
    }

    var isMounted: Bool {
        let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []
        return mounted.contains { canonicalURL($0).path == mountPoint.path }
    }

    /// Detaches (if still attached) and deletes the temp folder.
    func cleanup() {
        _ = try? Self.run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", wholeDisk])
        try? FileManager.default.removeItem(at: folder)
    }

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw FixtureError("\(tool) \(arguments.joined(separator: " ")) exited \(process.terminationStatus)")
        }
        return data
    }
}

struct FixtureError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
