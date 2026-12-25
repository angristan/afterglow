import AfterglowCore
import Foundation
import Network
import Security

enum Keychain {
    private static func query(_ address: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.afterglow.hue",
            kSecAttrAccount as String: address,
        ]
    }

    static func read(_ address: String) throws -> Credentials? {
        var attributes = query(address)
        attributes[kSecReturnData as String] = true
        var value: CFTypeRef?
        let result = SecItemCopyMatching(attributes as CFDictionary, &value)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let bytes = value as? Data else {
            throw Problem("Keychain could not read this pairing (\(result)).")
        }
        return try JSONDecoder().decode(Credentials.self, from: bytes)
    }

    static func save(_ credentials: Credentials, for address: String) throws {
        let key = query(address)
        let values: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(credentials),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var result = SecItemUpdate(key as CFDictionary, values as CFDictionary)
        if result == errSecItemNotFound {
            result = SecItemAdd(key.merging(values) { _, value in value } as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw Problem("Keychain could not save the pairing (\(result)).") }
    }
}

@MainActor
final class Discovery: NSObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private var addresses = Set<String>()

    func find() async throws -> [String] {
        browser.delegate = self
        browser.searchForServices(ofType: "_hue._tcp.", inDomain: "local.")
        defer {
            browser.stop()
            services.forEach { $0.stop() }
        }
        try await Task.sleep(for: .seconds(3))
        return addresses.sorted()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 2)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        for data in sender.addresses ?? [] where data.count >= MemoryLayout<sockaddr_in>.size {
            var address = data.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
            guard address.sin_family == AF_INET else { continue }
            let ip = withUnsafeBytes(of: &address.sin_addr) { IPv4Address(Data($0)) }
            if let ip { addresses.insert(ip.debugDescription) }
        }
    }
}
