import Foundation
import Security

/// The frame API token that the app and the broadcast extension share through the keychain (`docs/protocol.md` section 2).
public enum SharedToken {
    /// The service name of the one generic-password item. The item names no access group, so it lands in the first
    /// group of the `keychain-access-groups` entitlement, which both targets list first.
    static let service = "com.leonardocascianelli.hidphone.frame-token"

    /// Reads the token, or creates and stores a fresh one when none exists.
    /// Throws `SharedTokenError` when the keychain refuses, for example before the first unlock after a restart.
    public static func loadOrCreate() throws -> String {
        if let token = try load() { return token }
        let token = TokenAuthority.randomToken()
        let status = SecItemAdd([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData: Data(token.utf8),
        ] as CFDictionary, nil)
        switch status {
        case errSecSuccess: return token
        // The other process created the item between the read and the add.
        case errSecDuplicateItem:
            guard let existing = try load() else { throw SharedTokenError(status: errSecItemNotFound) }
            return existing
        default: throw SharedTokenError(status: status)
        }
    }

    private static func load() throws -> String? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching([
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecReturnData: true,
        ] as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let token = String(data: data, encoding: .utf8), !token.isEmpty else {
                throw SharedTokenError(status: errSecDecode)
            }
            return token
        case errSecItemNotFound: return nil
        default: throw SharedTokenError(status: status)
        }
    }
}

/// The keychain refused to read or store the shared token.
public struct SharedTokenError: Error, CustomStringConvertible {
    public let status: OSStatus

    public var description: String {
        let reason = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
        return "the keychain did not give the frame token: \(reason) (OSStatus \(status))"
    }
}
