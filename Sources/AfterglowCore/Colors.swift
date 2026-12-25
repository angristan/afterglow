import Foundation

public struct RGB: Sendable, Equatable {
    public var r, g, b: Float

    public init(_ red: Float, _ green: Float, _ blue: Float) {
        (r, g, b) = (red, green, blue)
    }

    public static let black = RGB(0, 0, 0)

    public func blended(toward next: RGB, fraction: Float) -> RGB {
        RGB(r + (next.r - r) * fraction, g + (next.g - g) * fraction, b + (next.b - b) * fraction)
    }
}

public struct Channel: Codable, Sendable {
    public struct Position: Codable, Sendable {
        public let x, y, z: Float

        public init(x: Float, y: Float, z: Float) {
            (self.x, self.y, self.z) = (x, y, z)
        }
    }

    public let channel_id: UInt8
    public let position: Position

    public init(id: UInt8, position: Position) {
        channel_id = id
        self.position = position
    }
}

/// Sample a regular grid in the downscaled frame. The weight table stays
/// constant until the display or the entertainment area changes.
public struct ColorSampler: Sendable {
    private static let columns = 64
    private static let rows = 36
    private static let linear: [Float] = (0...255).map {
        let s = Float($0) / 255
        return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
    }

    private let weights: [[Float]]
    private let width, height: Int

    public init(width: Int, height: Int, channels: [Channel]) {
        precondition(width > 0 && height > 0)
        self.width = width
        self.height = height
        weights = channels.map { channel in
            let p = channel.position
            return (0..<(Self.columns * Self.rows)).map { i in
                let x = 2 * (Float(i % Self.columns) + 0.5) / Float(Self.columns) - 1
                let z = 1 - 2 * (Float(i / Self.columns) + 0.5) / Float(Self.rows)
                let dx = x - p.x, dz = z - p.z
                return exp(-3 * (dx * dx + dz * dz))
            }
        }
    }

    public func sample(bgra: UnsafeRawBufferPointer, bytesPerRow: Int) -> [RGB] {
        precondition(bytesPerRow >= width * 4 && bgra.count >= bytesPerRow * height)
        var sums = [SIMD4<Float>](repeating: .zero, count: weights.count)
        for row in 0..<Self.rows {
            let y = (2 * row + 1) * height / (2 * Self.rows)
            for column in 0..<Self.columns {
                let x = (2 * column + 1) * width / (2 * Self.columns)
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
