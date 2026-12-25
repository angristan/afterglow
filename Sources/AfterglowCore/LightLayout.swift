/// Hue can assign one color channel to several segments, even across lights.
/// Keep the original color index for each point on each light.
public struct LightLayout: Sendable {
    public struct Point: Sendable {
        public let colorIndex: Int
        public let position: Channel.Position
        public let serviceID: String?
    }

    public let paths: [[Point]]

    struct Locations: Codable, Sendable, Equatable {
        struct Placement: Codable, Sendable, Equatable {
            let service: Channel.Member.Service
            let positions: [Channel.Position]?
            let position: Channel.Position?
            let equalization_factor: Float?

            var anchors: [Channel.Position] {
                if let positions, !positions.isEmpty { return positions }
                return position.map { [$0] } ?? []
            }
        }
        let service_locations: [Placement]
    }

    public init(channels: [Channel]) {
        self.init(channels: channels, locations: nil)
    }

    init(channels: [Channel], locations: Locations?) {
        var groups: [String: [(segment: Int, color: Int)]] = [:]
        var order: [String] = []
        var paths: [[Point]] = []
        for (index, channel) in channels.enumerated() {
            var assigned = false
            for member in channel.members ?? [] {
                guard let id = member.service?.rid, !id.isEmpty,
                      let segment = member.index, segment >= 0 else { continue }
                if groups[id] == nil { order.append(id) }
                groups[id, default: []].append((segment, index))
                assigned = true
            }
            if !assigned {
                paths.append([Point(colorIndex: index, position: channel.position, serviceID: nil)])
            }
        }

        for id in order {
            let members = groups[id, default: []].sorted { $0.segment < $1.segment }
            let placement = locations?.service_locations.first { $0.service.rid == id }
            let positions = placement?.anchors ?? []
            // Don't join across missing or conflicting segment assignments.
            guard members.enumerated().allSatisfy({ $0.offset == $0.element.segment }) else {
                for member in members {
                    paths.append([Point(colorIndex: member.color, position: channels[member.color].position,
                                        serviceID: id)])
                }
                continue
            }
            let path = members.map { member in
                let position: Channel.Position
                if positions.count == members.count {
                    position = positions[member.segment]
                } else if positions.count == 2, members.count > 2 {
                    // The bridge gives endpoints, but not individual segment lengths.
                    let a = positions[0], b = positions[1]
                    let t = Float(member.segment) / Float(members.count - 1)
                    position = .init(x: a.x + (b.x - a.x) * t,
                                     y: a.y + (b.y - a.y) * t,
                                     z: a.z + (b.z - a.z) * t)
                } else {
                    // A single anchor cannot describe the shape of a multi-zone light.
                    position = channels[member.color].position
                }
                return Point(colorIndex: member.color, position: position, serviceID: id)
            }
            paths.append(path)
        }
        self.paths = paths
    }
}
