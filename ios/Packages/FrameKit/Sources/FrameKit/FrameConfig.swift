import Foundation

/// Capture settings the app sets with `POST /config`. The server owns `lan`; the extension applies the rest.
public struct FrameConfig: Sendable, Equatable, Codable {
    public static let fpsCapRange: ClosedRange<Double> = 1...30
    public static let maxEdgeRange: ClosedRange<Int> = 320...2560
    public static let qualityRange: ClosedRange<Double> = 0.1...1.0

    /// Kept frames per second at most. The extension drops frames that arrive sooner than `1 / fpsCap` after the last kept one.
    public var fpsCap: Double
    /// Long side of served frames, in pixels.
    public var maxEdge: Int
    /// JPEG quality, 0.1 to 1.0.
    public var quality: Double
    /// Whether the server also listens on the LAN address: Wi-Fi, otherwise the Personal Hotspot bridge.
    public var lan: Bool

    public init(fpsCap: Double = 5, maxEdge: Int = 1280, quality: Double = 0.7, lan: Bool = false) {
        self.fpsCap = fpsCap
        self.maxEdge = maxEdge
        self.quality = quality
        self.lan = lan
    }
}

struct ConfigError: Error, Equatable {
    let message: String

    init(_ message: String) {
        self.message = message
    }
}

/// A `POST /config` body: any subset of the config fields. Unknown fields, wrong types and out-of-range values are errors.
struct ConfigPatch: Decodable, Equatable {
    var fpsCap: Double?
    var maxEdge: Int?
    var quality: Double?
    var lan: Bool?

    private enum Key: String, CodingKey {
        case fpsCap, maxEdge, quality, lan
    }

    private struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(fpsCap: Double? = nil, maxEdge: Int? = nil, quality: Double? = nil, lan: Bool? = nil) {
        self.fpsCap = fpsCap
        self.maxEdge = maxEdge
        self.quality = quality
        self.lan = lan
    }

    init(from decoder: any Decoder) throws {
        let all = try decoder.container(keyedBy: AnyKey.self)
        for key in all.allKeys where Key(stringValue: key.stringValue) == nil {
            throw ConfigError("unknown field \(key.stringValue)")
        }
        let fields = try decoder.container(keyedBy: Key.self)
        fpsCap = try Self.field(fields, .fpsCap, "a number")
        maxEdge = try Self.field(fields, .maxEdge, "an integer")
        quality = try Self.field(fields, .quality, "a number")
        lan = try Self.field(fields, .lan, "a bool")
    }

    private static func field<T: Decodable>(_ fields: KeyedDecodingContainer<Key>, _ key: Key, _ kind: String) throws -> T? {
        do {
            return try fields.decodeIfPresent(T.self, forKey: key)
        } catch {
            throw ConfigError("\(key.stringValue) must be \(kind)")
        }
    }

    static func parse(_ body: Data) throws(ConfigError) -> ConfigPatch {
        let patch: ConfigPatch
        do {
            patch = try JSONDecoder().decode(ConfigPatch.self, from: body)
        } catch let error as ConfigError {
            throw error
        } catch {
            throw ConfigError("body must be a JSON object")
        }
        if let fpsCap = patch.fpsCap, !FrameConfig.fpsCapRange.contains(fpsCap) {
            throw ConfigError("fpsCap must be between 1 and 30")
        }
        if let maxEdge = patch.maxEdge, !FrameConfig.maxEdgeRange.contains(maxEdge) {
            throw ConfigError("maxEdge must be between 320 and 2560")
        }
        if let quality = patch.quality, !FrameConfig.qualityRange.contains(quality) {
            throw ConfigError("quality must be between 0.1 and 1.0")
        }
        return patch
    }

    func applied(to config: FrameConfig) -> FrameConfig {
        var result = config
        if let fpsCap { result.fpsCap = fpsCap }
        if let maxEdge { result.maxEdge = maxEdge }
        if let quality { result.quality = quality }
        if let lan { result.lan = lan }
        return result
    }
}

/// The current config, and the `POST /config` logic: validate, switch LAN if asked, store, notify.
final class ConfigController: Sendable {
    private let state: Locked<FrameConfig>
    private let onChange: @Sendable (FrameConfig) -> Void

    init(_ initial: FrameConfig, onChange: @escaping @Sendable (FrameConfig) -> Void) {
        state = Locked(initial)
        self.onChange = onChange
    }

    var current: FrameConfig {
        state.withLock { $0 }
    }

    /// Validates `body` and applies it. `switchLAN` runs first when `lan` changes; if it throws, nothing changes.
    /// `onChange` runs once with the new config when any value changed.
    func apply(_ body: Data, switchLAN: @Sendable (Bool) async throws -> Void) async -> Result<FrameConfig, ConfigError> {
        let patch: ConfigPatch
        do {
            patch = try ConfigPatch.parse(body)
        } catch {
            return .failure(error)
        }
        if let lan = patch.lan, lan != current.lan {
            do {
                try await switchLAN(lan)
            } catch {
                return .failure(ConfigError("lan: \(error)"))
            }
        }
        return .success(update { patch.applied(to: $0) })
    }

    /// Replaces the config through `change` and calls `onChange` if the value changed.
    @discardableResult
    func update(_ change: (FrameConfig) -> FrameConfig) -> FrameConfig {
        let (old, new) = state.withLock { config -> (FrameConfig, FrameConfig) in
            let old = config
            config = change(config)
            return (old, config)
        }
        if new != old { onChange(new) }
        return new
    }
}
