// Fills a folder (normally the "Media Drive" demo volume made by
// scripts/make-demo-volume.sh) with realistic-looking fake files for screenshots:
// photos with real thumbnails, videos, music, documents, installers, a project
// with node_modules, duplicates, and a demo home folder ("Users/alex") with recent
// downloads, screenshots, WhatsApp media, app caches and Xcode junk.
//
//   swift scripts/demo-content.swift "/Volumes/Media Drive"
//
// Large files get a small unique header and are then preallocated to their size,
// so they occupy real space (sizes are honest) without slow writes of random data.
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let root = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/Volumes/Media Drive"
let fm = FileManager.default
let now = Date()
let MB: Int64 = 1_000_000

// MARK: Deterministic randomness

struct RNG {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state
    }
    mutating func unit() -> Double { Double(next() % 1_000_000) / 1_000_000 }
    mutating func range(_ r: ClosedRange<Double>) -> Double { r.lowerBound + unit() * (r.upperBound - r.lowerBound) }
    mutating func int(_ r: ClosedRange<Int>) -> Int { r.lowerBound + Int(next() % UInt64(r.count)) }
}

func seed(_ text: String) -> UInt64 {
    text.utf8.reduce(1_469_598_103_934_665_603) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
}

// MARK: Writing files

func ensureParent(_ path: String) {
    try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
}

/// Writes `prefix` (or a unique pseudo-random 64 KB header) and preallocates the file to `size`.
func makeFile(_ path: String, size: Int64, contentKey: String? = nil, prefix: Data? = nil) {
    ensureParent(path)
    var rng = RNG(seed(contentKey ?? path))
    let data = prefix ?? Data((0..<min(Int(size), 65_536)).map { _ in UInt8(truncatingIfNeeded: rng.next()) })
    fm.createFile(atPath: path, contents: data)
    guard size > Int64(data.count) else { return }
    let fd = open(path, O_WRONLY)
    defer { close(fd) }
    var store = fstore_t(fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: F_PEOFPOSMODE, fst_offset: 0,
                         fst_length: off_t(size - Int64(data.count)), fst_bytesalloc: 0)
    _ = fcntl(fd, F_PREALLOCATE, &store)
    _ = ftruncate(fd, off_t(size))
}

/// Sets created, modified and "date added" (what the New Files feed uses).
func setDates(_ path: String, _ date: Date) {
    var list = attrlist()
    list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
    list.commonattr = attrgroup_t(ATTR_CMN_CRTIME) | attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_ADDEDTIME)
    let seconds = date.timeIntervalSince1970
    let spec = timespec(tv_sec: Int(seconds), tv_nsec: Int((seconds - floor(seconds)) * 1e9))
    var times = [spec, spec, spec]
    let result = times.withUnsafeMutableBytes { setattrlist(path, &list, $0.baseAddress, $0.count, 0) }
    if result != 0 { print("warning: couldn't set dates on \(path): \(String(cString: strerror(errno)))") }
}

func file(_ relative: String, _ size: Int64, _ date: Date, key: String? = nil) {
    let path = root + "/" + relative
    makeFile(path, size: size, contentKey: key ?? relative)
    setDates(path, date)
}

// MARK: Images with real thumbnails

func cgColor(_ h: Double, _ s: Double, _ b: Double) -> CGColor {
    NSColor(hue: h.truncatingRemainder(dividingBy: 1), saturation: s, brightness: b, alpha: 1).cgColor
}

/// A simple landscape: sky gradient, sun, layered mountains, optional water.
func landscape(width: Int, height: Int, key: String) -> CGImage {
    var rng = RNG(seed(key))
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let hue = rng.range(0...1)
    let w = Double(width), h = Double(height)
    let sky = CGGradient(colorsSpace: nil, colors: [cgColor(hue, 0.55, 0.95), cgColor(hue + 0.08, 0.35, 1.0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: h * 0.3), options: [.drawsAfterEndLocation])
    ctx.setFillColor(cgColor(0.1, 0.25, 1.0))
    let sun = rng.range(0.08...0.14) * w
    ctx.fillEllipse(in: CGRect(x: rng.range(0.15...0.8) * w, y: rng.range(0.55...0.75) * h, width: sun, height: sun))
    for layer in 0..<4 {
        let base = h * (0.55 - Double(layer) * 0.12)
        ctx.setFillColor(cgColor(hue + 0.45 + Double(layer) * 0.03, 0.35 + Double(layer) * 0.12, 0.75 - Double(layer) * 0.15))
        ctx.move(to: CGPoint(x: 0, y: 0))
        var x = 0.0
        ctx.addLine(to: CGPoint(x: 0, y: base))
        while x < w {
            x += rng.range(0.05...0.16) * w
            ctx.addLine(to: CGPoint(x: min(x, w), y: base + rng.range(-0.12...0.14) * h))
        }
        ctx.addLine(to: CGPoint(x: w, y: 0))
        ctx.closePath()
        ctx.fillPath()
    }
    if rng.unit() > 0.5 {
        ctx.setFillColor(cgColor(hue + 0.5, 0.45, 0.6).copy(alpha: 0.85)!)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.16))
    }
    return ctx.makeImage()!
}

/// A fake app window on a desktop, for "Screenshot …png" files.
func screenshotImage(key: String) -> CGImage {
    var rng = RNG(seed(key))
    let w = 1440.0, h = 900.0
    let ctx = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let hue = rng.range(0...1)
    let bg = CGGradient(colorsSpace: nil, colors: [cgColor(hue, 0.6, 0.55), cgColor(hue + 0.15, 0.5, 0.85)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: .zero, end: CGPoint(x: w, y: h), options: [])
    let win = CGRect(x: rng.range(80...200), y: rng.range(60...140), width: rng.range(900...1100), height: rng.range(560...680))
    ctx.setFillColor(CGColor(gray: 0.98, alpha: 1))
    ctx.addPath(CGPath(roundedRect: win, cornerWidth: 14, cornerHeight: 14, transform: nil)); ctx.fillPath()
    ctx.setFillColor(CGColor(gray: 0.92, alpha: 1))
    ctx.fill(CGRect(x: win.minX, y: win.minY, width: 220, height: win.height - 40))
    for (i, color) in [CGColor(red: 1, green: 0.37, blue: 0.34, alpha: 1), CGColor(red: 1, green: 0.74, blue: 0.18, alpha: 1),
                       CGColor(red: 0.16, green: 0.79, blue: 0.25, alpha: 1)].enumerated() {
        ctx.setFillColor(color)
        ctx.fillEllipse(in: CGRect(x: win.minX + 16 + Double(i) * 20, y: win.maxY - 26, width: 12, height: 12))
    }
    for row in 0..<8 {
        ctx.setFillColor(CGColor(gray: 0.78, alpha: 1))
        ctx.fill(CGRect(x: win.minX + 20, y: win.maxY - 80 - Double(row) * 34, width: rng.range(90...170), height: 10))
    }
    for block in 0..<3 {
        ctx.setFillColor(cgColor(hue + Double(block) * 0.1, 0.5, 0.9).copy(alpha: 0.85)!)
        let bw = (win.width - 300) / 3
        ctx.fill(CGRect(x: win.minX + 250 + Double(block) * (bw + 12), y: win.maxY - 260, width: bw, height: 180))
    }
    for line in 0..<7 {
        ctx.setFillColor(CGColor(gray: 0.82, alpha: 1))
        ctx.fill(CGRect(x: win.minX + 250, y: win.maxY - 300 - Double(line) * 30, width: rng.range(300...(win.width - 300)), height: 10))
    }
    return ctx.makeImage()!
}

func encode(_ image: CGImage, type: UTType, quality: Double = 0.82) -> Data {
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    CGImageDestinationFinalize(dest)
    return data as Data
}

func photo(_ relative: String, _ size: Int64, _ date: Date, key: String? = nil, portrait: Bool = false) {
    let key = key ?? relative
    let image = portrait ? landscape(width: 900, height: 1200, key: key) : landscape(width: 1600, height: 1067, key: key)
    let type: UTType = relative.lowercased().hasSuffix(".png") ? .png : (relative.lowercased().hasSuffix(".tif") ? .tiff : .jpeg)
    let path = root + "/" + relative
    makeFile(path, size: size, contentKey: key, prefix: encode(image, type: type))
    setDates(path, date)
}

func screenshot(_ folder: String, _ date: Date) {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
    let relative = "\(folder)/Screenshot \(f.string(from: date)).png"
    let path = root + "/" + relative
    makeFile(path, size: 0, prefix: encode(screenshotImage(key: relative), type: .png))
    setDates(path, date)
}

func pdf(_ relative: String, title: String, _ date: Date, pages: Int = 2, padTo size: Int64 = 0) {
    let path = root + "/" + relative
    ensureParent(path)
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
    var rng = RNG(seed(relative))
    for page in 0..<pages {
        ctx.beginPDFPage(nil)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        if page == 0 {
            (title as NSString).draw(at: CGPoint(x: 60, y: 700), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 28)])
            ctx.setFillColor(cgColor(rng.range(0...1), 0.6, 0.85))
            ctx.fill(CGRect(x: 60, y: 680, width: 120, height: 4))
        }
        ctx.setFillColor(CGColor(gray: 0.75, alpha: 1))
        var y = page == 0 ? 640.0 : 720.0
        while y > 80 {
            ctx.fill(CGRect(x: 60, y: y, width: rng.range(300...490), height: 7))
            y -= rng.unit() > 0.85 ? 34 : 18
        }
        ctx.endPDFPage()
    }
    ctx.closePDF()
    makeFile(path, size: max(size, Int64(data.length)), prefix: data as Data)
    setDates(path, date)
}

// MARK: Dates

let calendar = Calendar.current
func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
func minutesAgo(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
let midnight = calendar.startOfDay(for: now)
/// Earlier today but outside the "A moment ago" window (15 minutes).
func todayAt(_ fraction: Double) -> Date {
    let latest = now.addingTimeInterval(-17 * 60)
    let earliest = max(midnight.addingTimeInterval(60), now.addingTimeInterval(-10 * 3600))
    guard latest > earliest else { return latest }
    return earliest.addingTimeInterval(latest.timeIntervalSince(earliest) * fraction)
}
func yesterdayAt(_ hour: Double) -> Date {
    calendar.date(byAdding: .day, value: -1, to: midnight)!.addingTimeInterval(hour * 3600)
}
func old(_ key: String) -> Date { var r = RNG(seed(key)); return daysAgo(r.range(45...900)) }

// MARK: Content

print("Creating demo content in \(root)…")
fm.createFile(atPath: root + "/.metadata_never_index", contents: nil)

// Photos
for i in 0..<24 { photo(String(format: "Photos/Iceland 2025/IMG_%04d.jpg", 3001 + i), Int64(4 + i % 5) * MB + Int64(i) * 7_919, old("ice\(i / 6)")) }
for i in 0..<30 { photo(String(format: "Photos/Family/IMG_%04d.jpg", 2201 + i), Int64(3 + i % 4) * MB + Int64(i) * 6_143, old("fam\(i / 5)")) }
for i in 0..<36 { photo(String(format: "Photos/Wedding - Sam & Priya/DSC_%04d.jpg", 101 + i), 11 * MB + Int64(i) * 104_729, old("wed")) }
for i in 1...4 { photo("Photos/Exports/Panorama-0\(i).tif", Int64(38 + i * 6) * MB, old("pano\(i)")) }
photo("Photos/Exports/Old/Panorama-02 copy.tif", 50 * MB, old("pano-old"), key: "Photos/Exports/Panorama-02.tif")

// Videos
file("Videos/Drone Footage/DJI_0042.MP4", 1_184 * MB, old("dji1"))
file("Videos/Drone Footage/DJI_0043.MP4", 836 * MB, old("dji1"))
file("Videos/Drone Footage/DJI_0047.MP4", 274 * MB, old("dji2"))
file("Videos/Family Videos/Birthday 2025.mov", 236 * MB, old("bday"))
file("Videos/Family Videos/Beach Day.mov", 181 * MB, old("beach"))
file("Videos/Family Videos/First Steps.mov", 96 * MB, old("steps"))
for i in 1...4 { file("Videos/Screen Recordings/Screen Recording \(i).mov", Int64(18 + i * 9) * MB, old("rec\(i)")) }

// Music
let albums = [("The Midnight Waves", "Neon Coast"), ("Aster Lane", "Paper Lanterns"), ("Kilo North", "Field Notes")]
for (artist, album) in albums {
    for t in 1...10 { file("Music/Library/\(artist)/\(album)/\(String(format: "%02d", t)) Track \(t).mp3", Int64(6 + t % 4) * MB + Int64(t) * 31_337, old(album)) }
}
for e in 1...6 { file("Music/Recordings/Podcast Ep \(String(format: "%02d", e)).wav", Int64(34 + e * 5) * MB, old("pod\(e)")) }
file("Music/Recordings/Exports/Podcast Ep 03 final.wav", 49 * MB, old("pod-final"), key: "Music/Recordings/Podcast Ep 03.wav")

// Documents
for year in 2023...2025 { pdf("Documents/Taxes/Tax Return \(year).pdf", title: "Tax Return \(year)", old("tax\(year)"), pages: 3, padTo: Int64(2 + year % 3) * MB) }
pdf("Documents/Manuals/Camera Manual.pdf", title: "Camera Manual", old("manual"), pages: 4, padTo: 18 * MB)
pdf("Documents/Manuals/Drone Quick Start.pdf", title: "Drone Quick Start", old("drone"), pages: 2, padTo: 6 * MB)
for (i, name) in ["Swift Concurrency.epub", "Design Systems.epub", "Photography Basics.epub"].enumerated() {
    file("Documents/Books/\(name)", Int64(4 + i * 5) * MB, old(name))
}
file("Documents/Work/Quarterly Review.pptx", 64 * MB, old("qr"))
file("Documents/Work/Roadmap 2026.pptx", 38 * MB, old("rm"))
file("Documents/Work/Budget.xlsx", 3 * MB, old("budget"))

// Archives & installers
file("Archives/Backups/Website Backup 2025-10.zip", 288 * MB, old("webbak"))
file("Archives/Backups/Photos Backup 2024.zip", 214 * MB, old("photobak"))
file("Archives/Backups/Birthday 2025.mov", 236 * MB, old("bday-bak"), key: "Videos/Family Videos/Birthday 2025.mov")
file("Archives/Backups/Drone/DJI_0047.MP4", 274 * MB, old("dji-bak"), key: "Videos/Drone Footage/DJI_0047.MP4")
file("Archives/Old Projects.tar.gz", 132 * MB, old("oldproj"))
file("Installers/LibreOffice_25.2_MacOS_aarch64.dmg", 312 * MB, old("lo"))
file("Installers/Blender-4.2-macos-arm64.dmg", 287 * MB, old("blender"))
file("Installers/HandBrake-1.9.0.dmg", 26 * MB, old("hb"))

// A project with dependencies (lots of small files for the storage map)
var proj = RNG(42)
for pkg in 0..<160 {
    let name = ["react", "lodash", "webpack", "babel", "eslint", "typescript", "postcss", "vite", "zod", "dayjs"][pkg % 10] + (pkg < 10 ? "" : "-\(pkg)")
    for f in 0..<12 { file("Projects/website/node_modules/\(name)/lib/file\(f).js", Int64(proj.int(4_000...90_000)), old("nm")) }
}
for f in 0..<30 { file("Projects/website/src/components/Component\(f).tsx", Int64(proj.int(2_000...12_000)), old("src")) }
for f in 0..<40 { photo("Projects/ios-app/Assets/hero-\(f).png", Int64(1 + f % 3) * MB, old("assets")) }
file("Projects/design/App Redesign.fig", 84 * MB, old("fig"))
file("Projects/design/Icons.sketch", 46 * MB, old("sketch"))

// MARK: Demo home folder (New Files feed and Junk)

let home = "Users/alex"

// Older things (outside the feed's 7-day window)
photo("\(home)/Desktop/IMG_3004.jpg", 7 * MB + 3 * 7_919, old("desk"), key: "Photos/Iceland 2025/IMG_3004.jpg")
photo("\(home)/Downloads/IMG_3004 (1).jpg", 7 * MB + 3 * 7_919, old("dl-img"), key: "Photos/Iceland 2025/IMG_3004.jpg")
file("\(home)/Downloads/LibreOffice_25.2_MacOS_aarch64.dmg", 312 * MB, old("dl-lo"), key: "Installers/LibreOffice_25.2_MacOS_aarch64.dmg")
file("\(home)/Downloads/Zoom.pkg", 58 * MB, old("zoom"))
// A byte-for-byte copy of Documents/Manuals/Camera Manual.pdf (a duplicate):
if let original = fm.contents(atPath: root + "/Documents/Manuals/Camera Manual.pdf") {
    makeFile(root + "/\(home)/Downloads/Camera Manual.pdf", size: 18 * MB, prefix: original.prefix(65_536 * 4))
    setDates(root + "/\(home)/Downloads/Camera Manual.pdf", old("dl-man"))
}
file("\(home)/Movies/Birthday 2025 (1).mov", 236 * MB, old("bday-copy"), key: "Videos/Family Videos/Birthday 2025.mov")
pdf("\(home)/Documents/Resume.pdf", title: "Resume", old("resume"))

// A moment ago
screenshot("\(home)/Desktop", minutesAgo(2))
screenshot("\(home)/Desktop", minutesAgo(4))
screenshot("\(home)/Desktop", minutesAgo(7))
pdf("\(home)/Downloads/Boarding Pass.pdf", title: "Boarding Pass", minutesAgo(5), pages: 1)

// Today
file("\(home)/Downloads/Q4 Budget.xlsx", 2 * MB + 81_234, todayAt(0.9))
pdf("\(home)/Downloads/Invoice-1042.pdf", title: "Invoice #1042", todayAt(0.7), pages: 1)
file("\(home)/Downloads/brand-assets.zip", 46 * MB, todayAt(0.5))
screenshot("\(home)/Desktop", todayAt(0.6))
screenshot("\(home)/Desktop", todayAt(0.3))

// Yesterday
let whatsApp = "\(home)/Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Message/Media/Family Group"
for i in 0..<6 { photo("\(whatsApp)/IMG-\(i + 12).jpg", 300_000 + Int64(i) * 41_000, yesterdayAt(20 + Double(i) * 0.2), key: "wa\(i)", portrait: true) }
for i in 0..<2 { file("\(whatsApp)/VID-\(i + 3).mp4", Int64(14 + i * 9) * MB, yesterdayAt(21.5 + Double(i) * 0.1)) }
pdf("\(home)/Documents/Meeting Notes.pdf", title: "Meeting Notes", yesterdayAt(15))
for i in 0..<4 { photo("\(home)/Pictures/Concert/IMG_\(4100 + i).jpg", Int64(3 + i % 2) * MB, yesterdayAt(22 + Double(i) * 0.1)) }

// This week
file("\(home)/Downloads/OBS-Studio-31.0-macOS-Apple.dmg", 142 * MB, daysAgo(3))
file("\(home)/Downloads/Lightroom Export.zip", 186 * MB, daysAgo(4))
file("\(home)/Movies/Holiday Edit.mp4", 322 * MB, daysAgo(4.2))
for i in 0..<8 { photo("\(home)/Pictures/Iceland Picks/IMG_\(3201 + i).jpg", Int64(4 + i % 3) * MB, daysAgo(5 + Double(i) * 0.01)) }
pdf("\(home)/Documents/Lease Agreement.pdf", title: "Lease Agreement", daysAgo(5.5), pages: 3)

// Junk: caches, logs, Xcode data, leftovers of removed apps
let caches: [(String, Int64)] = [("com.google.Chrome", 236), ("com.spotify.client", 184), ("com.tinyspeck.slackmacgap", 92),
                                 ("com.microsoft.VSCode", 48), ("us.zoom.xos", 37), ("Homebrew", 131), ("com.figma.Desktop", 68)]
for (name, size) in caches {
    for part in 0..<4 { file("\(home)/Library/Caches/\(name)/Cache_Data/data_\(part)", size * MB / 4 + Int64(part) * 999, old("cache")) }
}
for (name, size) in [("DiagnosticReports", 18), ("Zoom", 24), ("Homebrew", 9)] {
    file("\(home)/Library/Logs/\(name)/log.txt", Int64(size) * MB, old("log"))
}
for (project, size) in [("PhotoBook-dkfjhsdkfuyeiwrhbx", 243), ("WeatherNow-aqwtzbnkxmvlpsoe", 116)] {
    for part in 0..<3 { file("\(home)/Library/Developer/Xcode/DerivedData/\(project)/Build/Intermediates/part\(part).o", Int64(size) * MB / 3, old("dd")) }
}
file("\(home)/Library/Developer/Xcode/Archives/2025-08-14/PhotoBook 14-08-2025, 10.42.xcarchive/Products/app.bin", 59 * MB, old("arch"))
file("\(home)/Library/Developer/Xcode/iOS DeviceSupport/iPhone15,2 17.5.1 (21F90)/Symbols/dyld_shared_cache", 172 * MB, old("ds"))
file("\(home)/Library/Developer/CoreSimulator/Caches/dyld/24A335/dyld_sim_shared_cache", 81 * MB, old("sim"))
file("\(home)/Library/Application Support/Notewise/notes.db", 56 * MB, daysAgo(400))
file("\(home)/Library/Application Support/com.acme.PixelBoard/Previews/cache.bin", 32 * MB, daysAgo(300))
file("\(home)/Library/Preferences/com.acme.PixelBoard.plist", 4_096, daysAgo(300))

print("Done.")
