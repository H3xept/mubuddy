import Foundation

/// Where one model is served.
public struct Endpoint: Equatable, Sendable, Codable {
    /// The API root, e.g. `https://openrouter.ai/api/v1`. A client appends its own path.
    public var baseURL: URL
    public var model: String
    /// Sent as `Authorization: Bearer <apiKey>`; an empty key sends no such header.
    /// It is not encoded: the app keeps keys in the Keychain.
    public var apiKey = ""

    public init(baseURL: URL, model: String, apiKey: String = "") {
        self.baseURL = baseURL
        self.model = model
        self.apiKey = apiKey
    }

    private enum CodingKeys: String, CodingKey {
        case baseURL, model
    }

    /// A JSON POST to `{baseURL}/{path}` that carries the key. Each client adds its body.
    func jsonPost(path: String, timeout: TimeInterval) -> URLRequest {
        var request = jsonGet(path: path, timeout: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    /// A GET of `{baseURL}/{path}` that accepts JSON and carries the key.
    func jsonGet(path: String, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: path), timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// False for a server on a loopback address (`localhost`, 127.0.0.0/8, `::1`), at a `.local` name, or at a
    /// private IPv4 address (10/8, 172.16/12, 192.168/16): a server on the user's own network usually takes no key.
    /// True for every other host, e.g. the OpenRouter default, which refuses a request without one.
    public var needsKey: Bool {
        guard let host = baseURL.host()?.lowercased() else { return true }
        if host == "localhost" || host == "::1" || host.hasSuffix(".local") { return false }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard parts.count == 4 else { return true }
        switch (parts[0], parts[1]) {
        case (127, _), (10, _), (172, 16...31), (192, 168): return false
        default: return true
        }
    }
}

// The key never shows in a description, a debug description, or a dump: a log line must not leak it.
extension Endpoint: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private var shownKey: String { apiKey.isEmpty ? "none" : "<redacted>" }

    public var description: String {
        "Endpoint(baseURL: \(baseURL.absoluteString), model: \(model), apiKey: \(shownKey))"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: ["baseURL": baseURL, "model": model, "apiKey": shownKey])
    }
}

/// A job that a model does for the agent. Each role has one endpoint in `ModelSettings`.
public enum ModelRole: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Reads the screenshot and chooses the next action: any OpenAI-compatible chat server with image input.
    case chat
    /// Finds a described element on the screenshot: TypeSafe's question-answering model.
    case jev

    public var id: Self { self }

    public var title: String {
        switch self {
        case .chat: "Chat model"
        case .jev: "Jev"
        }
    }

    /// One line for the settings screen: what the model does and which API the server must speak.
    public var summary: String {
        switch self {
        case .chat: "Chooses each action. Any OpenAI-compatible server with image input."
        case .jev: "Finds the element to tap. A TypeSafe key."
        }
    }

    /// What a fresh install shows. The key is empty.
    public var defaultEndpoint: Endpoint {
        switch self {
        case .chat: Endpoint(baseURL: URL(string: "https://openrouter.ai/api/v1")!, model: "z-ai/glm-5.4")
        case .jev: Endpoint(baseURL: URL(string: "https://api.typesafe.ai/v1")!, model: "jev-1.14.0")
        }
    }
}

/// The endpoint of each role. A role that was never set has its default endpoint.
public struct ModelSettings: Equatable, Sendable {
    private var endpoints: [ModelRole: Endpoint]

    public init(_ endpoints: [ModelRole: Endpoint] = [:]) {
        self.endpoints = endpoints
    }

    public subscript(role: ModelRole) -> Endpoint {
        get { endpoints[role] ?? role.defaultEndpoint }
        set { endpoints[role] = newValue }
    }

    /// The roles that `method` needs and that cannot work yet: no model name, or no key where the endpoint needs one.
    public func missing(for method: ControlMethod) -> [ModelRole] {
        method.needs.filter { role in
            let endpoint = self[role]
            return endpoint.model.isEmpty || (endpoint.needsKey && endpoint.apiKey.isEmpty)
        }
    }
}
