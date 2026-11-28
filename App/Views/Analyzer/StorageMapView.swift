import AppKit
import DiskScoutCore
import SwiftUI

/// Interactive sunburst of folder sizes. Hover for details, click a folder to
/// zoom in, click the center (or ⌘↑) to zoom out.
struct StorageMapView: View {
    let session: VolumeAnalysis
    let tree: FileTree

    @State private var hovered: SunburstArc?
    @State private var hoveringCenter = false

    private var folder: Int {
        let candidate = session.mapFolder
        guard candidate < tree.count, tree[candidate].kind == .directory,
              !session.edits.isRemoved(candidate, in: tree) else { return FileTree.root }
        return candidate
    }

    var body: some View {
        let layout = Sunburst.layout(tree: tree, edits: session.edits, center: folder)
        VStack(spacing: 0) {
            topBar
            Divider()
            HStack(spacing: 0) {
                SunburstChart(tree: tree, layout: layout, centerName: name(of: folder),
                              hovered: $hovered, hoveringCenter: $hoveringCenter,
                              zoomIn: zoom(into:), zoomOut: zoomOut)
                    .contextMenu { contextMenu }
                    .padding(20)
                    .id(folder)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                Divider()
                legend(layout)
                    .frame(width: 280)
            }
            Divider()
            infoBar(layout)
        }
    }

    // MARK: Navigation

    private func zoom(into arc: SunburstArc) {
        guard arc.isFolder, let index = arc.index else { return }
        hovered = nil
        withAnimation(.easeInOut(duration: 0.25)) { session.mapFolder = index }
    }

    private func zoomOut() {
        guard folder != FileTree.root else { return }
        hovered = nil
        withAnimation(.easeInOut(duration: 0.25)) { session.mapFolder = Int(tree[folder].parent) }
    }

    private func name(of index: Int) -> String {
        index == FileTree.root ? session.volume.name : tree.name(of: index)
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            Button(action: zoomOut) { Image(systemName: "chevron.up") }
                .disabled(folder == FileTree.root)
                .keyboardShortcut(.upArrow, modifiers: .command)
                .help("Zoom out (⌘↑)")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(tree.lineage(of: folder), id: \.self) { index in
                        if index != FileTree.root {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        Button(name(of: index)) {
                            withAnimation(.easeInOut(duration: 0.25)) { session.mapFolder = index }
                        }
                        .buttonStyle(.plain)
                        .fontWeight(index == folder ? .semibold : .regular)
                        .foregroundStyle(index == folder ? .primary : .secondary)
                    }
                }
            }
            Spacer()
            Button {
                session.browse(to: folder)
            } label: {
                Label("Show in All Files", systemImage: "list.bullet")
            }
            .help("List this folder’s contents")
        }
        .controlSize(.small)
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: Legend

    private func legend(_ layout: SunburstLayout) -> some View {
        let ring1 = layout.arcs.filter { $0.depth == 1 }
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name(of: folder)).font(.headline).lineLimit(1).truncationMode(.middle)
                Text("\(ByteFormat.string(layout.totalBytes)) · \(session.edits.itemCount(of: folder, in: tree).formatted()) files")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(12)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(ring1) { arc in
                        Button {
                            if arc.isFolder { zoom(into: arc) }
                        } label: {
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(SunburstChart.color(for: arc))
                                    .frame(width: 12, height: 12)
                                Image(systemName: symbol(for: arc)).foregroundStyle(.secondary).frame(width: 16)
                                Text(title(for: arc)).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 4)
                                VStack(alignment: .trailing, spacing: 0) {
                                    Text(ByteFormat.string(arc.bytes)).monospacedDigit()
                                    Text(percent(arc.bytes, of: layout.totalBytes)).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(hovered?.id == arc.id ? Color.accentColor.opacity(0.12) : .clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in hovered = inside ? arc : (hovered?.id == arc.id ? nil : hovered) }
                        .help(arc.isFolder ? "Zoom into \(title(for: arc))" : "")
                    }
                }
            }
        }
    }

    // MARK: Info bar & menu

    private func infoBar(_ layout: SunburstLayout) -> some View {
        HStack(spacing: 8) {
            if let arc = hovered {
                Image(systemName: symbol(for: arc)).foregroundStyle(SunburstChart.color(for: arc))
                Text(title(for: arc)).fontWeight(.semibold).lineLimit(1)
                Text("\(ByteFormat.string(arc.bytes)) · \(percent(arc.bytes, of: layout.totalBytes)) of \(name(of: folder))")
                    .monospacedDigit()
                if let index = arc.index {
                    Text(tree.path(of: index)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                }
            } else if hoveringCenter, folder != FileTree.root {
                Image(systemName: "arrow.up.circle")
                Text("Click to go back to \(name(of: Int(tree[folder].parent)))")
            } else {
                Text("Hover over the chart for details. Click a folder to zoom in; click the center to zoom out. Right-click for more.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 34)
        .background(.bar)
    }

    @ViewBuilder
    private var contextMenu: some View {
        if let arc = hovered, let index = arc.index {
            let url = tree.url(of: index)
            if arc.isFolder {
                Button("Zoom In") { zoom(into: arc) }
                Button("Show in All Files") { session.browse(to: index) }
            } else {
                Button("Show in Enclosing Folder") { session.browse(to: Int(tree[index].parent)) }
            }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.path, forType: .string)
            }
            Divider()
            Button("Move to Trash…", role: .destructive) { session.trash.prepare([index]) }
        } else if folder != FileTree.root {
            Button("Zoom Out") { zoomOut() }
        }
    }

    private func title(for arc: SunburstArc) -> String {
        switch arc.kind {
        case let .item(index): tree.name(of: index)
        case let .aggregate(_, count): "\(count.formatted()) smaller items"
        }
    }

    private func symbol(for arc: SunburstArc) -> String {
        switch arc.kind {
        case let .item(index): tree[index].symbolName
        case .aggregate: "square.stack.3d.up"
        }
    }

    private func percent(_ bytes: Int64, of total: Int64) -> String {
        guard total > 0 else { return "0%" }
        let value = Double(bytes) / Double(total)
        return value < 0.001 ? "<0.1%" : value.formatted(.percent.precision(.fractionLength(value < 0.1 ? 1 : 0)))
    }
}

/// The drawing and hit-testing of the rings.
private struct SunburstChart: View {
    let tree: FileTree
    let layout: SunburstLayout
    let centerName: String
    @Binding var hovered: SunburstArc?
    @Binding var hoveringCenter: Bool
    let zoomIn: (SunburstArc) -> Void
    let zoomOut: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private struct Geometry {
        let center: CGPoint
        let inner: CGFloat
        let ring: CGFloat

        init(size: CGSize, depth: Int) {
            let radius = max(10, min(size.width, size.height) / 2 - 4)
            center = CGPoint(x: size.width / 2, y: size.height / 2)
            inner = radius * 0.22
            ring = (radius - inner) / CGFloat(max(depth, 1))
        }

        func radii(_ depth: Int) -> (CGFloat, CGFloat) {
            (inner + ring * CGFloat(depth - 1), inner + ring * CGFloat(depth))
        }

        /// Ring number under a point: 0 = center disc, -1 = outside.
        func hit(_ point: CGPoint, maxDepth: Int) -> (depth: Int, angle: Double) {
            let dx = point.x - center.x
            let dy = point.y - center.y
            let distance = (dx * dx + dy * dy).squareRoot()
            let angle = Sunburst.angle(dx: Double(dx), dy: Double(dy))
            if distance < inner { return (0, angle) }
            let depth = Int((distance - inner) / ring) + 1
            return (depth > maxDepth ? -1 : depth, angle)
        }
    }

    static let hues: [Double] = [0.58, 0.76, 0.92, 0.07, 0.13, 0.36, 0.48, 0.66, 0.0, 0.53, 0.83, 0.25]

    static func color(for arc: SunburstArc, highlighted: Bool = false) -> Color {
        if case .aggregate = arc.kind {
            return Color.gray.opacity(highlighted ? 0.55 : 0.35)
        }
        guard arc.colorIndex >= 0 else { return .gray }
        let hue = hues[arc.colorIndex % hues.count]
        let depth = Double(arc.depth - 1)
        var saturation = max(0.25, 0.68 - depth * 0.09)
        var brightness = min(0.98, 0.82 + depth * 0.04)
        if !arc.isFolder { saturation *= 0.75 }
        if highlighted { saturation = min(1, saturation + 0.15); brightness = min(1, brightness + 0.08) }
        return Color(hue: hue, saturation: saturation, brightness: brightness)
    }

    var body: some View {
        GeometryReader { proxy in
            let geometry = Geometry(size: proxy.size, depth: layout.maxDepth)
            Canvas { context, _ in
                draw(in: &context, geometry: geometry)
            }
            .onContinuousHover { phase in
                switch phase {
                case let .active(point):
                    let hit = geometry.hit(point, maxDepth: layout.maxDepth)
                    hoveringCenter = hit.depth == 0
                    let arc = hit.depth >= 1 ? layout.arc(atAngle: hit.angle, depth: hit.depth) : nil
                    if arc?.id != hovered?.id { hovered = arc }
                case .ended:
                    hovered = nil
                    hoveringCenter = false
                }
            }
            .onTapGesture { point in
                let hit = geometry.hit(point, maxDepth: layout.maxDepth)
                if hit.depth == 0 {
                    zoomOut()
                } else if hit.depth > 0, let arc = layout.arc(atAngle: hit.angle, depth: hit.depth) {
                    zoomIn(arc)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Storage map of \(centerName)")
    }

    private func draw(in context: inout GraphicsContext, geometry: Geometry) {
        let separator = colorScheme == .dark ? Color.black.opacity(0.55) : Color.white.opacity(0.9)
        for arc in layout.arcs {
            let (inner, outer) = geometry.radii(arc.depth)
            let path = Self.segment(center: geometry.center, inner: inner, outer: outer,
                                    start: arc.startAngle, end: arc.endAngle)
            let isHovered = arc.id == hovered?.id
            context.fill(path, with: .color(Self.color(for: arc, highlighted: isHovered)))
            if arc.span * Double(outer) > 1.5 {
                context.stroke(path, with: .color(separator), lineWidth: 0.7)
            }
        }
        if let hovered {
            let (inner, outer) = geometry.radii(hovered.depth)
            let path = Self.segment(center: geometry.center, inner: inner, outer: outer,
                                    start: hovered.startAngle, end: hovered.endAngle)
            context.stroke(path, with: .color(.primary), lineWidth: 2)
        }

        // Labels on ring-1 arcs wide enough to hold text.
        for arc in layout.arcs where arc.depth == 1 {
            let (inner, outer) = geometry.radii(1)
            let mid = (inner + outer) / 2
            guard arc.span * Double(mid) > 64, let index = arc.index else { continue }
            let angle = arc.midAngle - .pi / 2
            let point = CGPoint(x: geometry.center.x + mid * cos(angle), y: geometry.center.y + mid * sin(angle))
            let text = Text(tree.name(of: index)).font(.caption2.weight(.semibold)).foregroundStyle(.black.opacity(0.75))
            var resolved = context.resolve(text)
            resolved.shading = .color(.black.opacity(0.75))
            let size = resolved.measure(in: CGSize(width: geometry.ring - 6, height: 30))
            if size.width <= geometry.ring - 6 {
                context.draw(resolved, at: point)
            }
        }

        // Center disc: current folder, click to go up.
        let disc = Path(ellipseIn: CGRect(x: geometry.center.x - geometry.inner + 2, y: geometry.center.y - geometry.inner + 2,
                                          width: (geometry.inner - 2) * 2, height: (geometry.inner - 2) * 2))
        context.fill(disc, with: .color(hoveringCenter ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.1)))
        let title = context.resolve(Text(centerName).font(.callout.weight(.semibold)))
        let size = context.resolve(Text(ByteFormat.string(layout.totalBytes)).font(.caption).foregroundStyle(.secondary))
        let maxWidth = geometry.inner * 1.6
        if title.measure(in: CGSize(width: maxWidth, height: 40)).width <= maxWidth {
            context.draw(title, at: CGPoint(x: geometry.center.x, y: geometry.center.y - 8))
        }
        context.draw(size, at: CGPoint(x: geometry.center.x, y: geometry.center.y + 10))
    }

    /// A ring segment between two radii, angles clockwise from 12 o'clock.
    static func segment(center: CGPoint, inner: CGFloat, outer: CGFloat, start: Double, end: Double) -> Path {
        var path = Path()
        let from = Angle(radians: start - .pi / 2)
        let to = Angle(radians: end - .pi / 2)
        path.addArc(center: center, radius: outer, startAngle: from, endAngle: to, clockwise: false)
        path.addArc(center: center, radius: inner, startAngle: to, endAngle: from, clockwise: true)
        path.closeSubpath()
        return path
    }
}
