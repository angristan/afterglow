import CryptoKit
import Foundation
import Network
import Synchronization

public struct Area: Decodable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let status: String
    public let channels: [Channel]
    public let layout: LightLayout
    let locations: LightLayout.Locations?
    let configurationType: String?

    public func hasSameLayout(as other: Area) -> Bool {
        id == other.id && configurationType == other.configurationType
            && channels == other.channels && locations == other.locations
    }

    // A missing area or a change in bridge ordering must never redirect lights.
    public static func preferredID(saved: UUID?, available: [Area]) -> UUID? {
        if let saved { return available.contains { $0.id == saved } ? saved : nil }
        return available.count == 1 ? available.first?.id : nil
    }

    public init(from decoder: Decoder) throws {
        struct Metadata: Decodable { let name: String }
        enum Keys: CodingKey { case id, metadata, name, status, channels, locations, configuration_type }
        let fields = try decoder.container(keyedBy: Keys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        name = try fields.decodeIfPresent(Metadata.self, forKey: .metadata)?.name
            ?? fields.decode(String.self, forKey: .name)
        status = try fields.decode(String.self, forKey: .status)
        channels = try fields.decode([Channel].self, forKey: .channels)
        // Optional placement metadata should never prevent an area from syncing.
        locations = try? fields.decode(LightLayout.Locations.self, forKey: .locations)
        configurationType = try? fields.decode(String.self, forKey: .configuration_type)
        layout = LightLayout(channels: channels, locations: locations)
    }
}

public struct Credentials: Codable, Sendable {
    public let username: String
    public let clientkey: String
    public let fingerprint: String
}

// Hue bridges use private certificates. Only the initial, unauthenticated
// configuration request may learn a new pin. Never redirect a request with a key.
private final class BridgeTrust: NSObject, URLSessionTaskDelegate {
    private let expected: String?
    let observed = Mutex<String?>(nil)

    init(_ expected: String?) { self.expected = expected }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let hash = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
            .map { String(format: "%02x", $0) }.joined()
        observed.withLock { $0 = hash }
        guard expected == nil || hash == expected else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private final class BridgeConnection: Sendable {
    let pin: String?
    let trust: BridgeTrust
    let session: URLSession

    init(pin: String?) {
        self.pin = pin
        trust = BridgeTrust(pin)
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 6
        session = URLSession(configuration: config, delegate: trust, delegateQueue: nil)
    }

    deinit { session.finishTasksAndInvalidate() }
}

public final class Bridge: Sendable {
    public let ip: IPv4Address
    private let base: URL
    private let pinned = Mutex<BridgeConnection?>(nil)
    static let resource = "clip/v2/resource/entertainment_configuration"

    public init(address: String) throws {
        guard let ip = IPv4Address(address), let base = URL(string: "https://\(address)/") else {
            throw Problem("Enter the Hue Bridge’s local IPv4 address.")
        }
        let octets = Array(ip.rawValue)
        guard octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
                || (octets[0] == 192 && octets[1] == 168) else {
            throw Problem("Use a private network address for your bridge.")
        }
        self.ip = ip
        self.base = base
    }

    private func connection(pin: String?) -> BridgeConnection {
        // Never reuse the unauthenticated discovery connection for a paired request.
        guard let pin else { return BridgeConnection(pin: nil) }
        return pinned.withLock { cached in
            if let cached, cached.pin == pin { return cached }
            let connection = BridgeConnection(pin: pin)
            cached = connection
            return connection
        }
    }

    func request(_ path: String, pin: String?, key: String? = nil,
                 method: String = "GET", body: String? = nil) async throws -> (Data, String) {
        let connection = connection(pin: pin)
        var request = URLRequest(url: base.appending(path: path))
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "hue-application-key")
        if let body {
            request.httpBody = Data(body.utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let result: (Data, URLResponse)
        do {
            result = try await connection.session.data(for: request)
        } catch {
            if let pin, let observed = connection.trust.observed.withLock({ $0 }), pin != observed {
                throw Problem("The bridge certificate changed. Verify its address before pairing again.")
            }
            throw error
        }
        guard let http = result.1 as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw Problem("Bridge request failed. Check your bridge address and pairing.")
        }
        guard let fingerprint = pin ?? connection.trust.observed.withLock({ $0 }) else {
            throw Problem("Could not read the bridge certificate.")
        }
        return (result.0, fingerprint)
    }

    public func identify() async throws -> (id: String, fingerprint: String) {
        struct Config: Decodable { let bridgeid: String }
        let (data, hash) = try await request("api/config", pin: nil)
        return (try JSONDecoder().decode(Config.self, from: data).bridgeid, hash)
    }

    public func pair(fingerprint: String) async throws -> Credentials {
        struct Result: Decodable {
            struct Keys: Decodable { let username, clientkey: String }
            struct Failure: Decodable { let description: String }
            let success: Keys?
            let error: Failure?
        }
        let (data, _) = try await request("api", pin: fingerprint, method: "POST",
            body: #"{"devicetype":"afterglow#mac","generateclientkey":true}"#)
        let response = try JSONDecoder().decode([Result].self, from: data).first
        guard let keys = response?.success else {
            throw Problem(response?.error?.description ?? "Press the bridge button and try pairing again.")
        }
        return Credentials(username: keys.username, clientkey: keys.clientkey, fingerprint: fingerprint)
    }

    struct Response<Item: Decodable>: Decodable {
        struct Failure: Decodable { let description: String }
        let errors: [Failure]
        let data: [Item]

        static func parse(_ bytes: Data) throws -> [Item] {
            let response = try JSONDecoder().decode(Self.self, from: bytes)
            if let error = response.errors.first { throw Problem(error.description) }
            return response.data
        }
    }

    public func areas(_ credentials: Credentials) async throws -> [Area] {
        let (data, _) = try await request(Self.resource, pin: credentials.fingerprint, key: credentials.username)
        return try Response<Area>.parse(data)
    }

    func devices(_ credentials: Credentials) async throws -> [String: Device] {
        let (data, _) = try await request("clip/v2/resource/device", pin: credentials.fingerprint,
                                          key: credentials.username)
        return try Self.devices(from: data)
    }

    struct Device: Decodable {
        struct Metadata: Decodable { let name: String? }
        struct Service: Decodable { let rid, rtype: String }
        let id: String?
        let metadata: Metadata?
        let services: [Service]
        var name: String? { metadata?.name.flatMap { $0.isEmpty ? nil : $0 } }
        var lightID: UUID? {
            let lights = services.filter { $0.rtype == "light" }
            return lights.count == 1 ? UUID(uuidString: lights[0].rid) : nil
        }
    }

    static func devices(from data: Data) throws -> [String: Device] {
        var devices: [String: Device] = [:]
        for device in try Response<Device>.parse(data) {
            for service in device.services where service.rtype == "entertainment" {
                devices[service.rid] = device
            }
        }
        return devices
    }

    public func setStreaming(_ enabled: Bool, area: UUID, credentials: Credentials) async throws {
        struct Resource: Decodable { let rid: UUID }
        let action = enabled ? "start" : "stop"
        let path = Self.resource + "/" + area.uuidString.lowercased()
        let (data, _) = try await request(path, pin: credentials.fingerprint, key: credentials.username,
                                         method: "PUT", body: #"{"action":"\#(action)"}"#)
        guard try Response<Resource>.parse(data).contains(where: { $0.rid == area }) else {
            throw Problem("The bridge did not confirm the \(action) request.")
        }
    }
}
