import Foundation

// Compile with Colors.swift and -O. This measures sampling only.
let frames = 3000
var pixels = (0..<(256 * 144 * 4)).map { _ in UInt8.random(in: 0...255) }
for count in [3, 10] {
    let lights = (0..<count).map { i in
        Channel(id: UInt8(i), position: .init(x: 2 * Float(i) / Float(count - 1) - 1, y: 0, z: 0))
    }
    let sampler = ColorSampler(width: 256, height: 144, channels: lights)
    var checksum: Float = 0
    let elapsed = ContinuousClock().measure {
        for i in 0..<frames {
            pixels[2056] = UInt8(truncatingIfNeeded: i)
            let colors = pixels.withUnsafeBytes { sampler.sample(bgra: $0, bytesPerRow: 1024) }
            checksum += colors[i % count].r
        }
    }
    precondition(checksum > 0)
    let (seconds, attoseconds) = elapsed.components
    let ms = (Double(seconds) * 1000 + Double(attoseconds) / 1e15) / Double(frames)
    print(String(format: "%d channels: %.3f ms/frame (%d synthetic frames)", count, ms, frames))
}
