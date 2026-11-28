import Foundation
import Testing
@testable import DiskScoutCore

@Suite("File classification")
struct FileClassifierTests {
    @Test(arguments: [
        ("jpg", FileCategory.images), ("HEIC", .images), ("png", .images), ("cr2", .images),
        ("mov", .videos), ("mp4", .videos), ("MKV", .videos),
        ("mp3", .audio), ("m4a", .audio), ("wav", .audio), ("flac", .audio),
        ("pdf", .documents), ("docx", .documents), ("xlsx", .documents), ("pages", .documents), ("txt", .documents),
        ("zip", .archives), ("tar", .archives), ("gz", .archives), ("7z", .archives),
        ("dmg", .installers), ("pkg", .installers), ("xip", .installers),
        ("swift", .other), ("json", .other), ("log", .other), ("", .other), ("bin", .other), ("raw", .other),
    ])
    func fileCategories(ext: String, expected: FileCategory) {
        #expect(FileClassifier().category(forFileExtension: ext) == expected)
    }

    @Test func packages() {
        let classifier = FileClassifier()
        #expect(classifier.directoryVerdict(forExtension: "app") == (true, .apps))
        #expect(classifier.directoryVerdict(forExtension: "photoslibrary") == (true, .images))
        #expect(classifier.directoryVerdict(forExtension: "rtfd") == (true, .documents))
        #expect(classifier.directoryVerdict(forExtension: "bundle").isPackage)
        #expect(!classifier.directoryVerdict(forExtension: "framework").isPackage)
        #expect(!classifier.directoryVerdict(forExtension: "lproj").isPackage)
        #expect(!classifier.directoryVerdict(forExtension: "d").isPackage)        // e.g. "conf.d"
        #expect(!classifier.directoryVerdict(forExtension: "backup").isPackage)
    }

    @Test(arguments: [
        ("photo.JPG", "JPG"), ("archive.tar.gz", "gz"), (".zshrc", ""), ("noext", ""), ("trailing.", ""), ("a.b", "b"),
    ])
    func extensionParsing(name: String, expected: String) {
        var copy = name
        let ext = copy.withUTF8 { FileClassifier.fileExtension(UnsafeRawBufferPointer($0)) }
        #expect(ext == expected)
    }
}

@Suite("FileTree paths")
struct FileTreePathTests {
    @Test func rootSlashDoesNotDoubleUp() {
        var root = FileNode(kind: .directory)
        root.nameLength = 1
        root.firstChild = 1
        root.childCount = 1
        var users = FileNode(kind: .directory)
        users.parent = 0
        users.nameOffset = 1
        users.nameLength = 5
        let tree = FileTree(rootPath: "/", scannedAt: Date(), stats: ScanStats(), volumeID: nil,
                            categoryTotals: [:], nodes: [root, users], names: Array("/Users".utf8))
        #expect(tree.path(of: 1) == "/Users")
        #expect(tree.index(forPath: "/Users") == 1)
        #expect(tree.index(forPath: "/") == 0)
    }
}
