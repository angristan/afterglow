import Foundation

public struct CaptureCadence {
    private var reference: [RGB] = []
    private var lastChange: ContinuousClock.Instant?

    public init() {}

    public mutating func framesPerSecond(colors: [RGB], battery: Bool, editor: Bool,
                                         now: ContinuousClock.Instant = .now) -> Int32 {
        // Compare with the last meaningful change, so gradual fades accumulate.
        if lastChange == nil || reference.count != colors.count ||
            zip(colors, reference).contains(where: { $0.differs(from: $1) }) {
            reference = colors
            lastChange = now
        }
        if let lastChange, now - lastChange >= .seconds(2) { return battery ? 5 : 8 }
        return editor ? 10 : (battery ? 20 : 30)
    }
}

public struct FullscreenTrigger {
    public enum Action { case start, stop }
    private var previous: String?

    public init() {}

    public mutating func update(app: String?, automatic: Bool, manual: Bool, ready: Bool) -> Action? {
        guard let app else {
            previous = nil
            return automatic ? .stop : nil
        }
        // Never take over a manual session or restart it after the user stops.
        if manual || automatic { previous = app }
        guard ready, app != previous else { return nil }
        previous = app
        return .start
    }
}
