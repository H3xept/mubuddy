import Foundation

/// Where the server's token comes from.
public enum FrameAuth: Sendable, Equatable {
    /// A token the app shared through the keychain. `POST /claim` always gets `403`.
    case token(String)
    /// Claim fallback: within the claim window after `start()`, the first `POST /claim` gets a fresh token.
    case claim
}

/// Checks request tokens and runs the claim window.
final class TokenAuthority: Sendable {
    private let token: Locked<String?>
    private let claimDeadline: ContinuousClock.Instant?
    private let now: @Sendable () -> ContinuousClock.Instant

    init(_ auth: FrameAuth, claimWindow: Duration = .seconds(10), now: @escaping @Sendable () -> ContinuousClock.Instant) {
        self.now = now
        switch auth {
        case .token(let value):
            token = Locked(value.isEmpty ? nil : value)
            claimDeadline = nil
        case .claim:
            token = Locked(nil)
            claimDeadline = now() + claimWindow
        }
    }

    /// The token for the first claim inside the window; `nil` (answer `403`) for every other claim.
    func claim() -> String? {
        guard let claimDeadline, now() < claimDeadline else { return nil }
        let fresh = Self.randomToken()
        return token.withLock { current in
            guard current == nil else { return nil }
            current = fresh
            return fresh
        }
    }

    /// True if the request carries the token in `Authorization: Bearer` or in `?t=`.
    func authorizes(_ request: HTTPRequest) -> Bool {
        guard let expected = token.withLock({ $0 }) else { return false }
        if let header = request.header("authorization"), let presented = Self.bearerToken(header),
           Self.constantTimeEqual(presented, expected) {
            return true
        }
        if let presented = request.query["t"], Self.constantTimeEqual(presented, expected) {
            return true
        }
        return false
    }

    static func bearerToken(_ header: String) -> String? {
        guard let space = header.firstIndex(of: " "),
              header[..<space].lowercased() == "bearer" else { return nil }
        let value = header[header.index(after: space)...].trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    /// Compares every byte when the lengths match, so the time taken does not reveal where the first difference is.
    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        guard a.utf8.count == b.utf8.count else { return false }
        var difference: UInt8 = 0
        for (x, y) in zip(a.utf8, b.utf8) {
            difference |= x ^ y
        }
        return difference == 0
    }

    /// 256 random bits as 64 lowercase hex digits. `SystemRandomNumberGenerator` is the OS CSPRNG (arc4random on Darwin).
    static func randomToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<4).map { _ in
            let hex = String(generator.next() as UInt64, radix: 16)
            return String(repeating: "0", count: 16 - hex.count) + hex
        }.joined()
    }
}
