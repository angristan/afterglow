import Foundation

/// Edit the bridge's placement anchors. Channels can mix segments from several
/// lights, so they cannot be used to reconstruct a writable configuration.
public struct AreaDraft: Sendable {
    public struct Light: Identifiable, Sendable, Equatable {
        public let id: String
        public let name: String
        public let segmented: Bool
        public let original: [Channel.Position]
        public fileprivate(set) var positions: [Channel.Position]
        public fileprivate(set) var included: Bool
        fileprivate let equalization: Float?

        public let canChooseShape: Bool
    }

    struct Renderer: Decodable {
        struct Segments: Decodable { let max_segments: Int }
        let id: String
        let renderer: Bool
        let segments: Segments?
    }

    let source: Area?
    public var isNew: Bool { source == nil }
    public private(set) var lights: [Light]
    public var name: String { source?.name ?? "New Area" }
    public var count: Int { lights.filter(\.included).count }
    public var membershipChanged: Bool { lights.contains { $0.included == $0.original.isEmpty } }
    public var changed: Bool { membershipChanged || lights.contains { $0.included && $0.positions != $0.original } }

    init(source: Area?, areas: [Area], renderers: [Renderer], names: [String: String]) throws {
        let placements = source?.locations?.service_locations ?? []
        if let source {
            guard source.status == "inactive" else { throw Problem("Stop sync before editing this area.") }
            guard !placements.isEmpty else {
                throw Problem("The bridge didn’t provide editable light positions for this area.")
            }
        }
        self.source = source
        var available = [String: Renderer]()
        for item in renderers where item.renderer { available[item.id] = item }
        var result = [Light]()
        for placement in placements {
            let points = placement.anchors
            guard let id = placement.service.rid, placement.service.rtype == "entertainment",
                  let renderer = available.removeValue(forKey: id), Self.valid(points) else {
                throw Problem("A light or its position is unavailable. Check this area in the Hue app.")
            }
            result.append(Light(id: id, name: names[id] ?? "Light \(result.count + 1)",
                                segmented: (renderer.segments?.max_segments ?? 1) > 1,
                                original: points, positions: points, included: true,
                                equalization: placement.equalization_factor, canChooseShape: false))
        }
        if let source, !Self.hasMembers(result, in: source) {
            throw Problem("The bridge’s channel assignments don’t match the light positions.")
        }
        let otherPlacements = areas.flatMap { $0.locations?.service_locations ?? [] }
        for id in available.keys.sorted(by: { (names[$0] ?? $0) < (names[$1] ?? $1) }) {
            guard let name = names[id] else { continue }
            let known = otherPlacements.first { $0.service.rid == id && Self.valid($0.anchors) }
            let points = known?.anchors ?? [.init(x: 0, y: 0, z: 0)]
            let segmented = (available[id]?.segments?.max_segments ?? 1) > 1
            result.append(Light(id: id, name: name, segmented: segmented, original: [],
                                positions: points, included: false, equalization: nil,
                                canChooseShape: known == nil && segmented))
        }
        guard !result.isEmpty else { throw Problem("No entertainment lights found. Reconnect the bridge.") }
        lights = result
    }

    private static func valid(_ points: [Channel.Position]) -> Bool {
        !points.isEmpty && points.allSatisfy { p in
            (-1...1).contains(p.x) && (-1...1).contains(p.y) && (-1...1).contains(p.z)
        }
    }

    private static func hasMembers(_ lights: [Light], in area: Area) -> Bool {
        var ids = Set<String>()
        for channel in area.channels {
            guard let members = channel.members, !members.isEmpty else { return false }
            for member in members {
                guard let id = member.service?.rid, member.service?.rtype == "entertainment" else { return false }
                ids.insert(id)
            }
        }
        return ids == Set(lights.filter(\.included).map(\.id))
    }

    public mutating func include(_ index: Int, _ included: Bool) {
        lights[index].included = included
    }

    public mutating func place(_ index: Int, at points: [Channel.Position]) {
        let light = lights[index]
        guard points.count == light.positions.count || (light.canChooseShape && points.count <= 2),
              Self.valid(points) else { return }
        lights[index].positions = points
    }

    /// Clamp a translation once for the whole strip so it keeps its shape at a wall.
    public static func translated(_ points: [Channel.Position], by delta: Channel.Position,
                                  snap: Bool = false) -> [Channel.Position] {
        func shift(_ axis: KeyPath<Channel.Position, Float>) -> Float {
            let values = points.map { $0[keyPath: axis] }
            let high = 1 - (values.max() ?? 0), low = -1 - (values.min() ?? 0)
            let offset = min(high, max(low, delta[keyPath: axis]))
            guard snap, offset != 0 else { return offset }
            if min(high - offset, offset - low) < 0.07 { return high - offset < offset - low ? high : low }
            return offset
        }
        let x = shift(\.x), y = shift(\.y), z = shift(\.z)
        return points.map { .init(x: $0.x + x, y: $0.y + y, z: $0.z + z) }
    }

    func body(current: [Area], copyName: String?) throws -> String {
        struct Update: Encodable {
            struct Metadata: Encodable { let name: String }
            let metadata: Metadata?
            let configuration_type: String?
            let locations: LightLayout.Locations
        }
        if let source {
            guard let area = current.first(where: { $0.id == source.id }),
                  area.name == name, area.hasSameLayout(as: source) else {
                throw Problem("This area changed. Close the editor and reopen it to load the latest layout.")
            }
            guard area.status == "inactive" else { throw Problem("Stop sync before saving this area.") }
        } else if copyName == nil {
            throw Problem("Enter a name for the new area.")
        }
        guard count > 0 else { throw Problem("Select at least one light.") }
        var metadata: Update.Metadata?
        if let copyName {
            let title = copyName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !current.contains(where: { $0.name.localizedCaseInsensitiveCompare(title) == .orderedSame }) else {
                throw Problem("Enter a new area name that isn’t already in use.")
            }
            guard isNew || source?.configurationType != nil else { throw Problem("The bridge didn’t report the area type.") }
            metadata = .init(name: title)
        }
        let placements = lights.filter(\.included).map {
            LightLayout.Locations.Placement(service: .init(rid: $0.id, rtype: "entertainment"),
                                            positions: $0.positions, position: nil, equalization_factor: $0.equalization)
        }
        let update = Update(metadata: metadata, configuration_type: metadata == nil ? nil : source?.configurationType ?? "screen",
                            locations: .init(service_locations: placements))
        return String(decoding: try JSONEncoder().encode(update), as: UTF8.self)
    }

    func matches(_ saved: Area) -> Bool {
        guard let placements = saved.locations?.service_locations, placements.count == count,
              Self.hasMembers(lights, in: saved) else { return false }
        return lights.filter(\.included).allSatisfy { light in
            guard let actual = placements.first(where: { $0.service.rid == light.id })?.anchors,
                  actual.count == light.positions.count else { return false }
            // Hue rounds the coordinates when storing them.
            return zip(actual, light.positions).allSatisfy { a, b in
                max(abs(a.x - b.x), abs(a.y - b.y), abs(a.z - b.z)) < 0.001
            }
        }
    }
}

extension Bridge {
    public func draft(for id: UUID?, names: [String: String], credentials: Credentials) async throws -> AreaDraft {
        async let inventory = request("clip/v2/resource/entertainment", pin: credentials.fingerprint,
                                      key: credentials.username)
        let current = try await areas(credentials)
        let area = current.first { $0.id == id }
        if id != nil && area == nil { throw Problem("This area no longer exists.") }
        let renderers = try await Response<AreaDraft.Renderer>.parse(inventory.0)
        return try AreaDraft(source: area, areas: current, renderers: renderers, names: names)
    }

    public func save(_ draft: AreaDraft, copyName: String?, credentials: Credentials) async throws -> (areas: [Area], id: UUID) {
        struct Resource: Decodable { let rid: UUID; let rtype: String }
        let current = try await areas(credentials)
        let body = try draft.body(current: current, copyName: copyName)
        let creating = copyName != nil
        var path = Self.resource
        if !creating, let source = draft.source { path += "/" + source.id.uuidString.lowercased() }
        try Task.checkCancellation()
        let (data, _) = try await request(path, pin: credentials.fingerprint, key: credentials.username,
                                          method: creating ? "POST" : "PUT", body: body)
        let results = try Response<Resource>.parse(data).filter { $0.rtype == "entertainment_configuration" }
        guard results.count == 1, let id = results.first?.rid,
              creating ? !current.contains(where: { $0.id == id }) : id == draft.source?.id,
              let refreshed = try? await areas(credentials),
              let saved = refreshed.first(where: { $0.id == id }), draft.matches(saved) else {
            throw Problem("Couldn’t verify the saved layout. Reconnect and check the area before trying again.")
        }
        return (refreshed, id)
    }
}
