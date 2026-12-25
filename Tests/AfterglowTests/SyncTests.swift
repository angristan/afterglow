@testable import AfterglowCore
import Foundation
import Testing

@Test func edgeSamplingFavorsTheBorderInBothTheMapAndCapturedColor() {
    let channels = [Channel(id: 1, position: .init(x: -0.5, y: 0, z: 0))]
    let normal = ColorSampler(width: 64, height: 36, channels: channels)
    let edge = ColorSampler(width: 64, height: 36, channels: channels, preferEdges: true)
    var pixels = [UInt8](repeating: 0, count: 64 * 36 * 4)
    for i in 0..<(64 * 36) {
        pixels[4 * i + (i % 64 < 8 ? 2 : 0)] = 255
    }
    let middleLeft = 18 * 64
    #expect(edge.samplingMap[middleLeft] > normal.samplingMap[middleLeft])
    pixels.withUnsafeBytes {
        let standard = normal.sample(bgra: $0, bytesPerRow: 256)[0]
        let weighted = edge.sample(bgra: $0, bytesPerRow: 256)[0]
        #expect(weighted.r > standard.r && weighted.b < standard.b)
    }
}

@Test func cropLetterboxAndPillarboxBeforeSampling() {
    let channels = [Channel(id: 0, position: .init(x: -1, y: 0, z: 1))]
    let sampler = ColorSampler(width: 64, height: 36, channels: channels)
    func sample(horizontal: Int, vertical: Int, oneSide: Bool = false, crop: Bool = true) -> RGB {
        var pixels = [UInt8](repeating: 0, count: 64 * 36 * 4)
        for row in vertical..<(oneSide ? 36 : 36 - vertical) {
            for col in horizontal..<(oneSide ? 64 : 64 - horizontal) {
                pixels[(row * 64 + col) * 4 + 2] = 255
            }
        }
        return pixels.withUnsafeBytes { sampler.sample(bgra: $0, bytesPerRow: 256, detectBars: crop)[0] }
    }
    for (x, y) in [(0, 7), (12, 0), (12, 7)] {
        #expect(sample(horizontal: x, vertical: y).r > 0.999)
        #expect(sample(horizontal: x, vertical: y, crop: false).r < 0.95)
        #expect(sample(horizontal: x, vertical: y, oneSide: true) == sample(horizontal: x, vertical: y, oneSide: true, crop: false))
    }
}

@Test func syncColorControlsPreserveHueAtTheBrightnessFloor() {
    let dim = RGB(0.1, 0.05, 0)
    #expect(dim.adjusted(saturation: 1, minimum: 0.4) == RGB(0.4, 0.2, 0))
    #expect(RGB.black.adjusted(saturation: 2, minimum: 0.2) == RGB(0.2, 0.2, 0.2))
    let gray = dim.adjusted(saturation: 0, minimum: 0)
    #expect(gray.r == gray.g && gray.g == gray.b && gray.r > 0)
    #expect(RGB(1, 0, 0).adjusted(saturation: 2, minimum: 0) == RGB(1, 0, 0))
}

@Test func idleCaptureWakesForGradualChangesAndTracksBatteryPower() {
    var rate = CaptureCadence()
    let start = ContinuousClock.now
    func fps(_ time: Int, _ value: Float, battery: Bool = false) -> Int32 {
        rate.framesPerSecond(colors: [RGB(value, 0, 0)], battery: battery, editor: false, now: start + .seconds(time))
    }
    #expect(fps(0, 0) == 30)
    #expect(fps(1, 0) == 30)
    #expect(fps(2, 0.005) == 8)
    #expect(fps(3, 0.01, battery: true) == 5)
    #expect(fps(4, 0.015, battery: true) == 20)
    #expect(fps(5, 0.02) == 30)
}

@Test func fullscreenOnlyStopsItsOwnSessionAndRespectsManualStop() {
    var trigger = FullscreenTrigger()
    #expect(trigger.update(app: "player", automatic: false, manual: false, ready: false) == nil)
    #expect(trigger.update(app: "player", automatic: false, manual: false, ready: true) == .start)
    #expect(trigger.update(app: "player", automatic: false, manual: false, ready: true) == nil)
    #expect(trigger.update(app: nil, automatic: false, manual: true, ready: false) == nil)
    #expect(trigger.update(app: "player", automatic: false, manual: true, ready: false) == nil)
    #expect(trigger.update(app: "player", automatic: false, manual: false, ready: true) == nil)
    #expect(trigger.update(app: nil, automatic: false, manual: false, ready: true) == nil)
    #expect(trigger.update(app: "player", automatic: false, manual: false, ready: true) == .start)
    #expect(trigger.update(app: nil, automatic: true, manual: true, ready: false) == .stop)
}

@Test func restoreUsesActiveColorModeAndOmitsReadOnlyFields() throws {
    func command(_ extra: String) throws -> [String: Any] {
        let json = """
        {"id":"\(UUID())","on":{"on":false},"dimming":{"brightness":58,"min_dim_level":1},
         "mode":"normal","color":{"xy":{"x":0.55,"y":0.3}},\(extra)}
        """
        let state = try JSONDecoder().decode(ManualLights.State.self, from: Data(json.utf8))
        return try #require(JSONSerialization.jsonObject(with: Data(state.restoreBody().utf8)) as? [String: Any])
    }
    let warm = try command(#""color_temperature":{"mirek_valid":true,"mirek":410}"#)
    #expect(Set(warm.keys) == ["on", "dimming", "color_temperature"])
    #expect(warm["on"] as? [String: Bool] == ["on": false])
    #expect(warm["dimming"] as? [String: Int] == ["brightness": 58])
    #expect(warm["color_temperature"] as? [String: Int] == ["mirek": 410])
    let color = try command(#""color_temperature":{"mirek_valid":false,"mirek":null},"gradient":{"points":[]}"#)
    #expect(Set(color.keys) == ["on", "dimming", "color"])
    let strip = try command("""
        "gradient":{"mode":"interpolated_palette","points_capable":5,"points":[
          {"color":{"xy":{"x":0.2,"y":0.3}}},{"color":{"xy":{"x":0.5,"y":0.4}}}]}
        """)
    let gradient = try #require(strip["gradient"] as? [String: Any])
    #expect(strip["color"] == nil && gradient["points_capable"] == nil)
    #expect((gradient["points"] as? [Any])?.count == 2)
}
