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
        var request = URLRequest(url: baseURL.appending(path: path), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        return request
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
        case .chat: Endpoint(baseURL: URL(string: "https://openrouter.ai/api/v1")!, model: "qwen/qwen3-vl-235b-a22b-instruct")
        case .jev: Endpoint(baseURL: URL(string: "https://api.typesafe.ai/v1")!, model: "jev-1.14.0")
        }
    }

    /// False for a role that a local server can fill without a key.
    public var needsKey: Bool { self == .jev }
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

    /// The roles that `method` needs and that cannot work yet: no model name, or no key where the role needs one.
    public func missing(for method: ControlMethod) -> [ModelRole] {
        method.needs.filter { role in
            let endpoint = self[role]
            return endpoint.model.isEmpty || (role.needsKey && endpoint.apiKey.isEmpty)
        }
    }
}
