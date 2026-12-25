import Foundation

public struct RoomPreview {
    public struct Spot: Equatable, Sendable {
        public let position: Channel.Position
        public let color: RGB
        public init(position: Channel.Position, color: RGB) {
            self.position = position
            self.color = color
        }
    }

    public let sampler: ColorSampler
    public let corrections: [Calibration]
    private let paths: [String: [(position: Channel.Position, index: Int)]]

    public init(_ draft: AreaDraft, preferEdges: Bool = false, calibration: [String: Calibration] = [:]) {
        var channels = draft.changed ? [] : draft.source?.channels ?? []
        var adjustments = channels.map { Calibration.forChannel($0, settings: calibration) }
        var paths = [String: [(Channel.Position, Int)]]()
        for light in draft.lights where light.included {
            let path = draft.source?.layout.paths.first { $0.first?.serviceID == light.id } ?? []
            if !draft.changed {
                paths[light.id] = path.map { ($0.position, $0.colorIndex) }
                continue
            }
            // Until Hue recalculates shared channels, estimate each light separately.
            var positions = light.positions
            if positions.count == 1, path.count > 1, let original = light.original.first {
                let p = positions[0]
                positions = path.map {
                    AreaDraft.translated([$0.position], by: .init(x: p.x - original.x, y: p.y - original.y,
                                                                  z: p.z - original.z))[0]
                }
            } else if positions.count == 2 {
                let a = positions[0], b = positions[1], count = max(2, path.isEmpty ? 7 : path.count)
                positions = (0..<count).map { i in
                    let t = Float(i) / Float(count - 1)
                    return .init(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y), z: a.z + t * (b.z - a.z))
                }
            }
            for p in positions {
                paths[light.id, default: []].append((p, channels.count))
                // Only the position is used for sampling. These never go to the bridge.
                channels.append(Channel(id: 0, position: p))
                adjustments.append(calibration[light.id] ?? Calibration())
            }
        }
        self.paths = paths
        corrections = adjustments
        sampler = ColorSampler(width: 256, height: 144, channels: channels, preferEdges: preferEdges)
    }

    public func spots(colors: [RGB]) -> [String: [Spot]] {
        paths.mapValues { path in path.map { Spot(position: $0.position, color: colors[$0.index]) } }
    }
}
