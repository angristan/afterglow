@testable import AfterglowCore
import Foundation
import Testing

private struct TestArea {
    let desk = UUID(), shelf = UUID(), outside = UUID()
    let id = UUID()

    func snapshot(second: UUID? = nil, mode: String = "normal", brightness: Int = 64) throws -> ManualLights {
        let area = try JSONDecoder().decode(Area.self, from: Data("""
        {"id":"\(id)","name":"Office","status":"inactive","channels":[
          {"channel_id":9,"position":{"x":0,"y":0,"z":0},"members":[
            {"service":{"rid":"a"},"index":0},{"service":{"rid":"b"},"index":0}]},
          {"channel_id":4,"position":{"x":1,"y":0,"z":0},"members":[{"service":{"rid":"a"},"index":1}]}
        ]}
        """.utf8))
        let devices = try Bridge.devices(from: Data("""
            {"errors":[],"data":[
              {"services":[{"rtype":"light","rid":"\(second ?? shelf)"},{"rtype":"entertainment","rid":"b"}]},
              {"services":[{"rtype":"entertainment","rid":"a"},{"rtype":"light","rid":"\(desk)"}]},
              {"services":[{"rtype":"entertainment","rid":"c"},{"rtype":"light","rid":"\(outside)"}]}
            ]}
            """.utf8))
        let states = try JSONDecoder().decode([ManualLights.State].self, from: Data("""
            [{"id":"\(shelf)","on":{"on":false},"mode":"\(mode)"},
             {"id":"\(outside)","on":{"on":false}},
             {"id":"\(desk)","on":{"on":true},"dimming":{"brightness":\(brightness)}}]
            """.utf8))
        return try ManualLights(area: area, devices: devices, states: states)
    }
}

@Test @MainActor func backgroundRefreshPreservesSelectionAndNewerEdits() throws {
    let area = TestArea()
    let controls = ManualControls(lights: try area.snapshot(), selected: nil)
    controls.selected = area.desk
    controls.refresh(try area.snapshot(brightness: 25))
    #expect(controls.selected == area.desk)
    #expect(controls.lamps.first { $0.id == area.desk }?.brightness == 25)
    controls.refresh(try area.snapshot(second: area.outside))
    #expect(controls.snapshot.serviceLights["b"] == area.shelf)
    controls.edit(.brightness(80))
    controls.refresh(try area.snapshot(brightness: 30))
    #expect(controls.lamps.first { $0.id == area.desk }?.brightness == 80)
}

@Test func manualTargetsFollowDevicesInsteadOfSharedChannels() throws {
    let area = TestArea()
    let desk = area.desk, shelf = area.shelf, outside = area.outside
    let lights = try area.snapshot()
    #expect(lights.serviceLights["b"] == shelf)
    #expect(try lights.targets(selected: shelf, current: lights).map(\.id) == [shelf])
    #expect(try lights.targets(selected: nil, current: lights).map(\.id) == [desk, shelf])
    #expect(throws: Problem.self) { try lights.targets(selected: outside, current: lights) }
    #expect(throws: Problem.self) { try lights.targets(selected: nil, current: area.snapshot(second: outside)) }
    #expect(throws: Problem.self) { try lights.targets(selected: nil, current: area.snapshot(mode: "streaming")) }
}

@Test @MainActor func liveEditsKeepFinalValuesAndOriginalTargets() async throws {
    let area = TestArea()
    let controls = ManualControls(lights: try area.snapshot(), selected: area.desk)
    var targets: [UUID?] = []
    var commands: [[String: Any]] = []
    controls.edit(.brightness(20))
    try await controls.sendPending { change, target in
        targets.append(target)
        let data = try JSONEncoder().encode(change)
        commands.append(try #require(JSONSerialization.jsonObject(with: data) as? [String: Any]))
        if targets.count == 1 {
            // Drag while the first request is in flight, then switch to the whole area.
            for value in 21...75 { controls.edit(.brightness(Double(value))) }
            controls.edit(.color(RGB(0, 0, 1)))
            controls.selected = nil
            controls.edit(.power(false))
        }
    }
    try #require(targets == [area.desk, area.desk, nil])
    #expect((commands[1]["dimming"] as? [String: Double])?["brightness"] == 75)
    #expect(commands[1]["color"] != nil)
    #expect((commands[2]["on"] as? [String: Bool])?["on"] == false)
    #expect(commands[2].count == 1)
    #expect(controls.lamps.allSatisfy { !$0.power })
    #expect(controls.lamps.first { $0.id == area.desk }?.brightness == 75)
}

@Test func manualCommandsPreserveUneditedProperties() throws {
    func body(_ change: LightChange) throws -> [String: Any] {
        let data = try JSONEncoder().encode(change)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    let off = try body(LightChange(power: false, brightness: 70, rgb: RGB(1, 0, 0)))
    #expect(off.count == 1 && (off["on"] as? [String: Bool])?["on"] == false)
    let dim = try body(LightChange(power: true, brightness: 42, rgb: nil))
    #expect(dim["color"] == nil)
    #expect((dim["dimming"] as? [String: Double])?["brightness"] == 42)
    let red = try body(LightChange(power: true, brightness: nil, rgb: RGB(1, 0, 0)))
    let xy = try #require((red["color"] as? [String: [String: Double]])?["xy"])
    #expect(abs(try #require(xy["x"]) - 0.701) < 0.001)
    #expect(abs(try #require(xy["y"]) - 0.299) < 0.001)
    #expect(red["dimming"] == nil)
    #expect(throws: Problem.self) { try LightChange(power: nil, brightness: nil, rgb: nil) }
}
