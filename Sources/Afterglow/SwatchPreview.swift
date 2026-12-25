import AfterglowCore
import SwiftUI

@MainActor @Observable
final class SwatchPreview {
    @ObservationIgnored weak var anchor: NSView?
    @ObservationIgnored weak var mainWindow: NSWindow?
    private(set) var colors: [RGB] = []

    func update(_ blended: [RGB], brightness: Float) {
        func visible(_ window: NSWindow?) -> Bool {
            guard let window else { return false }
            return window.isVisible && window.occlusionState.contains(.visible)
        }
        guard visible(anchor?.window) || visible(mainWindow) else { return }
        let next = blended.map { $0.scaled(by: brightness) }
        if colors != next { colors = next }
    }

    func clear() {
        if !colors.isEmpty { colors = [] }
    }
}

// MenuBarExtra can keep the SwiftUI hierarchy alive while its window is hidden.
struct PanelAnchor: NSViewRepresentable {
    let preview: SwatchPreview

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        preview.anchor = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct LightMap: View {
    let preview: SwatchPreview
    let sample: Bool
    let zeroBrightness: Bool
    private let control: ((String?) -> Void)?
    private let channelCount: Int
    private let lights: [Light]
    @State private var hovered: [Int] = []

    private struct Marker {
        let point: CGPoint
        let colorIndex: Int
    }

    private struct Light {
        let name: String
        let service: String?
        let markers: [Marker]
        let shape: Path
        let hitArea: Path
        let isDot: Bool

        init(name: String, service: String?, markers: [Marker]) {
            self.name = name
            self.service = service
            self.markers = markers
            let first = markers[0].point
            isDot = markers.allSatisfy { $0.point == first }
            if isDot {
                let rect = CGRect(x: first.x - 7, y: first.y - 7, width: 14, height: 14)
                shape = Path(ellipseIn: rect)
                hitArea = Path(ellipseIn: rect.insetBy(dx: -4, dy: -4))
            } else {
                var line = Path()
                line.addLines(markers.map(\.point))
                shape = line.strokedPath(StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
                hitArea = line.strokedPath(StrokeStyle(lineWidth: 20, lineCap: .round, lineJoin: .round))
            }
        }
    }

    init(preview: SwatchPreview, channels: [Channel], layout: LightLayout?, names: [String: String],
         zeroBrightness: Bool, control: ((String?) -> Void)? = nil) {
        self.control = control
        self.preview = preview
        self.sample = layout == nil
        self.zeroBrightness = zeroBrightness
        channelCount = channels.count
        let paths = (layout ?? LightLayout(channels: channels)).paths
        lights = paths.enumerated().compactMap { index, path in
            guard let first = path.first else { return nil }
            let fallback = layout == nil ? "Sample zone \(index + 1)" : "Light \(index + 1)"
            let name = first.serviceID.flatMap { names[$0] } ?? fallback
            let markers = path.map { marker in
                let p = marker.position
                let point = layout == nil
                    ? CGPoint(x: 108 * CGFloat(p.x), y: -56 * CGFloat(p.z))
                    : Self.project(x: p.x, y: p.y, z: p.z)
                return Marker(point: point, colorIndex: marker.colorIndex)
            }
            return Light(name: name, service: first.serviceID, markers: markers)
        }
    }

    private func hits(at point: CGPoint) -> [Int] {
        let exact = lights.indices.filter { lights[$0].shape.contains(point) }
        return exact.isEmpty ? lights.indices.filter { lights[$0].hitArea.contains(point) } : exact
    }

    // View the room at an angle so lights at different depths remain distinct.
    private static func project(x: Float, y: Float, z: Float) -> CGPoint {
        func unit(_ value: Float) -> CGFloat { CGFloat(max(-1, min(1, value))) }
        return CGPoint(x: 100 * unit(x) + 28 * unit(y), y: -32 * unit(z) - 26 * unit(y))
    }

    var body: some View {
        let colors = preview.colors.map { Color(red: Double($0.r), green: Double($0.g), blue: Double($0.b)) }
        let label = hovered.filter { lights.indices.contains($0) }.map { lights[$0].name }.joined(separator: ", ")
        VStack(spacing: 0) {
            HStack {
                if label.isEmpty {
                    Text(control != nil ? "Click a light to adjust" : (sample ? "Sample layout" : "Room layout"))
                        .fontWeight(.medium)
                    Spacer()
                    if control == nil && zeroBrightness {
                        Text("Raise brightness to see colors")
                    } else if control == nil {
                        Text(channelCount == 1 ? "1 channel" : "\(channelCount) channels")
                    }
                } else {
                    Text(label).fontWeight(.semibold).foregroundStyle(.primary)
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                if let control {
                    Button("All lights", systemImage: "lightbulb.2") { control(nil) }
                        .buttonStyle(.plain).foregroundStyle(Color.accentColor).fixedSize()
                        .help("Control every light in this entertainment area.")
                }
            }
            .font(.caption).foregroundStyle(.secondary).frame(height: 15)
            .padding(.horizontal, 12).padding(.top, 8)

            ZStack {
                if sample {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(.primary.opacity(0.045))
                        .stroke(.secondary.opacity(0.55), lineWidth: 1.5)
                        .frame(width: 154, height: 76)
                    Capsule().fill(.secondary.opacity(0.55))
                        .frame(width: 36, height: 3).offset(y: 44)
                }
                GeometryReader { proxy in
                    lightLayer(colors: colors)
                        .contentShape(Rectangle())
                        .onTapGesture { point in
                            let local = CGPoint(x: point.x - proxy.size.width / 2, y: point.y - proxy.size.height / 2)
                            guard let index = hits(at: local).last, let service = lights[index].service else { return }
                            control?(service)
                        }
                        .onContinuousHover { phase in
                            if case .active(let point) = phase {
                                let center = CGPoint(x: point.x - proxy.size.width / 2,
                                                     y: point.y - proxy.size.height / 2)
                                let next = hits(at: center)
                                if next != hovered { hovered = next }
                            } else {
                                hovered = []
                            }
                        }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        .help(label.isEmpty ? "Hover over a light to identify it." : label)
        .onDisappear { hovered = [] }
    }

    private func lightLayer(colors: [Color]) -> some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            if !sample { drawRoom(in: &context) }
            let live = colors.count == channelCount
            for (index, light) in lights.enumerated() {
                let path = light.markers
                let highlighted = hovered.contains(index)
                if highlighted {
                    // Outlining a stroked path exposes the overlapping edges at bends.
                    context.fill(light.hitArea, with: .color(.primary.opacity(0.14)))
                }
                if light.isDot {
                    let idle: Color = highlighted ? .primary.opacity(0.8) : .secondary
                    context.fill(light.shape, with: .color(live ? colors[path[0].colorIndex] : idle))
                    context.stroke(light.shape, with: .color(.primary.opacity(0.55)), lineWidth: 1)
                    continue
                }
                context.fill(light.shape, with: .color(.primary.opacity(highlighted ? 0.8 : 0.45)))
                guard live else { continue }
                // Draw the joints first so round caps don't cover the next gradient.
                for marker in path {
                    let point = marker.point
                    let joint = CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10)
                    context.fill(Path(ellipseIn: joint), with: .color(colors[marker.colorIndex]))
                }
                for (a, b) in zip(path, path.dropFirst()) {
                    let start = a.point, end = b.point
                    guard start != end else { continue }
                    var segment = Path()
                    segment.addLines([start, end])
                    let gradient = Gradient(colors: [colors[a.colorIndex], colors[b.colorIndex]])
                    context.stroke(segment, with: .linearGradient(gradient, startPoint: start, endPoint: end),
                                   lineWidth: 10)
                }
            }
        }
        .accessibilityLabel("Light positions and colors")
    }

    private func drawRoom(in context: inout GraphicsContext) {
        let corners: [(Float, Float)] = [(-1, -1), (-1, 1), (1, 1), (1, -1)]
        let floor = corners.map { Self.project(x: $0.0, y: $0.1, z: -1) }
        let ceiling = corners.map { Self.project(x: $0.0, y: $0.1, z: 1) }
        var room = Path()
        room.addLines(floor)
        room.closeSubpath()
        context.fill(room, with: .color(.primary.opacity(0.06)))
        room.addLines(ceiling)
        room.closeSubpath()
        for (bottom, top) in zip(floor, ceiling) {
            room.move(to: bottom)
            room.addLine(to: top)
        }
        context.stroke(room, with: .color(.secondary.opacity(0.4)), lineWidth: 1)
    }
}
