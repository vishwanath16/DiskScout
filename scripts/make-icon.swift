// Renders DiskScout's app icon (a stylised storage-map sunburst) into
// App/Resources/Assets.xcassets/AppIcon.appiconset. No third-party tools.
//
//   swift scripts/make-icon.swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconSet = root.appendingPathComponent("App/Resources/Assets.xcassets/AppIcon.appiconset")
let catalog = iconSet.deletingLastPathComponent()
try FileManager.default.createDirectory(at: iconSet, withIntermediateDirectories: true)

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Draws the icon on a 1024×1024 canvas scaled to `pixels`.
func render(pixels: Int) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    context.setShouldAntialias(true)

    // Body: macOS-style rounded square with a soft shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: rgb(0x000000, 0.35))
    context.addPath(bodyPath)
    context.setFillColor(rgb(0x1B2559))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(bodyPath)
    context.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [rgb(0x2F6FED), rgb(0x1B2559)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 180, y: 924), end: CGPoint(x: 844, y: 100), options: [])

    // Sunburst: center disc + two rings of segments (angles clockwise from 12 o'clock).
    let center = CGPoint(x: 512, y: 512)
    func segment(_ inner: CGFloat, _ outer: CGFloat, _ startDegrees: CGFloat, _ endDegrees: CGFloat, _ color: CGColor) {
        let gap: CGFloat = 1.6
        let a0 = (90 - (startDegrees + gap)) * .pi / 180
        let a1 = (90 - (endDegrees - gap)) * .pi / 180
        let path = CGMutablePath()
        path.addArc(center: center, radius: outer, startAngle: a0, endAngle: a1, clockwise: true)
        path.addArc(center: center, radius: inner, startAngle: a1, endAngle: a0, clockwise: false)
        path.closeSubpath()
        context.addPath(path)
        context.setFillColor(color)
        context.fillPath()
    }
    // Ring 1
    let ring1: [(CGFloat, CGFloat, UInt32)] = [(0, 150, 0x5AC8FA), (150, 240, 0xFF9F0A), (240, 300, 0xFF375F), (300, 360, 0x30D158)]
    for (start, end, color) in ring1 { segment(118, 228, start, end, rgb(color)) }
    // Ring 2 (subfolders, lighter, not every folder has them)
    let ring2: [(CGFloat, CGFloat, UInt32)] = [(0, 80, 0xA6E1FD), (80, 130, 0xA6E1FD), (150, 205, 0xFFC97A),
                                               (205, 232, 0xFFC97A), (240, 285, 0xFF8FA6), (300, 340, 0x8DEBA6)]
    for (start, end, color) in ring2 { segment(236, 318, start, end, rgb(color, 0.95)) }
    // Ring 3 (deepest, sparse)
    let ring3: [(CGFloat, CGFloat, UInt32)] = [(0, 45, 0xD9F2FE), (80, 110, 0xD9F2FE), (150, 185, 0xFFE3BD), (240, 262, 0xFFC7D2)]
    for (start, end, color) in ring3 { segment(326, 378, start, end, rgb(color, 0.9)) }

    // Center disc
    context.addEllipse(in: CGRect(x: center.x - 106, y: center.y - 106, width: 212, height: 212))
    context.setFillColor(rgb(0xFFFFFF, 0.96))
    context.fillPath()
    // A small magnifier glyph in the center ("scout").
    context.setStrokeColor(rgb(0x1B2559))
    context.setLineWidth(20)
    context.setLineCap(.round)
    context.addEllipse(in: CGRect(x: center.x - 52, y: center.y - 30, width: 82, height: 82))
    context.strokePath()
    context.move(to: CGPoint(x: center.x + 18, y: center.y - 22))
    context.addLine(to: CGPoint(x: center.x + 56, y: center.y - 60))
    context.strokePath()
    context.restoreGState()

    // Subtle top highlight on the body edge.
    context.addPath(bodyPath)
    context.setStrokeColor(rgb(0xFFFFFF, 0.18))
    context.setLineWidth(3)
    context.strokePath()

    return context.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "make-icon", code: 1)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw NSError(domain: "make-icon", code: 2) }
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try writePNG(render(pixels: points * scale), to: iconSet.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: iconSet.appendingPathComponent("Contents.json"))
try JSONSerialization.data(withJSONObject: ["info": ["author": "xcode", "version": 1]], options: [.prettyPrinted])
    .write(to: catalog.appendingPathComponent("Contents.json"))
// A full-size preview for the README.
try FileManager.default.createDirectory(at: root.appendingPathComponent("docs"), withIntermediateDirectories: true)
try writePNG(render(pixels: 512), to: root.appendingPathComponent("docs/icon.png"))
print("Wrote \(images.count) icon images to \(iconSet.path)")
