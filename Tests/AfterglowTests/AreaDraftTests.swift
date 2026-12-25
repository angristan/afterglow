@testable import AfterglowCore
import Foundation
import Testing

private let office = """
{
  "id":"aacc7288-b499-497f-96d2-51f11a349ba0","metadata":{"name":"Office"},
  "configuration_type":"music","status":"inactive",
  "channels":[
    {"channel_id":0,"position":{"x":0,"y":0,"z":0},"members":[
      {"service":{"rtype":"entertainment","rid":"screen"},"index":0},
      {"service":{"rtype":"entertainment","rid":"shelf"},"index":0}]},
    {"channel_id":1,"position":{"x":1,"y":0,"z":0},"members":[
      {"service":{"rtype":"entertainment","rid":"screen"},"index":1},
      {"service":{"rtype":"entertainment","rid":"shelf"},"index":1}]}
  ],
  "locations":{"service_locations":[
    {"service":{"rtype":"entertainment","rid":"screen"},"equalization_factor":0.75,
     "position":{"x":0,"y":0.8,"z":0},"positions":[{"x":0,"y":0.8,"z":0}]},
    {"service":{"rtype":"entertainment","rid":"shelf"},
     "positions":[{"x":-1,"y":0.3,"z":1},{"x":-1,"y":-1,"z":1}]}
  ]}
}
"""

private func decodeArea(_ json: String = office) throws -> Area {
    try JSONDecoder().decode(Area.self, from: Data(json.utf8))
}

private func draft() throws -> AreaDraft {
    let source = try decodeArea()
    let renderers = try JSONDecoder().decode([AreaDraft.Renderer].self, from: Data("""
        [{"id":"screen","renderer":true,"segments":{"max_segments":7}},
         {"id":"shelf","renderer":true,"segments":{"max_segments":7}},
         {"id":"lamp","renderer":true},{"id":"proxy","renderer":false}]
        """.utf8))
    return try AreaDraft(source: source, areas: [source], renderers: renderers,
                         names: ["screen":"Display", "shelf":"Shelf", "lamp":"Lamp", "proxy":"Bridge"])
}

@Test func singleLightCopyUsesTheServiceEvenWhenAllChannelsAreShared() throws {
    var edit = try draft()
    let source = try #require(edit.source)
    #expect(edit.lights.map(\.name) == ["Display", "Shelf", "Lamp"])
    edit.include(1, false)
    #expect(edit.membershipChanged && edit.count == 1)
    let json = try edit.body(current: [source], copyName: "  Just the screen ")
    let data = Data(json.utf8)
    let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(body["configuration_type"] as? String == "music")
    #expect((body["metadata"] as? [String: String])?["name"] == "Just the screen")
    #expect(body["channels"] == nil && body["action"] == nil)
    struct Request: Decodable { let locations: LightLayout.Locations }
    let entries = try JSONDecoder().decode(Request.self, from: data).locations.service_locations
    #expect(entries.count == 1)
    let entry = try #require(entries.first)
    #expect(entry.service.rid == "screen" && entry.service.rtype == "entertainment")
    #expect(entry.equalization_factor == 0.75)
    #expect(entry.position == nil && entry.positions == [.init(x: 0, y: 0.8, z: 0)])
    #expect(!edit.matches(source))
    #expect(throws: Problem.self) { try edit.body(current: [source], copyName: "office") }
    edit.include(0, false)
    #expect(throws: Problem.self) { try edit.body(current: [source], copyName: nil) }
}

@Test func stripTranslationKeepsBothEndsInsideRoomAndPreservesLength() throws {
    var edit = try draft()
    let strip = edit.lights[1].positions
    let moved = AreaDraft.translated(strip, by: .init(x: 1.5, y: -0.75, z: 0.9))
    #expect(moved == [.init(x: 0.5, y: 0.3, z: 1), .init(x: 0.5, y: -1, z: 1)])
    edit.place(1, at: moved.reversed())
    #expect(edit.changed && !edit.membershipChanged)
    let json = try edit.body(current: [decodeArea()], copyName: nil)
    let body = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    #expect(Set(body.keys) == ["locations"])
    let locations = try #require(body["locations"] as? [String: Any])
    let entries = try #require(locations["service_locations"] as? [[String: Any]])
    let points = try #require(entries.last?["positions"] as? [[String: Double]])
    #expect(points.first?["y"] == -1 && points.last?["y"] == 0.3)
    edit.place(0, at: moved)
    #expect(edit.lights[0].positions.count == 1)
}

@Test func refuseStaleOrStreamingAreaEvenIfChannelIDsMatch() throws {
    let edit = try draft()
    let source = try #require(edit.source)
    #expect(edit.matches(source))
    let active = try decodeArea(office.replacingOccurrences(of: "inactive", with: "active"))
    let shifted = try decodeArea(office.replacingOccurrences(of: "0.8", with: "0.6"))
    let reassigned = try decodeArea(office.replacingOccurrences(of: #""index":1"#, with: #""index":2"#))
    #expect(!edit.matches(shifted))
    #expect(!source.hasSameLayout(as: reassigned))
    for current in [[active], [shifted], [reassigned], []] {
        #expect(throws: Problem.self) { try edit.body(current: current, copyName: nil) }
    }
}

@Test func blankAreaRequiresANameAndLightsAndOnlyCreates() throws {
    let renderers = try JSONDecoder().decode([AreaDraft.Renderer].self, from: Data(#"[{"id":"desk","renderer":true}]"#.utf8))
    var edit = try AreaDraft(source: nil, areas: [], renderers: renderers, names: ["desk":"Desk"])
    #expect(edit.count == 0)
    #expect(throws: Problem.self) { try edit.body(current: [], copyName: "Desk") }
    edit.include(0, true)
    #expect(throws: Problem.self) { try edit.body(current: [], copyName: nil) }
    let data = Data(try edit.body(current: [], copyName: "Desk").utf8)
    let request = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(request["configuration_type"] as? String == "screen")
    #expect(request["metadata"] as? [String: String] == ["name":"Desk"])
}

@Test func calibrationAveragesSharedLightsAndSurvivesLayoutChanges() throws {
    let edit = try draft()
    let settings = ["screen": Calibration(brightness: 0.5, warmth: 0.5)]
    let preview = RoomPreview(edit, calibration: settings)
    #expect(preview.corrections[0] == Calibration(brightness: 0.75, warmth: 0.25))
    var solo = edit
    solo.include(1, false)
    let single = RoomPreview(solo, calibration: settings)
    let color = single.corrections[0].apply(RGB(1, 1, 1))
    #expect(color.r == 0.5 && color.g == 0.5 && color.b < 0.5)
}

@Test func roomDragsPreserveTheGrabOffsetAndLockTheOtherAxes() throws {
    let anchor = Channel.Position(x: 0.1, y: 0.25, z: 0.5)
    let point = RoomGeometry.world(anchor)
    #expect(point.y > 0 && point.z < 0)
    for camera: SIMD3<Float> in [[3, 4, 6], [-5, 6, -2], [0, 2, 8]] {
        // Grab slightly off center. A drag across half the width and a quarter
        // of the depth must have the same effect from either side of the room.
        let start = point + SIMD3<Float>(0.08, 0, 0.02) - camera
        let end = start + SIMD3<Float>(1.65, 0, 0.525)
        let shift = try #require(RoomGeometry.translation(from: start, to: end * 0.5, camera: camera,
                                                          anchor: anchor, vertical: false))
        #expect(abs(shift.x - 1) < 0.0001 && abs(shift.y + 0.5) < 0.0001 && shift.z == 0)
        let height = try #require(RoomGeometry.translation(from: point - camera,
                                                           to: point - camera + [0, 0.39, 0],
                                                           camera: camera, anchor: anchor, vertical: true))
        #expect(height.x == 0 && height.y == 0 && abs(height.z - 0.5) < 0.0001)
    }
}

@Test func wallSnapKeepsAWholeStripRigidAndLeavesHeightAlone() {
    let strip = [Channel.Position(x: 0, y: 0, z: 0.98), .init(x: 0.5, y: 0, z: 0.98)]
    let delta = Channel.Position(x: 0.46, y: 0, z: 0)
    let snapped = AreaDraft.translated(strip, by: delta, snap: true)
    #expect(snapped == [.init(x: 0.5, y: 0, z: 0.98), .init(x: 1, y: 0, z: 0.98)])
    #expect(AreaDraft.translated(strip, by: delta)[1].x < 1)
}

@Test func previewUsesSharedChannelsUntilAnEditAndExcludesUncheckedLights() throws {
    var edit = try draft()
    let colors = [RGB(1, 0, 0), RGB(0, 0, 1)]
    let original = RoomPreview(edit).spots(colors: colors)
    #expect(original["shelf"]?.map(\.color) == colors)
    #expect(original["screen"]?.map(\.color) == colors)
    edit.include(0, false)
    edit.place(1, at: edit.lights[1].positions.reversed())
    let changed = RoomPreview(edit).spots(colors: colors)
    #expect(changed["screen"] == nil)
    #expect(changed["shelf"]?.first?.position.y == -1)
}
