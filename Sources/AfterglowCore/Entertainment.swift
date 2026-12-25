import Foundation
import Network
import Security

public struct Problem: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ description: String) { errorDescription = description }
}

public struct EntertainmentPacket {
    private var bytes: Data
    private let ids: [UInt8]

    public init(area: UUID, channels: [Channel]) {
        ids = channels.map(\.channel_id)
        bytes = Data("HueStream".utf8)
        // Version 2.0, sequence, two reserved bytes, RGB mode, reserved.
        bytes.append(contentsOf: [2, 0, 0, 0, 0, 0, 0])
        bytes.append(contentsOf: area.uuidString.lowercased().utf8)
        bytes.reserveCapacity(52 + 7 * ids.count)
    }

    public mutating func encode(_ colors: [RGB], brightness: Float) -> Data {
        precondition(colors.count == ids.count)
        bytes.count = 52
        bytes[11] &+= 1
        for (id, color) in zip(ids, colors) {
            bytes.append(id)
            for component in [color.r, color.g, color.b] {
                let value = UInt16((max(0, min(1, component * brightness)) * 65535).rounded())
                bytes.append(UInt8(value >> 8))
                bytes.append(UInt8(truncatingIfNeeded: value))
            }
        }
        return bytes
    }
}

public final class EntertainmentStream: Sendable {
    private let connection: NWConnection

    public init(ip: IPv4Address, identity: String, key: String, port: UInt16 = 2100) throws {
        let hex = Array(key.utf8)
        guard hex.count == 32, !identity.isEmpty,
              let suite = tls_ciphersuite_t(rawValue: 0x00A8),
              let endpointPort = NWEndpoint.Port(rawValue: port) else {
            throw Problem("Invalid entertainment stream settings.")
        }
        let secret = try stride(from: 0, to: hex.count, by: 2).map { offset -> UInt8 in
            let pair = String(decoding: hex[offset..<(offset + 2)], as: UTF8.self)
            guard let byte = UInt8(pair, radix: 16) else { throw Problem("Invalid Hue client key.") }
            return byte
        }
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .DTLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .DTLSv12)
        sec_protocol_options_append_tls_ciphersuite(options, suite)
        func dispatchBytes(_ bytes: [UInt8]) -> dispatch_data_t {
            bytes.withUnsafeBytes { DispatchData(bytes: $0)._bridgeToObjectiveC() }
        }
        sec_protocol_options_add_pre_shared_key(options, dispatchBytes(secret), dispatchBytes(Array(identity.utf8)))
        connection = NWConnection(host: .ipv4(ip), port: endpointPort,
                                  using: NWParameters(dtls: tls, udp: NWProtocolUDP.Options()))
    }

    public func connect() async throws {
        let (events, continuation) = AsyncStream.makeStream(of: NWConnection.State.self)
        connection.stateUpdateHandler = { continuation.yield($0) }
        connection.start(queue: DispatchQueue(label: "Afterglow.DTLS"))
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            continuation.finish()
        }
        defer {
            timeout.cancel()
            connection.stateUpdateHandler = nil
        }
        for await state in events {
            switch state {
            case .ready: return
            case .failed(let error): throw error
            case .cancelled: throw CancellationError()
            default: continue
            }
        }
        try Task.checkCancellation()
        throw Problem("The Hue Bridge did not complete the DTLS handshake.")
    }

    public func send(_ packet: Data) async throws {
        try await withCheckedThrowingContinuation { (callback: CheckedContinuation<Void, Error>) in
            connection.send(content: packet, completion: .contentProcessed { error in
                if let error { callback.resume(throwing: error) }
                else { callback.resume() }
            })
        }
    }

    public func close() { connection.cancel() }
    deinit { connection.cancel() }
}
