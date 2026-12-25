import Foundation

public struct RGB: Sendable, Equatable {
    public var r, g, b: Float

    public init(_ red: Float, _ green: Float, _ blue: Float) {
        (r, g, b) = (red, green, blue)
    }

    public static let black = RGB(0, 0, 0)

    public func scaled(by level: Float) -> RGB {
        RGB(r * level, g * level, b * level)
    }

    public func blended(toward next: RGB, fraction: Float) -> RGB {
        RGB(r + (next.r - r) * fraction, g + (next.g - g) * fraction, b + (next.b - b) * fraction)
    }

    public func adjusted(saturation: Float, minimum: Float) -> RGB {
        let gray = 0.2126 * r + 0.7152 * g + 0.0722 * b
        func channel(_ c: Float) -> Float { min(1, max(0, gray + (c - gray) * saturation)) }
        let color = RGB(channel(r), channel(g), channel(b))
        let peak = max(color.r, color.g, color.b)
        guard peak < minimum else { return color }
        guard peak > 0.001 else { return RGB(minimum, minimum, minimum) }
        return color.scaled(by: minimum / peak)
    }

    public func differs(from other: RGB) -> Bool {
        max(abs(r - other.r), abs(g - other.g), abs(b - other.b)) > 0.012
    }
}

public struct Channel: Codable, Sendable, Equatable {
    public struct Position: Codable, Sendable, Equatable {
        public var x, y, z: Float

        public init(x: Float, y: Float, z: Float) {
            (self.x, self.y, self.z) = (x, y, z)
        }
    }

    public let channel_id: UInt8
    public let position: Position
    let members: [Member]?

    public var services: Set<String> { Set(members?.compactMap { $0.service?.rid } ?? []) }

    struct Member: Codable, Sendable, Equatable {
        struct Service: Codable, Sendable, Equatable { let rid, rtype: String? }
        let service: Service?
        let index: Int?
    }

    public init(id: UInt8, position: Position) {
        channel_id = id
        self.position = position
        members = nil
    }
}

public struct Calibration: Codable, Equatable, Sendable {
    public var brightness: Float
    public var warmth: Float

    public init(brightness: Float = 1, warmth: Float = 0) {
        self.brightness = brightness
        self.warmth = warmth
    }

    public func apply(_ color: RGB) -> RGB {
        let red = 1 + min(0, warmth) * 0.6
        let blue = 1 - max(0, warmth) * 0.6
        return RGB(color.r * red * brightness, color.g * brightness, color.b * blue * brightness)
    }

    // A channel has one color even if several lights share it. Give each
    // physical light the same weight regardless of its segment count.
    public static func forChannel(_ channel: Channel, settings: [String: Calibration]) -> Calibration {
        let ids = channel.services
        guard !ids.isEmpty else { return Calibration() }
        var result = Calibration(brightness: 0)
        for id in ids {
            let value = settings[id] ?? Calibration()
            result.brightness += value.brightness / Float(ids.count)
            result.warmth += value.warmth / Float(ids.count)
        }
        return result
    }
}

/// Sample a regular grid in the downscaled frame. The weight table stays
/// constant until the display or the entertainment area changes.
public struct ColorSampler: Sendable {
    public static let columns = 64
    public static let rows = 36
    private static let linear: [Float] = (0...255).map {
        let s = Float($0) / 255
        return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
    }

    private let weights: [[Float]]
    private let width, height: Int

    public init(width: Int, height: Int, channels: [Channel], preferEdges: Bool = false) {
        precondition(width > 0 && height > 0)
        self.width = width
        self.height = height
        weights = channels.map { channel in
            let p = channel.position
            return (0..<(Self.columns * Self.rows)).map { i in
                let x = 2 * (Float(i % Self.columns) + 0.5) / Float(Self.columns) - 1
                let z = 1 - 2 * (Float(i / Self.columns) + 0.5) / Float(Self.rows)
                let dx = x - p.x, dz = z - p.z
                let edge: Float = preferEdges ? 0.15 + 0.85 * pow(max(abs(x), abs(z)), 4) : 1
                return edge * exp(-3 * (dx * dx + dz * dz))
            }
        }
    }

    /// Show the strongest contribution at each grid point across a light's channels.
    public var samplingMap: [UInt8] {
        var result = [Float](repeating: 0, count: Self.columns * Self.rows)
        for channel in weights {
            let peak = channel.max() ?? 0
            guard peak > 0 else { continue }
            for i in result.indices { result[i] = max(result[i], channel[i] / peak) }
        }
        return result.map { UInt8($0 * 255) }
    }

    public func sample(bgra: UnsafeRawBufferPointer, bytesPerRow: Int, detectBars: Bool = true) -> [RGB] {
        precondition(bytesPerRow >= width * 4 && bgra.count >= bytesPerRow * height)
        // Only crop paired, nearly black borders. A dark scene or a shadow on
        // one side alone shouldn't move the sample grid.
        func inset(_ length: Int, horizontal: Bool) -> Int {
            guard detectBars else { return 0 }
            func black(_ line: Int) -> Bool {
                for step in 0..<24 {
                    let x = horizontal ? (2 * step + 1) * width / 48 : line
                    let y = horizontal ? line : (2 * step + 1) * height / 48
                    let i = y * bytesPerRow + x * 4
                    if max(bgra[i], bgra[i + 1], bgra[i + 2]) > 12 { return false }
                }
                return true
            }
            for i in 0..<(length / 3) {
                if !black(i) || !black(length - 1 - i) {
                    guard i >= max(2, length / 40),
                          !black(i + 1), !black(length - 2 - i) else { return 0 }
                    return i
                }
            }
            return 0
        }
        let top = inset(height, horizontal: true), left = inset(width, horizontal: false)
        var sums = [SIMD4<Float>](repeating: .zero, count: weights.count)
        for row in 0..<Self.rows {
            let y = top + (2 * row + 1) * (height - 2 * top) / (2 * Self.rows)
            for column in 0..<Self.columns {
                let x = left + (2 * column + 1) * (width - 2 * left) / (2 * Self.columns)
                let i = y * bytesPerRow + x * 4
                let r = Self.linear[Int(bgra[i + 2])]
                let g = Self.linear[Int(bgra[i + 1])]
                let b = Self.linear[Int(bgra[i])]
                let pixel = SIMD4<Float>(r, g, b, 1)
                let weight: Float = max(r, g, b) < 0.003 ? 0.15 : 1
                for light in weights.indices {
                    sums[light] += pixel * (weight * weights[light][row * Self.columns + column])
                }
            }
        }
        return sums.map { sum in
            func encode(_ value: Float) -> Float {
                let x = value / max(sum.w, Float.leastNormalMagnitude)
                return x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055
            }
            return RGB(encode(sum.x), encode(sum.y), encode(sum.z))
        }
    }
}
