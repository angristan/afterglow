import AfterglowCore
import Foundation
import Network
import Testing

private let channels = [
    Channel(id: 7, position: .init(x: -1, y: 0, z: 0)),
    Channel(id: 2, position: .init(x: 1, y: 0, z: 0)),
]
private let area = UUID(uuidString: "abcdef01-0000-4000-8000-0123456789ab")!

@Test func spatialSamplingHandlesBGRAPaddingAndBlackBars() {
    let sampler = ColorSampler(width: 64, height: 36, channels: channels)
    let stride = 64 * 4 + 16
    var pixels = [UInt8](repeating: 0, count: stride * 36)
    for y in 6..<30 {
        for x in 0..<64 { pixels[y * stride + 4 * x + (x < 32 ? 2 : 0)] = 255 }
    }
    let result = pixels.withUnsafeBytes { sampler.sample(bgra: $0, bytesPerRow: stride) }
    #expect(result[0].r > 0.95 && result[0].b < 0.2)
    #expect(result[1].b > 0.95 && result[1].r < 0.2)
    #expect(result.allSatisfy { $0.g == 0 })
}

@Test func uniformGrayAndBlack() {
    let sampler = ColorSampler(width: 256, height: 144, channels: channels)
    for level: UInt8 in [0, 128, 255] {
        let pixels = [UInt8](repeating: level, count: 256 * 4 * 144)
        let result = pixels.withUnsafeBytes { sampler.sample(bgra: $0, bytesPerRow: 1024) }
        for color in result {
            #expect(abs(color.r - Float(level) / 255) < 0.001)
            #expect(color.r == color.g && color.g == color.b)
        }
    }
}

@Test func v2PacketUsesAreaAndChannelIDsAndBigEndianRGB() {
    var packet = EntertainmentPacket(area: area, channels: channels)
    let data = packet.encode([RGB(1, 0, 0.5), RGB(0, 1, 0)], brightness: 1)
    #expect(data.prefix(9) == Data("HueStream".utf8))
    #expect(Array(data[9..<16]) == [2, 0, 1, 0, 0, 0, 0])
    #expect(String(decoding: data[16..<52], as: UTF8.self) == "abcdef01-0000-4000-8000-0123456789ab")
    #expect(Array(data[52...]) == [7, 255, 255, 0, 0, 128, 0, 2, 0, 0, 255, 255, 0, 0])
    for _ in 0..<254 { _ = packet.encode([.black, .black], brightness: 1) }
    let wrapped = packet.encode([RGB(1, 0, 0), .black], brightness: 0.5)
    #expect(wrapped[11] == 0)
    #expect(wrapped.count == 66 && wrapped[53] == 128 && wrapped[54] == 0)
}

@Test func bridgeOnlyAcceptsPrivateAddresses() throws {
    _ = try Bridge(address: "192.168.10.5")
    for address in ["example.com", "10.0.0.1:8080", "127.0.0.1", "172.32.0.1", "8.8.8.8"] {
        #expect(throws: Problem.self) { try Bridge(address: address) }
    }
}

@Test func entertainmentConfiguration() throws {
    let sample = """
        {"id":"\(area)","metadata":{"name":"Office"},"status":"inactive",
         "channels":[{"channel_id":4,"position":{"x":-0.8,"y":0.1,"z":0.3},"members":[]}]}
        """
    let parsed = try JSONDecoder().decode(Area.self, from: Data(sample.utf8))
    #expect(parsed.id == area && parsed.name == "Office")
    #expect(parsed.channels.first?.channel_id == 4)
    #expect(parsed.channels.first?.position.x == -0.8)
    let legacyName = sample.replacingOccurrences(of: #""metadata":{"name":"Office"}"#, with: #""name":"Studio""#)
    let legacy = try JSONDecoder().decode(Area.self, from: Data(legacyName.utf8))
    #expect(legacy.name == "Studio")
}

@Test func selectionDoesNotSwitchRoomsSilently() throws {
    func room() throws -> Area {
        let json = #"{"id":"\#(UUID())","name":"Room","status":"inactive","channels":[]}"#
        return try JSONDecoder().decode(Area.self, from: Data(json.utf8))
    }
    let office = try room(), bedroom = try room()
    #expect(Area.preferredID(saved: nil, available: [office]) == office.id)
    #expect(Area.preferredID(saved: nil, available: [office, bedroom]) == nil)
    #expect(Area.preferredID(saved: office.id, available: [bedroom, office]) == office.id)
    #expect(Area.preferredID(saved: office.id, available: [bedroom]) == nil)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["AFTERGLOW_DTLS_TEST"] != nil))
func loopbackDTLS() async throws {
    let key = "0123456789abcdef0123456789abcdef"
    let port = UInt16.random(in: 49152...65534)
    let server = Process()
    server.executableURL = URL(fileURLWithPath: "/opt/homebrew/opt/openssl@3/bin/openssl")
    server.arguments = ["s_server", "-dtls1_2", "-accept", "127.0.0.1:\(port)", "-nocert",
                        "-psk", key, "-psk_identity", "test", "-cipher", "PSK-AES128-GCM-SHA256", "-quiet"]
    let output = Pipe()
    server.standardOutput = output
    server.standardInput = Pipe()
    try server.run()
    defer { if server.isRunning { server.terminate() } }
    try await Task.sleep(for: .milliseconds(200))
    let stream = try EntertainmentStream(ip: .loopback, identity: "test", key: key, port: port)
    defer { stream.close() }
    try await stream.connect()
    var packet = EntertainmentPacket(area: area, channels: channels)
    let data = packet.encode([.black, RGB(1, 0, 0)], brightness: 1)
    try await stream.send(data)
    let reader = output.fileHandleForReading
    var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
    try #require(poll(&descriptor, 1, 2000) == 1)
    let received = try reader.read(upToCount: data.count)
    #expect(received == data)
}
