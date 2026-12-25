import Foundation
import Observation

public struct LightChange: Encodable, Sendable {
    private struct Power: Encodable { let on: Bool }
    private struct Dimming: Encodable { let brightness: Double }
    private struct Color: Encodable { let xy: Chromaticity }
    private let on: Power?
    private let dimming: Dimming?
    private let color: Color?

    // Omit unchanged properties so a power or brightness edit preserves gradients.
    public init(power: Bool?, brightness: Double?, rgb: RGB?) throws {
        on = power.map { Power(on: $0) }
        dimming = power == false ? nil : brightness.map { Dimming(brightness: min(100, max(1, $0))) }
        color = power == false ? nil : rgb.flatMap(Chromaticity.init).map { Color(xy: $0) }
        guard on != nil || dimming != nil || color != nil else { throw Problem("Choose a change first.") }
    }
}

// Hue uses CIE xy for color, independently of the light's brightness.
struct Chromaticity: Codable, Sendable {
    let x, y: Double

    init?(_ rgb: RGB) {
        func linear(_ component: Float) -> Double {
            let s = Double(component)
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        let r = linear(rgb.r), g = linear(rgb.g), b = linear(rgb.b)
        let X = 0.664511*r + 0.154324*g + 0.162028*b
        let Y = 0.283881*r + 0.668433*g + 0.047685*b
        let Z = 0.000088*r + 0.072310*g + 0.986039*b
        guard X + Y + Z > 0 else { return nil }
        x = X / (X + Y + Z)
        y = Y / (X + Y + Z)
    }

    var rgb: RGB {
        let z = 1 - x - y
        let r = 1.656492*x - 0.354851*y - 0.255038*z
        let g = -0.707196*x + 1.655397*y + 0.036152*z
        let b = 0.051713*x - 0.121364*y + 1.011530*z
        let scale = max(r, g, b, 0.0001)
        func encode(_ component: Double) -> Float {
            let v = max(0, component / scale)
            return Float(v <= 0.0031308 ? 12.92*v : 1.055 * pow(v, 1/2.4) - 0.055)
        }
        return RGB(encode(r), encode(g), encode(b))
    }
}

public struct ManualLights: Sendable {
    public struct Lamp: Identifiable, Sendable {
        public let id: UUID
        public let name: String
        public fileprivate(set) var power: Bool
        public fileprivate(set) var brightness: Double?
        public fileprivate(set) var color: RGB?
        let streaming: Bool
    }

    struct State: Decodable {
        struct Power: Codable { let on: Bool }
        struct Dimming: Codable { let brightness: Double }
        struct Color: Codable { let xy: Chromaticity }
        struct Temperature: Decodable { let mirek: Int?; let mirek_valid: Bool? }
        struct Gradient: Codable {
            struct Point: Codable { let color: Color }
            let points: [Point]
            let mode: String?
        }
        struct Effects: Decodable { let status: String? }
        let id: UUID
        let on: Power
        let dimming: Dimming?
        let color: Color?
        let color_temperature: Temperature?
        let gradient: Gradient?
        let effects: Effects?
        let mode: String?

        func restoreBody() throws -> String {
            struct Restore: Encodable {
                let on: Power
                let dimming: Dimming?
                var gradient: Gradient?
                var color_temperature: [String: Int]?
                var color: Color?
                var effects: [String: String]?
            }
            var change = Restore(on: on, dimming: dimming)
            if let effect = effects?.status, effect != "no_effect" {
                change.effects = ["effect": effect]
            } else if let gradient, !gradient.points.isEmpty {
                change.gradient = gradient
            } else if color_temperature?.mirek_valid == true, let mirek = color_temperature?.mirek {
                change.color_temperature = ["mirek": mirek]
            } else {
                change.color = color
            }
            return String(decoding: try JSONEncoder().encode(change), as: UTF8.self)
        }
    }

    public let areaID: UUID
    public fileprivate(set) var lamps: [Lamp]
    public let serviceLights: [String: UUID]

    init(area: Area, devices: [String: Bridge.Device], states: [State]) throws {
        var mapping: [String: UUID] = [:]
        var lamps: [Lamp] = []
        for path in area.layout.paths {
            guard let service = path.first?.serviceID, let device = devices[service],
                  let id = device.lightID, let state = states.first(where: { $0.id == id }) else {
                throw Problem("Couldn’t match every light in this area. Reconnect the bridge to refresh it.")
            }
            mapping[service] = id
            guard !lamps.contains(where: { $0.id == id }) else { continue }
            lamps.append(Lamp(id: id, name: device.name ?? "Light \(lamps.count + 1)",
                              power: state.on.on, brightness: state.dimming?.brightness,
                              color: state.color?.xy.rgb, streaming: state.mode == "streaming"))
        }
        guard !lamps.isEmpty else { throw Problem("This area has no lights.") }
        areaID = area.id
        self.lamps = lamps
        serviceLights = mapping
    }

    func targets(selected: UUID?, current: ManualLights) throws -> [Lamp] {
        guard areaID == current.areaID, serviceLights == current.serviceLights else {
            throw Problem("The area changed. Reconnect to refresh it.")
        }
        let targets = current.lamps.filter { selected == nil || selected == $0.id }
        guard !targets.isEmpty else { throw Problem("This light is no longer in the area.") }
        guard !targets.contains(where: \.streaming) else { throw Problem("Stop syncing these lights first.") }
        return targets
    }
}

@MainActor @Observable
public final class ManualControls {
    public enum Edit {
        case power(Bool)
        case brightness(Double)
        case color(RGB)
    }

    public private(set) var snapshot: ManualLights
    public var selected: UUID?
    public var lamps: [ManualLights.Lamp] { snapshot.lamps }
    @ObservationIgnored private var edited = false

    private struct Update {
        let selected: UUID?
        var power = true
        var brightness: Double?
        var color: RGB?
    }

    @ObservationIgnored private var pending: [Update] = []
    @ObservationIgnored private var nextSend = ContinuousClock.now

    public init(lights: ManualLights, selected: UUID?) {
        snapshot = lights
        self.selected = selected
    }

    public func refresh(_ lights: ManualLights) {
        guard !edited, lights.areaID == snapshot.areaID,
              lights.serviceLights == snapshot.serviceLights else { return }
        snapshot = lights
    }

    public func edit(_ edit: Edit) {
        edited = true
        var update = Update(selected: selected)
        // Only combine adjacent edits to the same target. Keep a power-off
        // separate so it doesn't discard the last color or brightness change.
        if let last = pending.last, last.selected == selected, last.power {
            switch edit {
            case .power: break
            case .brightness, .color: update = pending.removeLast()
            }
        }
        switch edit {
        case .power(let on): update.power = on
        case .brightness(let level): update.brightness = level
        case .color(let rgb): update.color = rgb
        }
        pending.append(update)
        for i in lamps.indices where selected == nil || lamps[i].id == selected {
            snapshot.lamps[i].power = update.power
            if let level = update.brightness { snapshot.lamps[i].brightness = level }
            if let color = update.color { snapshot.lamps[i].color = color }
        }
    }

    // Session runs one sender at a time. Leave the next update in the queue
    // during the wait so a drag can replace it right up to transmission.
    public func sendPending(_ send: (LightChange, UUID?) async throws -> Void) async throws {
        defer { pending.removeAll() }
        while !pending.isEmpty {
            try await Task.sleep(until: nextSend, clock: .continuous)
            try Task.checkCancellation()
            let update = pending.removeFirst()
            let count = update.selected == nil ? lamps.count : 1
            nextSend = .now + .milliseconds(max(125, count * 100))
            let change = try LightChange(power: update.power, brightness: update.brightness, rgb: update.color)
            try await send(change, update.selected)
        }
    }
}

public struct LightCatalog: Sendable {
    fileprivate let devices: [String: Bridge.Device]
    fileprivate let states: [ManualLights.State]

    public var names: [String: String] { devices.compactMapValues(\.name) }

    public func lights(in area: Area) throws -> ManualLights {
        try ManualLights(area: area, devices: devices, states: states)
    }
}

extension Bridge {
    public struct SavedLights: Sendable {
        fileprivate let snapshot: ManualLights
        fileprivate let commands: [UUID: String]
    }

    public func saveLights(in area: Area, credentials: Credentials) async throws -> SavedLights {
        let catalog = try await lightCatalog(credentials)
        let snapshot = try catalog.lights(in: area)
        let targets = try snapshot.targets(selected: nil, current: snapshot)
        var commands = [UUID: String]()
        for state in catalog.states where targets.contains(where: { $0.id == state.id }) {
            commands[state.id] = try state.restoreBody()
        }
        return SavedLights(snapshot: snapshot, commands: commands)
    }

    public func restore(_ saved: SavedLights, credentials: Credentials) async throws {
        let targets = try await validatedTargets(saved.snapshot, selected: nil, credentials: credentials)
        var failed = [String]()
        for lamp in targets {
            guard let body = saved.commands[lamp.id] else { failed.append(lamp.name); continue }
            do { try await putLight(lamp.id, body: body, credentials: credentials) }
            catch { failed.append(lamp.name) }
        }
        if !failed.isEmpty { throw Problem("Couldn’t restore \(failed.joined(separator: ", ")).") }
    }

    public func identifyLight(service: String, credentials: Credentials) async throws {
        async let inventory = devices(credentials)
        async let states = lightStates(credentials)
        guard let device = try await inventory[service], let id = device.lightID,
              let deviceID = device.id.flatMap(UUID.init(uuidString:)),
              let light = try await states.first(where: { $0.id == id }), light.mode != "streaming" else {
            throw Problem("This light is missing or already syncing.")
        }
        struct Resource: Decodable { let rid: UUID }
        let path = "clip/v2/resource/device/\(deviceID.uuidString.lowercased())"
        let (data, _) = try await request(path, pin: credentials.fingerprint, key: credentials.username,
                                          method: "PUT", body: #"{"identify":{"action":"identify"}}"#)
        guard try Response<Resource>.parse(data).contains(where: { $0.rid == deviceID }) else {
            throw Problem("The bridge didn’t confirm the identification request.")
        }
    }

    private func lightStates(_ credentials: Credentials) async throws -> [ManualLights.State] {
        let (data, _) = try await request("clip/v2/resource/light", pin: credentials.fingerprint,
                                          key: credentials.username)
        return try Response<ManualLights.State>.parse(data)
    }

    public func lightCatalog(_ credentials: Credentials) async throws -> LightCatalog {
        async let devices = devices(credentials)
        // A state lookup failure must not disable hover names or screen sync.
        let states = (try? await lightStates(credentials)) ?? []
        return try await LightCatalog(devices: devices, states: states)
    }

    public func refresh(_ catalog: LightCatalog, credentials: Credentials) async throws -> LightCatalog {
        try await LightCatalog(devices: catalog.devices, states: lightStates(credentials))
    }

    private func validatedTargets(_ snapshot: ManualLights, selected: UUID?,
                                  credentials: Credentials) async throws -> [ManualLights.Lamp] {
        // Keep writes independent of the UI cache. The three checks can share
        // the pinned HTTP/2 connection and run concurrently.
        async let devices = devices(credentials)
        async let states = lightStates(credentials)
        guard let area = try await areas(credentials).first(where: { $0.id == snapshot.areaID }),
              area.status == "inactive" else { throw Problem("Area unavailable. Stop any other Hue sync session first.") }
        let current = try await ManualLights(area: area, devices: devices, states: states)
        return try snapshot.targets(selected: selected, current: current)
    }

    private func putLight(_ id: UUID, body: String, credentials: Credentials) async throws {
        struct Resource: Decodable { let rid: UUID }
        let path = "clip/v2/resource/light/\(id.uuidString.lowercased())"
        let (data, _) = try await request(path, pin: credentials.fingerprint, key: credentials.username,
                                          method: "PUT", body: body)
        guard try Response<Resource>.parse(data).contains(where: { $0.rid == id }) else {
            throw Problem("The bridge didn’t confirm the change.")
        }
    }

    public func apply(_ change: LightChange, to snapshot: ManualLights, selected: UUID?,
                      credentials: Credentials) async throws {
        let targets = try await validatedTargets(snapshot, selected: selected, credentials: credentials)
        let body = String(decoding: try JSONEncoder().encode(change), as: UTF8.self)
        for (index, lamp) in targets.enumerated() {
            try Task.checkCancellation()
            do {
                try await putLight(lamp.id, body: body, credentials: credentials)
            } catch {
                throw Problem("Confirmed \(index) of \(targets.count) lights. \(lamp.name): \(error.localizedDescription)")
            }
        }
    }
}
