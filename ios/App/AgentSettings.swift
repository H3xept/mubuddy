import AgentKit
import Foundation
import Observation
import Security

/// The agent's control method and model endpoints, kept across launches. `UserDefaults` holds the method and each
/// endpoint without its key (`Endpoint` encodes no key); the Keychain holds each role's key. Every change saves at once.
@MainActor @Observable
final class AgentSettings {
    var method: ControlMethod {
        didSet { UserDefaults.standard.set(method.rawValue, forKey: Self.methodKey) }
    }

    /// The endpoint of each role, keys included.
    var models: ModelSettings {
        didSet {
            for role in ModelRole.allCases where models[role] != oldValue[role] {
                let endpoint = models[role]
                UserDefaults.standard.set(try? JSONEncoder().encode(endpoint), forKey: Self.endpointKey(role))
                if endpoint.apiKey != oldValue[role].apiKey {
                    KeyStore.set(endpoint.apiKey, for: role)
                }
            }
        }
    }

    private static let methodKey = "agentMethod"

    private static func endpointKey(_ role: ModelRole) -> String {
        "agentEndpoint.\(role.rawValue)"
    }

    init() {
        let defaults = UserDefaults.standard
        method = defaults.string(forKey: Self.methodKey).flatMap(ControlMethod.init) ?? .default
        var models = ModelSettings()
        for role in ModelRole.allCases {
            if let endpoint = defaults.data(forKey: Self.endpointKey(role)).flatMap({ try? JSONDecoder().decode(Endpoint.self, from: $0) }) {
                models[role] = endpoint
            }
            models[role].apiKey = KeyStore.key(for: role)
        }
        self.models = models
    }
}

/// One generic-password item per role. The items name no access group, like `SharedToken`'s, but use their own service.
private enum KeyStore {
    static let service = "com.leonardocascianelli.hidphone.model-key"

    /// The stored key; empty when there is none or the Keychain refuses, as before the first unlock after a restart.
    static func key(for role: ModelRole) -> String {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query(role).merging([kSecReturnData: true]) { $1 } as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Stores `key`, or deletes the item for an empty key.
    static func set(_ key: String, for role: ModelRole) {
        let item = query(role) as CFDictionary
        guard !key.isEmpty else {
            SecItemDelete(item)
            return
        }
        if SecItemUpdate(item, [kSecValueData: Data(key.utf8)] as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query(role).merging([
                kSecValueData: Data(key.utf8),
                kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
            ]) { $1 } as CFDictionary, nil)
        }
    }

    private static func query(_ role: ModelRole) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: role.rawValue]
    }
}
