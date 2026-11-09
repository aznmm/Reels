import Foundation
import Security

public protocol TokenStore: Sendable {
    func data(for key: String) -> Data?
    func set(_ data: Data?, for key: String)
}

extension TokenStore {
    func tokens(for key: String) -> TokenSet? {
        data(for: key).flatMap { try? JSONDecoder().decode(TokenSet.self, from: $0) }
    }
    func setTokens(_ tokens: TokenSet?, for key: String) {
        set(tokens.flatMap { try? JSONEncoder().encode($0) }, for: key)
    }
}

/// Keychain generic passwords, service "com.azanmahmood.reel".
public final class KeychainTokenStore: TokenStore {
    let service = "com.azanmahmood.reel"
    public init() {}

    public func data(for key: String) -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: key, kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        return SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    public func set(_ data: Data?, for key: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: key]
        SecItemDelete(query as CFDictionary)
        guard let data else { return }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

public final class InMemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]
    public init() {}
    public func data(for key: String) -> Data? { lock.withLock { values[key] } }
    public func set(_ data: Data?, for key: String) { lock.withLock { values[key] = data } }
}
