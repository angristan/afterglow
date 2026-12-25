import AfterglowCore
import RealityKit
import SwiftUI

struct RoomOrbit: Equatable {
    var azimuth: Float = 0.48
    var elevation: Float = 0.55

    var eye: SIMD3<Float> {
        let radius: Float = 8
        let horizontal = radius * cos(elevation)
        return [horizontal * sin(azimuth), radius * sin(elevation), horizontal * cos(azimuth)]
    }
}

struct RoomLight {
    let id: String
    let service: String?
    let name: String
    let positions: [Channel.Position]
    let included: Bool

    init(_ light: AreaDraft.Light) {
        id = light.id
        service = light.id
        name = light.name
        positions = light.positions
        included = light.included
    }

    init(_ path: [LightLayout.Point], id: String, name: String) {
        self.id = id
        service = path.first?.serviceID
        self.name = name
        positions = path.map(\.position)
        included = true
    }
}

struct PlacementRoom: NSViewRepresentable {
    let lights: [RoomLight]
    @Binding var selected: Int
    @Binding var anchor: Int
    @Binding var orbit: RoomOrbit
    let spots: [String: [RoomPreview.Spot]]
    var snap = false
    var editing: (Bool) -> Void = { _ in }
    var move: ((Int, [Channel.Position]) -> Void)?
    var select: ((Int) -> Void)?

    func makeNSView(context: Context) -> RoomView { RoomView(model: self) }

    func updateNSView(_ view: RoomView, context: Context) {
        view.update(self, dark: context.environment.colorScheme == .dark, enabled: context.environment.isEnabled)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RoomView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 520, height: 320))
    }
}

@MainActor
final class RoomView: NSView {
    let scene = ARView(frame: .zero)
    private let camera = PerspectiveCamera()
    private let room = AnchorEntity(world: .zero)
    private var darkMode: Bool?
    private var orbit: RoomOrbit?
    private let controls: RoomControls

    init(model: PlacementRoom) {
        controls = RoomControls(scene: scene, model: model)
        super.init(frame: .zero)
        wantsLayer = true
        scene.scene.addAnchor(room)
        for view in [scene, controls] as [NSView] {
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { nil }

    func update(_ model: PlacementRoom, dark: Bool, enabled: Bool) {
        if darkMode != dark {
            darkMode = dark
            buildRoom(dark: dark)
        }
        if orbit != model.orbit {
            orbit = model.orbit
            positionCamera(model.orbit)
        }
        controls.model = model
        controls.enabled = enabled
        controls.needsDisplay = true
    }

    private func positionCamera(_ orbit: RoomOrbit) {
        camera.look(at: [0, -0.07, 0], from: orbit.eye, relativeTo: nil)
        // Keep the nearest floor corner and the highest handle inside the view as it turns.
        let size = RoomGeometry.halfSize
        var tangent: Float = 0.24
        for x in [-size.x, size.x] {
            for y in [-size.y, size.y] {
                for z in [-size.z, size.z] {
                    let corner = camera.convert(position: [x, y, z], from: nil)
                    let margin: Float = corner.y < 0 ? 0.77 : 0.89
                    tangent = max(tangent, abs(corner.y / corner.z) / margin)
                }
            }
        }
        camera.camera.fieldOfViewInDegrees = 360 * atan(tangent) / .pi
    }

    private func buildRoom(dark: Bool) {
        room.children.removeAll()
        room.addChild(camera)
        let size = RoomGeometry.halfSize
        func gray(_ value: CGFloat) -> NSColor { NSColor(white: value, alpha: 1) }
        scene.environment.background = .color(gray(dark ? 0.16 : 0.95))
        let edge = gray(dark ? 0.43 : 0.65)
        let grid = gray(dark ? 0.32 : 0.78)
        func box(_ dimensions: SIMD3<Float>, at center: SIMD3<Float>, color: NSColor, radius: Float = 0) {
            let mesh = MeshResource.generateBox(size: dimensions, cornerRadius: radius)
            let entity = ModelEntity(mesh: mesh, materials: [UnlitMaterial(color: color)])
            entity.position = center
            room.addChild(entity)
        }
        box([2 * size.x, 0.04, 2 * size.z], at: [0, -size.y - 0.02, 0],
            color: gray(dark ? 0.235 : 0.87), radius: 0.018)
        for step in -3...3 {
            box([0.009, 0.006, 2 * size.z], at: [Float(step) * size.x / 4, -size.y, 0], color: grid)
        }
        for step in -2...2 {
            box([2 * size.x, 0.006, 0.009], at: [0, -size.y, Float(step) * size.z / 3], color: grid)
        }
        for x in [-size.x, size.x] {
            for z in [-size.z, size.z] {
                box([0.012, 2 * size.y, 0.012], at: [x, 0, z], color: edge)
            }
        }
        for y in [-size.y, size.y] {
            for z in [-size.z, size.z] {
                box([2 * size.x, 0.012, 0.012], at: [0, y, z], color: edge)
            }
            for x in [-size.x, size.x] {
                box([0.012, 0.012, 2 * size.z], at: [x, y, 0], color: edge)
            }
        }

        let frame = gray(0.10)
        let z = -size.z
        box([1.54, 0.90, 0.09], at: [0, 0, z], color: frame, radius: 0.042)
        box([1.45, 0.815, 0.02], at: [0, 0, z + 0.048],
            color: NSColor(srgbRed: 0.34, green: 0.43, blue: 0.61, alpha: 1), radius: 0.009)
        box([0.15, 0.36, 0.08], at: [0, -0.59, z], color: gray(0.32))
        box([0.64, 0.045, 0.24], at: [0, -size.y + 0.025, z + 0.06], color: frame, radius: 0.02)
    }
}

/// Use the scene camera for both projection and picking. Handles stay the same
/// size on screen, even for lights behind the display or at the far wall.
@MainActor
private final class RoomControls: NSView {
    private enum Target {
        case light(Int, point: Int?)
        case height
        case orbit
    }

    private struct Drag {
        let target: Target
        let start: CGPoint
        let orbit: RoomOrbit
        let positions: [Channel.Position]
        let index: Int
        let anchor: Int
    }

    private let scene: ARView
    var model: PlacementRoom
    var enabled = true
    private var drag: Drag?
    private var hovered: Int?
    private var tracking: NSTrackingArea?

    init(scene: ARView, model: PlacementRoom) {
        self.scene = scene
        self.model = model
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    private var lights: [RoomLight] { model.lights }
    private var order: [Int] {
        let visible = lights.indices.filter { lights[$0].included }
        return visible.filter { $0 != model.selected } + visible.filter { $0 == model.selected }
    }

    private func project(_ point: Channel.Position) -> CGPoint? {
        scene.project(RoomGeometry.world(point))
    }

    private func heightHandle(_ point: CGPoint) -> CGPoint {
        let right = CGPoint(x: point.x + 35, y: point.y)
        let left = CGPoint(x: point.x - 35, y: point.y)
        if left.x < 14 { return right }
        if right.x > bounds.maxX - 14 { return left }
        let points = lights[model.selected].positions.compactMap(project)
        return points.contains { $0.x > point.x && abs($0.y - point.y) < abs($0.x - point.x) } ? left : right
    }

    private func target(at cursor: CGPoint) -> Target {
        if model.move != nil, lights.indices.contains(model.selected), lights[model.selected].included,
           lights[model.selected].positions.indices.contains(model.anchor),
           let p = project(lights[model.selected].positions[model.anchor]),
           heightHandle(p).distance(to: cursor) < 14 { return .height }
        for index in order.reversed() {
            let points = lights[index].positions.compactMap(project)
            if let nearest = points.indices.min(by: { points[$0].distance(to: cursor) < points[$1].distance(to: cursor) }),
               points[nearest].distance(to: cursor) < 14 {
                return .light(index, point: nearest)
            }
            let path = CGMutablePath()
            path.addLines(between: points)
            if path.copy(strokingWithWidth: 18, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(cursor) {
                return .light(index, point: nil)
            }
        }
        return .orbit
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow,
                                                        .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard enabled else { return }
        let previous = hovered
        switch target(at: convert(event.locationInWindow, from: nil)) {
        case .height: hovered = model.selected; NSCursor.resizeUpDown.set()
        case .light(let index, _):
            hovered = index
            let cursor = lights[index].service == nil ? NSCursor.arrow : NSCursor.pointingHand
            (model.move == nil ? cursor : NSCursor.openHand).set()
        case .orbit: hovered = nil; NSCursor.arrow.set()
        }
        if hovered != previous { needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        NSCursor.arrow.set()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard enabled else { return }
        let cursor = convert(event.locationInWindow, from: nil)
        let target = target(at: cursor)
        var index = model.selected, anchor = model.anchor
        if case .light(let i, let point) = target {
            if model.move == nil {
                model.select?(i)
                return
            }
            index = i
            anchor = point ?? 0
            model.anchor = anchor
            model.selected = index
        }
        drag = Drag(target: target, start: cursor, orbit: model.orbit, positions: lights.indices.contains(index) ? lights[index].positions : [],
                    index: index, anchor: anchor)
        model.editing(true)
        hovered = nil
        NSCursor.closedHand.set()
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard enabled, let drag else { return }
        let cursor = convert(event.locationInWindow, from: nil)
        let vertical: Bool
        let point: Int?
        switch drag.target {
        case .orbit:
            var orbit = drag.orbit
            orbit.azimuth -= Float(cursor.x - drag.start.x) * 0.009
            orbit.elevation = min(1.23, max(0.27, orbit.elevation + Float(cursor.y - drag.start.y) * 0.007))
            model.orbit = orbit
            return
        case .height: vertical = true; point = drag.anchor
        case .light(_, let endpoint): vertical = false; point = endpoint
        }
        let destination = vertical ? CGPoint(x: drag.start.x, y: cursor.y) : cursor
        guard let start = scene.ray(through: drag.start), let end = scene.ray(through: destination),
              let delta = RoomGeometry.translation(from: start.direction, to: end.direction, camera: start.origin,
                                                    anchor: drag.positions[drag.anchor], vertical: vertical) else { return }
        var points = drag.positions
        if let point {
            points[point] = AreaDraft.translated([points[point]], by: delta, snap: model.snap)[0]
        } else {
            points = AreaDraft.translated(points, by: delta, snap: model.snap)
        }
        model.move?(drag.index, points)
    }

    override func mouseUp(with event: NSEvent) {
        drag = nil
        model.editing(false)
        mouseMoved(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for path in model.spots.values { glow(path, in: context) }
        for index in order {
            let light = lights[index]
            let points = light.positions.compactMap(project)
            guard points.count == light.positions.count else { continue }
            let selected = index == model.selected
            let color: NSColor = selected ? .controlAccentColor : .systemGray
            if model.move == nil {
                drawLight(light, points: points, highlighted: selected || hovered == index, in: context)
                continue
            }
            for (position, point) in zip(light.positions, points) {
                var base = position
                base.z = -1
                guard let foot = project(base) else { continue }
                context.setStrokeColor(color.withAlphaComponent(0.75).cgColor)
                context.setLineWidth(1.5)
                context.setLineDash(phase: 0, lengths: [3, 4])
                context.strokeLineSegments(between: [foot, point])
                context.setLineDash(phase: 0, lengths: [])
                context.setFillColor(color.cgColor)
                context.fillEllipse(in: CGRect(x: foot.x - 5, y: foot.y - 2.5, width: 10, height: 5))
            }
            let samples = model.spots[light.id] ?? []
            if samples.count > 1 {
                strip(samples, in: context)
            } else if points.count > 1 {
                context.setStrokeColor(color.cgColor)
                context.setLineWidth(8)
                context.addLines(between: points)
                context.strokePath()
            }
            for (i, p) in points.enumerated() {
                let sample = i == 0 ? samples.first : samples.last
                context.setFillColor(samples.count == 1 ? (sample?.color.displayColor ?? color).cgColor : color.cgColor)
                context.setStrokeColor(NSColor.white.cgColor)
                context.setLineWidth(1.5)
                let circle = CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18)
                context.fillEllipse(in: circle)
                context.strokeEllipse(in: circle)
                if points.count > 1 { label("\(i + 1)", at: p) }
                if selected && i == model.anchor {
                    context.setStrokeColor(color.cgColor)
                    context.setLineWidth(2)
                    context.strokeEllipse(in: circle.insetBy(dx: -3, dy: -3))
                    let handle = heightHandle(p)
                    context.strokeLineSegments(between: [CGPoint(x: p.x + (handle.x > p.x ? 13 : -13), y: p.y), handle])
                    context.setFillColor(color.cgColor)
                    context.fillEllipse(in: CGRect(x: handle.x - 11, y: handle.y - 11, width: 22, height: 22))
                    label("↕", at: handle, size: 15)
                }
            }
            if hovered == index, let point = points.first {
                label(light.name, at: CGPoint(x: point.x, y: point.y + (point.y > bounds.height - 42 ? -27 : 27)),
                      background: true)
            }
        }
    }

    private func drawLight(_ light: RoomLight, points: [CGPoint], highlighted: Bool, in context: CGContext) {
        guard let first = points.first else { return }
        let samples = model.spots[light.id] ?? []
        let dot = points.allSatisfy { $0 == first }
        func paint(_ color: NSColor, width: CGFloat) {
            if dot {
                context.setFillColor(color.cgColor)
                context.fillEllipse(in: CGRect(x: first.x - width / 2, y: first.y - width / 2, width: width, height: width))
            } else {
                context.setStrokeColor(color.cgColor)
                context.setLineWidth(width)
                context.addLines(between: points)
                context.strokePath()
            }
        }
        paint((highlighted ? NSColor.controlAccentColor : NSColor.labelColor).withAlphaComponent(highlighted ? 0.6 : 0.2),
              width: (dot ? 18 : 11) + (highlighted ? 5 : 0))
        if !dot && samples.count > 1 {
            strip(samples, in: context)
        } else {
            paint(samples.first?.color.displayColor ?? .systemGray, width: dot ? 15 : 9)
        }
        if highlighted { label(light.name, at: CGPoint(x: first.x, y: first.y + (first.y > bounds.height - 42 ? -27 : 27)), background: true) }
    }

    private func glow(_ samples: [RoomPreview.Spot], in context: CGContext) {
        let space = CGColorSpaceCreateDeviceRGB()
        for sample in samples {
            let p = sample.position
            let wall = max(abs(p.x), abs(p.y), abs(p.z))
            guard wall > 0.4 else { continue }
            var surface = p
            let axis: WritableKeyPath<Channel.Position, Float> = wall == abs(p.y) ? \.y : (wall == abs(p.x) ? \.x : \.z)
            let side: Float = p[keyPath: axis] < 0 ? -1 : 1
            surface[keyPath: axis] = side
            guard let center = project(surface) else { continue }
            let corners: [Channel.Position] = [(-1, -1), (-1, 1), (1, 1), (1, -1)].map { (u: Float, v: Float) in
                if axis == \.y { return .init(x: u, y: side, z: v) }
                if axis == \.x { return .init(x: side, y: u, z: v) }
                return .init(x: u, y: v, z: side)
            }
            let color = sample.color.displayColor
            let colors = [color.withAlphaComponent(CGFloat(wall) * 0.38).cgColor,
                          color.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: nil) else { continue }
            context.saveGState()
            context.addLines(between: corners.compactMap(project))
            context.clip()
            context.setBlendMode(.screen)
            context.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                       endCenter: center, endRadius: 66, options: [])
            context.restoreGState()
        }
    }

    private func strip(_ samples: [RoomPreview.Spot], in context: CGContext) {
        let space = CGColorSpaceCreateDeviceRGB()
        context.saveGState()
        context.setLineWidth(9)
        for (a, b) in zip(samples, samples.dropFirst()) {
            guard let start = project(a.position), let end = project(b.position), start != end else { continue }
            let colors = [a.color.displayColor.cgColor, b.color.displayColor.cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: nil) else { continue }
            context.saveGState()
            context.move(to: start)
            context.addLine(to: end)
            context.replacePathWithStrokedPath()
            context.clip()
            context.drawLinearGradient(gradient, start: start, end: end,
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            context.restoreGState()
        }
        context.restoreGState()
    }

    private func label(_ text: String, at point: CGPoint, size: CGFloat = 11, background: Bool = false) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: NSColor.white
        ]
        let extent = text.size(withAttributes: attributes)
        let x = min(bounds.width - extent.width - 10, max(10, point.x - extent.width / 2))
        let rect = CGRect(origin: CGPoint(x: x, y: point.y - extent.height / 2), size: extent)
        if background {
            NSColor.black.withAlphaComponent(0.8).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: -6, dy: -3), xRadius: 5, yRadius: 5).fill()
        }
        text.draw(in: rect, withAttributes: attributes)
    }
}

private extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }
}

private extension RGB {
    var displayColor: NSColor { NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1) }
}
