import AfterglowCore
import AppKit
import Observation

@MainActor @Observable
final class Session {
    var address = UserDefaults.standard.string(forKey: "bridge") ?? "" {
        didSet {
            guard oldValue != address else { return }
            identity = nil
            credentials = nil
            areas = []
            selected = nil
            status = "Connect to the bridge."
        }
    }
    var discovered: [String] = []
    var identity: (id: String, fingerprint: String)?
    private var credentials: Credentials?
    var areas: [Area] = []
    var selected: UUID?
    var display = CGMainDisplayID()
    var brightness: Float = 0.65
    var responsiveness: Float = 0.4
    var status = "Ready to preview."
    let preview = SwatchPreview()
    private(set) var busy = false
    private(set) var running = false
    private var task: Task<Void, Never>?
    private var transport: EntertainmentStream?

    func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        task = Task {
            defer {
                busy = false
                running = false
                preview.clear()
                task = nil
            }
            do { try await operation() }
            catch is CancellationError { status = "Stopped." }
            catch { status = error.localizedDescription }
        }
    }

    func discover() async throws {
        status = "Looking for Hue Bridges…"
        discovered = try await Discovery().find()
        if let first = discovered.first { address = first }
        status = discovered.isEmpty ? "No bridge found. Enter its IP address." : "Check the address and connect."
    }

    func connect(repair: Bool = false) async throws {
        status = "Connecting…"
        let bridge = try Bridge(address: address)
        areas = []
        identity = nil
        credentials = repair ? nil : try Keychain.read(address)
        if credentials == nil {
            identity = try await bridge.identify()
            status = "Check the bridge ID, press its link button, then choose Pair."
        } else {
            try await loadAreas(bridge)
        }
    }

    func pair() async throws {
        guard let identity else { return }
        status = "Pairing…"
        let bridge = try Bridge(address: address)
        let keys = try await bridge.pair(fingerprint: identity.fingerprint)
        try Keychain.save(keys, for: address)
        credentials = keys
        self.identity = nil
        try await loadAreas(bridge)
    }

    private func loadAreas(_ bridge: Bridge) async throws {
        guard let credentials else { return }
        areas = try await bridge.areas(credentials).filter { !$0.channels.isEmpty }
        UserDefaults.standard.set(address, forKey: "bridge")
        if !areas.contains(where: { $0.id == selected }) { selected = areas.first?.id }
        status = areas.isEmpty ? "Create an entertainment area in the Hue app, then reconnect." : "Connected."
    }

    func stop() {
        task?.cancel()
        transport?.close()
    }

    func shutdown() async {
        stop()
        await task?.value
    }

    func start(preview: Bool) async throws {
        running = true
        status = "Starting capture…"
        let area = areas.first { $0.id == selected }
        let channels = area?.channels ?? [-1, 0, 1].enumerated().map {
            Channel(id: UInt8($0.offset), position: .init(x: Float($0.element), y: 0, z: 0))
        }
        let capture = try await Capture(displayID: display, channels: channels)
        try await capture.start()
        do {
            try Task.checkCancellation()
            if preview {
                status = "Preview only • \(channels.count) zones"
                try await loop(capture, channels: channels, output: nil)
            } else if let area, let credentials {
                try await sync(capture, area: area, keys: credentials)
            } else {
                throw Problem("Connect to a bridge and select an area first.")
            }
        } catch {
            await capture.stop()
            throw error
        }
        await capture.stop()
    }

    func testLights() async throws {
        guard let area = areas.first(where: { $0.id == selected }), let credentials else {
            throw Problem("Select an area first.")
        }
        running = true
        status = "Connecting to \(area.name)…"
        try await sync(nil, area: area, keys: credentials)
        status = "Light test complete."
    }

    private func sync(_ capture: Capture?, area: Area, keys: Credentials) async throws {
        let bridge = try Bridge(address: address)
        let current = try await bridge.areas(keys).first { $0.id == area.id }
        guard let current, current.status == "inactive" else {
            throw Problem("Area unavailable. Stop any other Hue sync session first.")
        }
        guard current.channels.map(\.channel_id) == area.channels.map(\.channel_id) else {
            throw Problem("The area changed. Reconnect to refresh it.")
        }
        let stream = try EntertainmentStream(ip: bridge.ip, identity: keys.username, key: keys.clientkey)
        transport = stream
        defer { transport = nil }
        try Task.checkCancellation()
        // Let the start request finish even if Stop is pressed in flight, so
        // the matching stop request can still release the area.
        try await Task { try await bridge.setStreaming(true, area: area.id, credentials: keys) }.value
        var failure: Error?
        do {
            try Task.checkCancellation()
            try await stream.connect()
            if let capture {
                status = "Syncing • \(area.name)"
                try await loop(capture, channels: area.channels, output: (stream, area.id))
            } else {
                status = "Testing \(area.name) • red, green, blue"
                var packet = EntertainmentPacket(area: area.id, channels: area.channels)
                for color in [RGB(1, 0, 0), RGB(0, 1, 0), RGB(0, 0, 1)] {
                    try Task.checkCancellation()
                    let colors = Array(repeating: color, count: area.channels.count)
                    for _ in 0..<25 {
                        try await stream.send(packet.encode(colors, brightness: min(0.25, brightness)))
                        try await Task.sleep(for: .milliseconds(40))
                    }
                }
            }
        } catch {
            failure = error
        }
        stream.close()
        status = "Releasing area…"
        do {
            try await Task { try await bridge.setStreaming(false, area: area.id, credentials: keys) }.value
        } catch {
            throw Problem("Couldn’t confirm the area stopped: \(error.localizedDescription)")
        }
        if Task.isCancelled { throw CancellationError() }
        if let failure { throw failure }
    }

    private func loop(_ capture: Capture, channels: [Channel], output: (EntertainmentStream, UUID)?) async throws {
        var packet = EntertainmentPacket(area: output?.1 ?? UUID(), channels: channels)
        var blended = [RGB](repeating: .black, count: channels.count)
        var nextPreview = ContinuousClock.now
        while true {
            try Task.checkCancellation()
            let start = ContinuousClock.now
            guard let colors = try capture.colors() else { throw Problem("No colors to display.") }
            for i in blended.indices {
                blended[i] = blended[i].blended(toward: colors[i], fraction: responsiveness)
            }
            if let (stream, _) = output {
                try await stream.send(packet.encode(blended, brightness: brightness))
            }
            if start >= nextPreview {
                preview.update(blended, brightness: brightness)
                nextPreview = start + .milliseconds(100)
            }
            try await Task.sleep(until: start + .milliseconds(40), clock: .continuous)
        }
    }
}
