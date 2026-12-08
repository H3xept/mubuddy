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
                    if KeyStore.set(endpoint.apiKey, for: role) {
                        unsavedKeys.remove(role)
                    } else {
                        unsavedKeys.insert(role)
                    }
                }
            }
        }
    }

    /// The roles whose last key change the Keychain refused. Such a key works until the app quits.
    private(set) var unsavedKeys: Set<ModelRole> = []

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

    /// Stores `key`, or deletes the item for an empty key. False when the Keychain refuses. The key stays on this
    /// iPhone: a backup restored to another phone has none. An update also moves an older item to this class.
    static func set(_ key: String, for role: ModelRole) -> Bool {
        let item = query(role) as CFDictionary
        guard !key.isEmpty else {
            let status = SecItemDelete(item)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let attributes: [CFString: Any] = [
            kSecValueData: Data(key.utf8),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(item, attributes as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(query(role).merging(attributes) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    private static func query(_ role: ModelRole) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: role.rawValue]
    }
}
