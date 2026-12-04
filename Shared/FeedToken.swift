import Foundation
import Security

/// The feed's bearer token (FLEET_FEED_TOKEN on the server), kept in the Keychain rather than in the defaults.
enum FeedToken {
    private static let service = "dev.darkfactory.FactoryBar.feed-token"

    static func load() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        let token = String(decoding: data, as: UTF8.self)
        return token.isEmpty ? nil : token
    }

    /// Empty or nil removes it.
    static func save(_ token: String?) {
        let match: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        SecItemDelete(match as CFDictionary)
        guard let token, !token.isEmpty else { return }
        var add = match
        add[kSecValueData as String] = Data(token.utf8)
        let status = SecItemAdd(add as CFDictionary, nil)
        if status != errSecSuccess { NSLog("FactoryBar: saving the feed token: \(status)") }
    }
}

/// `Authorization: Bearer <token>` when there is one and the address may carry it (`tokenTravelsSafely`).
func authorize(_ request: inout URLRequest, token: String?) {
    guard let token, !token.isEmpty, let url = request.url, tokenTravelsSafely(to: url) else { return }
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
}

/// The token goes over https anywhere, and over plain http only to an address that does not leave the user's own
/// networks: this machine, a private LAN (10/8, 172.16/12, 192.168/16, link-local, `.local`) or a Tailscale address
/// (100.64/10, which the WireGuard tunnel encrypts). Over http to any other host it would cross the internet in clear.
func tokenTravelsSafely(to url: URL) -> Bool {
    switch url.scheme?.lowercased() {
    case "https": return true
    case "http": break
    default: return false
    }
    guard let host = url.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) else { return false }
    if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || host == "::1" { return true }
    if host.hasPrefix("fe80:") || host.hasPrefix("fd") && host.contains(":") { return true }
    let octets = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
    guard octets.count == 4, host.split(separator: ".").count == 4 else { return false }
    switch (octets[0], octets[1]) {
    case (127, _), (10, _), (192, 168), (169, 254): return true
    case (172, 16...31): return true
    case (100, 64...127): return true
    default: return false
    }
}
