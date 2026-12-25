import AfterglowCore
import AppKit
import Observation

@MainActor @Observable
final class Session {
    static let shared = Session()
    enum Activity { case idle, preview, sync, test }
    enum Preset: String, CaseIterable {
        case movies = "Movies", gaming = "Gaming", ambient = "Ambient"

        var settings: (brightness: Float, speed: Float, saturation: Float, minimum: Float) {
            switch self {
            case .movies: (0.65, 0.32, 1.1, 0)
            case .gaming: (0.85, 0.9, 1.25, 0.06)
            case .ambient: (0.4, 0.1, 0.75, 0.2)
            }
        }
    }

    var preset: Preset? {
        Preset.allCases.first { $0.settings == (brightness, responsiveness, saturation, minimum) }
    }

    func apply(_ preset: Preset) {
        (brightness, responsiveness, saturation, minimum) = preset.settings
    }

    var saturation = UserDefaults.standard.object(forKey: "saturation") as? Float ?? 1 {
        didSet { UserDefaults.standard.set(saturation, forKey: "saturation") }
    }
    var minimum = UserDefaults.standard.float(forKey: "minimum") {
        didSet { UserDefaults.standard.set(minimum, forKey: "minimum") }
    }
    var detectBars = UserDefaults.standard.object(forKey: "detectBars") as? Bool ?? true {
        didSet { UserDefaults.standard.set(detectBars, forKey: "detectBars") }
    }
    var preferEdges = UserDefaults.standard.bool(forKey: "preferEdges") {
        didSet { UserDefaults.standard.set(preferEdges, forKey: "preferEdges") }
    }
    private(set) var capturePrefersEdges: Bool?
    var calibration: [String: Calibration] = UserDefaults.standard.data(forKey: "calibration").flatMap {
        try? JSONDecoder().decode([String: Calibration].self, from: $0)
    } ?? [:] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(calibration), forKey: "calibration") }
    }
    var restoreLights = UserDefaults.standard.bool(forKey: "restoreLights") {
        didSet { UserDefaults.standard.set(restoreLights, forKey: "restoreLights") }
    }
    private(set) var streaming = false
    var automatic = false

    var address = UserDefaults.standard.string(forKey: "bridge") ?? "" {
        didSet {
            guard oldValue != address else { return }
            identity = nil
            credentials = nil
            clearBridge()
            areas = []
            selected = nil
            failed = false
            status = "Connect to the bridge."
        }
    }
    var discovered: [String] = []
    var identity: (id: String, fingerprint: String)?
    private var credentials: Credentials?
    private var bridge: Bridge?
    private var catalog: LightCatalog?
    private var lastManual: ManualLights?
    private var refreshTask: Task<Void, Never>?
    var areas: [Area] = []
    private(set) var lightNames: [String: String] = [:]
    private(set) var manual: ManualControls?
    private(set) var showingCachedLights = false
    var selected: UUID? {
        didSet {
            if oldValue != selected, manual != nil { closeControls() }
            if let selected { UserDefaults.standard.set(selected.uuidString, forKey: "area.\(address)") }
        }
    }
    var display = CGDirectDisplayID(UserDefaults.standard.integer(forKey: "display")) {
        didSet { UserDefaults.standard.set(Int(display), forKey: "display") }
    }
    var brightness: Float = UserDefaults.standard.object(forKey: "brightness") as? Float ?? 0.65 {
        didSet { UserDefaults.standard.set(brightness, forKey: "brightness") }
    }
    var responsiveness: Float = UserDefaults.standard.object(forKey: "response") as? Float ?? 0.4 {
        didSet { UserDefaults.standard.set(responsiveness, forKey: "response") }
    }
    var status = ""
    private(set) var failed = false
    let preview = SwatchPreview()
    private(set) var busy = false
    private(set) var activity = Activity.idle
    var running: Bool { activity != .idle }
    var area: Area? { areas.first { $0.id == selected } }
    var previewChannels: [Channel] { area?.channels ?? Self.sampleChannels }
    private static let sampleChannels: [Channel] = [
        (-1, 1), (0, 1), (1, 1), (1, 0), (1, -1), (0, -1), (-1, -1), (-1, 0)
    ].enumerated().map { index, point in
        Channel(id: UInt8(index), position: .init(x: Float(point.0), y: 0, z: Float(point.1)))
    }
    var setupOpen = false
    var areaEditorOpen = false
    private(set) var creatingArea = false
    var connected: Bool { bridge != nil && credentials != nil }
    var roomPreview = false
    var configuring: Bool { setupOpen || areaEditorOpen }
    var canStartSync: Bool { !busy && !configuring && manual == nil && area != nil }
    private var task: Task<Void, Never>?
    private var transport: EntertainmentStream?

    init() {
        if display == 0 { display = CGMainDisplayID() }
    }

    func reconnect(startSync: Bool = false) {
        guard !address.isEmpty else { return }
        perform { try await self.connect() }
        guard startSync, let saved = savedAreaID, let connection = task else { return }
        Task {
            await connection.value
            guard !connection.isCancelled, !failed, canStartSync, selected == saved else { return }
            startCapture(preview: false)
        }
    }

    private var savedAreaID: UUID? {
        UserDefaults.standard.string(forKey: "area.\(address)").flatMap(UUID.init(uuidString:))
    }

    enum Command { case start, stop, toggle }

    func command(_ command: Command) async throws {
        if command == .stop || (command == .toggle && activity == .sync) {
            guard activity == .sync else { return }
            await shutdown()
            if failed { throw Problem(status) }
            return
        }
        if streaming { return }
        if busy && area == nil && !running && !configuring { await task?.value }
        guard !busy, !configuring, manual == nil else { throw Problem("Finish the current action in Afterglow first.") }
        guard area != nil else { throw Problem("Connect a bridge and choose an area in Afterglow first.") }
        perform { try await self.start(preview: false) }
        while busy && !streaming { try await Task.sleep(for: .milliseconds(50)) }
        if !streaming { throw Problem(status) }
    }

    func dismissError() {
        failed = false
        status = ""
    }

    private func clearBridge() {
        refreshTask?.cancel()
        bridge = nil
        catalog = nil
        lastManual = nil
        manual = nil
        lightNames = [:]
    }

    func beginLayout(new: Bool) {
        guard !busy, !configuring, connected, new || area != nil else { return }
        closeControls()
        creatingArea = new
        areaEditorOpen = true
    }

    func endLayout() {
        roomPreview = false
        areaEditorOpen = false
        creatingArea = false
    }

    func areaDraft() async throws -> AreaDraft {
        guard creatingArea || area != nil, let credentials, let bridge else { throw Problem("Reconnect the bridge first.") }
        return try await bridge.draft(for: creatingArea ? nil : area?.id, names: lightNames, credentials: credentials)
    }

    func identify(_ service: String) async throws {
        guard areaEditorOpen, !busy, let bridge, let credentials else { throw Problem("Reconnect the bridge first.") }
        try await bridge.identifyLight(service: service, credentials: credentials)
    }

    func saveArea(_ draft: AreaDraft, copyName: String?) async throws {
        guard areaEditorOpen, let credentials, let bridge else { throw Problem("Reconnect the bridge first.") }
        let result = try await bridge.save(draft, copyName: copyName, credentials: credentials)
        areas = result.areas.filter { !$0.channels.isEmpty }
        lastManual = nil
        selected = result.id
        status = "Connected."
    }

    func openControls(service: String?) {
        if let manual {
            if let service {
                guard let id = manual.snapshot.serviceLights[service] else { return }
                manual.selected = id
            } else {
                manual.selected = nil
            }
            return
        }
        guard !busy, !configuring, let area, let credentials, let bridge else { return }
        showingCachedLights = false
        let cached = lastManual?.areaID == area.id ? lastManual : try? catalog?.lights(in: area)
        if let catalog, let cached, let controls = editor(for: cached, service: service) {
            manual = controls
            refreshTask = Task { [weak self, weak controls] in
                let fresh = try? await bridge.refresh(catalog, credentials: credentials)
                guard !Task.isCancelled, let self, let controls, self.manual === controls else { return }
                guard let fresh, let lights = try? fresh.lights(in: area) else {
                    self.showingCachedLights = true
                    return
                }
                self.catalog = fresh
                controls.refresh(lights)
            }
            return
        }

        // Retry on demand when the initial inventory was unavailable.
        let window = preview.mainWindow
        perform {
            self.status = "Reading lights…"
            let fresh = try await bridge.lightCatalog(credentials)
            let lights = try fresh.lights(in: area)
            try Task.checkCancellation()
            guard self.preview.mainWindow === window, self.selected == area.id else { return }
            guard let controls = self.editor(for: lights, service: service) else {
                throw Problem("Couldn’t identify this light.")
            }
            self.catalog = fresh
            self.lightNames = fresh.names
            self.manual = controls
        }
    }

    private func editor(for lights: ManualLights, service: String?) -> ManualControls? {
        let selected = service.flatMap { lights.serviceLights[$0] }
        guard service == nil || selected != nil else { return nil }
        return ManualControls(lights: lights, selected: selected)
    }

    func closeControls() {
        refreshTask?.cancel()
        if let manual { lastManual = manual.snapshot }
        manual = nil
    }

    func startCapture(preview: Bool) {
        guard !busy, !configuring else { return }
        closeControls()
        perform { try await self.start(preview: preview) }
    }

    func editLight(_ edit: ManualControls.Edit) {
        guard !configuring, let manual, let credentials, let bridge, manual.snapshot.areaID == area?.id else { return }
        manual.edit(edit)
        guard !busy else { return }
        perform {
            self.status = "Updating lights…"
            do {
                try await manual.sendPending { change, selected in
                    try await bridge.apply(change, to: manual.snapshot, selected: selected, credentials: credentials)
                }
            } catch {
                self.closeControls()
                self.lastManual = nil
                throw error
            }
        }
    }

    func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        failed = false
        task = Task {
            defer {
                busy = false
                activity = .idle
                automatic = false
                streaming = false
                preview.clear()
                task = nil
            }
            do { try await operation() }
            catch is CancellationError { status = "Stopped." }
            catch {
                if Task.isCancelled && (error as? URLError)?.code == .cancelled {
                    status = "Stopped."
                } else {
                    failed = true
                    status = error.localizedDescription
                }
            }
        }
    }

    func discover() async throws {
        status = "Looking for Hue Bridges…"
        discovered = try await Discovery().find()
        if let first = discovered.first, !discovered.contains(address) { address = first }
        status = discovered.isEmpty ? "No bridge found. Enter its IP address." : "Check the address and connect."
    }

    func connect(repair: Bool = false) async throws {
        address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        clearBridge()
        status = "Connecting…"
        let bridge = try Bridge(address: address)
        areas = []
        identity = nil
        credentials = repair ? nil : try Keychain.read(address)
        if credentials == nil {
            identity = try await bridge.identify()
            status = "Ready to pair."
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
        async let inventory = try? bridge.lightCatalog(credentials)
        areas = try await bridge.areas(credentials).filter { !$0.channels.isEmpty }
        self.bridge = bridge
        catalog = await inventory
        lightNames = catalog?.names ?? [:]
        UserDefaults.standard.set(address, forKey: "bridge")
        selected = Area.preferredID(saved: savedAreaID, available: areas)
        if areas.isEmpty {
            status = "Create an entertainment area in Afterglow."
        } else {
            status = "Connected."
        }
    }

    func stop() {
        roomPreview = false
        refreshTask?.cancel()
        task?.cancel()
        transport?.close()
    }

    func shutdown() async {
        stop()
        await task?.value
    }

    func start(preview: Bool) async throws {
        capturePrefersEdges = preferEdges
        defer { capturePrefersEdges = nil }
        activity = preview ? .preview : .sync
        status = "Starting capture…"
        let area = self.area
        guard preview || area != nil else { throw Problem("Choose an entertainment area first.") }
        let channels = previewChannels
        let capture = try await Capture(displayID: display, channels: channels, detectBars: detectBars, preferEdges: preferEdges)
        try await capture.start()
        do {
            try Task.checkCancellation()
            if preview {
                status = "Previewing without lights"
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
        guard let area, let credentials else {
            throw Problem("Select an area first.")
        }
        activity = .test
        status = "Connecting to \(area.name)…"
        try await sync(nil, area: area, keys: credentials)
        status = "Light test complete."
    }

    private func sync(_ capture: Capture?, area: Area, keys: Credentials) async throws {
        guard let bridge else { throw Problem("Reconnect the bridge first.") }
        let saved = restoreLights ? try await bridge.saveLights(in: area, credentials: keys) : nil
        let current = try await bridge.areas(keys).first { $0.id == area.id }
        guard let current, current.status == "inactive" else {
            throw Problem("Area unavailable. Stop any other Hue sync session first.")
        }
        guard current.hasSameLayout(as: area) else {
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
                status = "Syncing · \(area.name)"
                streaming = true
                try await loop(capture, channels: area.channels, output: (stream, area.id))
            } else {
                status = "Testing \(area.name) · red, green, blue"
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
        streaming = false
        status = "Releasing area…"
        do {
            try await Task { try await bridge.setStreaming(false, area: area.id, credentials: keys) }.value
        } catch {
            throw Problem("Couldn’t confirm the area stopped: \(error.localizedDescription)")
        }
        if let saved {
            status = "Restoring lights…"
            lastManual = nil
            try await Task { try await bridge.restore(saved, credentials: keys) }.value
        }
        if Task.isCancelled { throw CancellationError() }
        if let failure { throw failure }
    }

    func blend(_ samples: [RGB], corrections: [Calibration], interval: Int, into colors: inout [RGB]) {
        let fraction = 1 - pow(1 - responsiveness, Float(interval) / 40)
        for i in samples.indices {
            let target = samples[i].adjusted(saturation: saturation, minimum: minimum)
            colors[i] = colors[i].blended(toward: corrections[i].apply(target), fraction: fraction)
        }
    }

    private func loop(_ capture: Capture, channels: [Channel], output: (EntertainmentStream, UUID)?) async throws {
        var packet = EntertainmentPacket(area: output?.1 ?? UUID(), channels: channels)
        var blended = [RGB](repeating: .black, count: channels.count)
        var applied = calibration
        var corrections = channels.map { Calibration.forChannel($0, settings: applied) }
        var nextPreview = ContinuousClock.now
        while true {
            try Task.checkCancellation()
            let start = ContinuousClock.now
            guard let colors = try capture.colors() else { throw Problem("No colors to display.") }
            await capture.adapt(to: colors)
            try Task.checkCancellation()
            if applied != calibration {
                applied = calibration
                corrections = channels.map { Calibration.forChannel($0, settings: applied) }
            }
            blend(colors, corrections: corrections, interval: capture.interval, into: &blended)
            if let (stream, _) = output {
                try await stream.send(packet.encode(blended, brightness: brightness))
            }
            if start >= nextPreview {
                preview.update(blended, brightness: brightness)
                nextPreview = start + .milliseconds(100)
            }
            try await Task.sleep(until: start + .milliseconds(capture.interval), clock: .continuous)
        }
    }
}
