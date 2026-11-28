import Foundation
import Testing
@testable import DiskScoutCore

@Suite("Path guard")
struct PathGuardTests {
    let guardrail = PathGuard(configuration: .init(
        homeDirectory: "/Users/alex",
        appBundlePath: "/Applications/DiskScout.app",
        volumeRoots: ["/", "/Volumes/Files", "/Volumes/USB"]
    ))

    @Test(arguments: [
        "/", "/System", "/System/Library/Fonts/Helvetica.ttc", "/usr/bin/ls", "/bin", "/sbin/mount",
        "/private/var/db/receipts", "/var/db/x", "/private/etc/hosts", "/etc/hosts", "/private/var/vm/swapfile0",
        "/Library/Apple/System", "/Users", "/Applications", "/Library", "/Volumes",
        "/Volumes/Files", "/Volumes/USB", // volume roots
        "/Users/alex", "/Users/alex/Library", "/Users/alex/Downloads", "/Users/alex/Desktop", "/Users/alex/.Trash",
        "/Applications/DiskScout.app", "/Applications/DiskScout.app/Contents/MacOS/DiskScout",
        "/Users/alex/Pictures/Photos Library.photoslibrary/originals/A/1.heic",
        "/Users/alex/Library/Mail/V10/x.emlx", "/Users/alex/Library/Messages/chat.db",
        "/Users/alex/Library/Keychains/login.keychain-db", "/Library/Keychains/System.keychain",
    ])
    func blocked(path: String) {
        #expect(guardrail.verdict(forPath: path).isBlocked, "\(path) should be protected")
    }

    @Test(arguments: [
        "/usr/local/bin/tool", "/usr/local/Cellar/big",
        "/Users/alex/Downloads/movie.mp4", "/Users/alex/Library/Caches/com.example", "/Applications/Xcode.app",
        "/Volumes/Files/old.dmg", "/Users/alex/Pictures/Old Folder", "/Users/alex/Library/Application Support/Foo",
        "/Systematic/file", "/binder/x", // string-prefix lookalikes are fine
        "/Users/alex/Downloads/notes.photoslibrary-backup",
    ])
    func allowed(path: String) {
        #expect(guardrail.verdict(forPath: path) == .allowed, "\(path) should be allowed")
    }

    @Test(arguments: [
        "/Users/alex/Library/Mobile Documents/com~apple~CloudDocs/report.pdf",
        "/Users/alex/Library/CloudStorage/Dropbox/photo.jpg",
        "/Users/alex/Pictures/Photos Library.photoslibrary",
    ])
    func warnings(path: String) {
        guard case .warning = guardrail.verdict(forPath: path) else {
            Issue.record("\(path) should produce a warning")
            return
        }
    }

    @Test func ancestorsOfTheAppAreBlocked() {
        let devGuard = PathGuard(configuration: .init(
            homeDirectory: "/Users/alex", appBundlePath: "/Volumes/Files/Dev/DiskScout/build/DiskScout.app",
            volumeRoots: ["/", "/Volumes/Files"]))
        #expect(devGuard.verdict(forPath: "/Volumes/Files/Dev/DiskScout/build").isBlocked)
        #expect(devGuard.verdict(forPath: "/Volumes/Files/Dev").isBlocked)
        #expect(devGuard.verdict(forPath: "/Volumes/Files/Dev/Other") == .allowed)
    }

    @Test func trailingSlashesAndDotsAreNormalised() {
        #expect(guardrail.verdict(forPath: "/System/").isBlocked)
        #expect(guardrail.verdict(forPath: "/Users/alex/Downloads/../Library").isBlocked)
    }
}
