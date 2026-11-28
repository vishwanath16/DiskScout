import Foundation
import UniformTypeIdentifiers

/// Decides a file's category and whether a directory is a package, from its
/// extension. Results are memoised; create one per thread (not thread-safe).
final class FileClassifier {
    private struct Verdict {
        let category: FileCategory
        let isPackage: Bool
    }

    private var fileCache: [String: FileCategory] = [:]
    private var directoryCache: [String: Verdict] = [:]

    // Explicit tables win over UTType, which varies with installed apps.
    /// Extensions UTType maps to a misleading category (".bin" → MacBinary
    /// archive, ".raw" → camera image) that are usually generic data or disk images.
    static let genericExtensions: Set<String> = ["bin", "raw", "dat", "img", "data", "db", "sqlite", "log"]
    static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "xip", "iso"]
    static let archiveExtensions: Set<String> = [
        "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "zst", "lz",
        "lzma", "lz4", "z", "cab", "jar", "sit", "sitx", "cpio", "ar",
    ]
    static let documentExtensions: Set<String> = [
        "pdf", "doc", "docx", "docm", "dot", "dotx", "xls", "xlsx", "xlsm", "ppt", "pptx", "pps", "ppsx",
        "odt", "ods", "odp", "odg", "rtf", "txt", "md", "markdown", "csv", "tsv", "epub", "mobi",
        "pages", "numbers", "key", "tex", "ps", "eps", "xps", "oxps", "djvu", "fb2",
    ]
    /// Package (directory) extensions that are documents, e.g. iWork or RTFD.
    static let documentPackageExtensions: Set<String> = ["pages", "numbers", "key", "rtfd"]
    static let imagePackageExtensions: Set<String> = ["photoslibrary", "aplibrary", "photolibrary"]
    static let videoPackageExtensions: Set<String> = ["imovielibrary", "fcpbundle", "theater", "tvlibrary"]
    static let audioPackageExtensions: Set<String> = ["musiclibrary", "band", "logicx"]
    static let appExtensions: Set<String> = ["app"]

    /// Directory extensions that are *not* treated as single items even though
    /// some apps declare them as bundles.
    static let nonPackageDirectoryExtensions: Set<String> = ["framework", "lproj", "xcassets", "xcodeproj", "xcworkspace", "sdk", "platform", "noindex"]

    /// Category for a regular file named with extension `ext` (any case).
    func category(forFileExtension ext: String) -> FileCategory {
        if let cached = fileCache[ext] { return cached }
        let result = Self.classifyFile(ext.lowercased())
        fileCache[ext] = result
        return result
    }

    /// Whether a directory with extension `ext` is a package, and its category.
    func directoryVerdict(forExtension ext: String) -> (isPackage: Bool, category: FileCategory) {
        if let cached = directoryCache[ext] { return (cached.isPackage, cached.category) }
        let lower = ext.lowercased()
        let verdict = Self.classifyDirectory(lower)
        directoryCache[ext] = verdict
        return (verdict.isPackage, verdict.category)
    }

    static func classifyFile(_ ext: String) -> FileCategory {
        if ext.isEmpty || genericExtensions.contains(ext) { return .other }
        if installerExtensions.contains(ext) { return .installers }
        if archiveExtensions.contains(ext) { return .archives }
        if documentExtensions.contains(ext) { return .documents }
        guard let type = UTType(filenameExtension: ext) else { return .other }
        if type.conforms(to: .audio) { return .audio } // before .movie: m4a conforms to both
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .videos }
        if type.conforms(to: .image) { return .images }
        if type.conforms(to: .archive) { return .archives }
        if type.conforms(to: .diskImage) { return .installers }
        if type.conforms(to: .pdf) || type.conforms(to: .presentation) || type.conforms(to: .spreadsheet) {
            return .documents
        }
        return .other
    }

    /// Category of a package (.app, .photoslibrary…) by extension. Thread-safe.
    static func packageCategory(_ ext: String) -> FileCategory {
        classifyDirectory(ext.lowercased()).category
    }

    private static func classifyDirectory(_ ext: String) -> Verdict {
        if ext.isEmpty || nonPackageDirectoryExtensions.contains(ext) {
            return Verdict(category: .other, isPackage: false)
        }
        if appExtensions.contains(ext) { return Verdict(category: .apps, isPackage: true) }
        if documentPackageExtensions.contains(ext) { return Verdict(category: .documents, isPackage: true) }
        if imagePackageExtensions.contains(ext) { return Verdict(category: .images, isPackage: true) }
        if videoPackageExtensions.contains(ext) { return Verdict(category: .videos, isPackage: true) }
        if audioPackageExtensions.contains(ext) { return Verdict(category: .audio, isPackage: true) }

        guard let type = UTType(filenameExtension: ext, conformingTo: .directory) ?? UTType(filenameExtension: ext),
              type.isDeclared,
              type.conforms(to: .package) || type.conforms(to: .bundle)
        else {
            return Verdict(category: .other, isPackage: false)
        }
        let category: FileCategory
        if type.conforms(to: .application) || type.conforms(to: .applicationBundle) {
            category = .apps
        } else if type.conforms(to: .audio) {
            category = .audio
        } else if type.conforms(to: .movie) {
            category = .videos
        } else if type.conforms(to: .image) {
            category = .images
        } else if type.conforms(to: .diskImage) {
            category = .installers // e.g. .sparsebundle
        } else if type.conforms(to: .compositeContent) || type.conforms(to: .text) {
            category = .documents
        } else {
            category = .other
        }
        return Verdict(category: category, isPackage: true)
    }

    /// Extension of a file name given as UTF-8 bytes; "" if none. A leading dot
    /// (".zshrc") is not an extension.
    @inline(__always)
    static func fileExtension(_ name: UnsafeRawBufferPointer) -> String {
        guard name.count > 2 else { return "" }
        var i = name.count - 1
        while i > 0 {
            if name[i] == UInt8(ascii: ".") {
                if i == name.count - 1 { return "" }
                return String(decoding: UnsafeRawBufferPointer(rebasing: name[(i + 1)...]), as: UTF8.self)
            }
            i -= 1
        }
        return ""
    }
}
