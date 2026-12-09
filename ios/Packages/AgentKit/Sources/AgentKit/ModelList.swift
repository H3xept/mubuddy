import Foundation

/// One model that the settings screen offers for a role.
public struct ModelOption: Equatable, Sendable, Identifiable {
    /// The name that goes into `Endpoint.model`.
    public let id: String
    /// The server's display name, or the `id` when the server gives none.
    public let name: String
    /// One line under the name, or nil.
    public let detail: String?

    public init(id: String, name: String? = nil, detail: String? = nil) {
        self.id = id
        self.name = name ?? id
        self.detail = detail
    }
}

extension ModelRole {
    /// The models that `endpoint`'s server offers for this role, for the settings screen's model picker.
    ///
    /// It sends `GET {baseURL}/models` with the key. A chat server answers in the OpenAI shape (`data`, each with an
    /// `id`); the list keeps a model only when it takes images and writes text, as far as the server says: OpenRouter
    /// gives `architecture.input_modalities`, while a local server such as Ollama gives none, and then every model
    /// stays. TypeSafe answers with `models`, each with a `name` and a `description`, and lists only its aliases.
    ///
    /// Two names come first when the server does not list them: the role's default model, when `endpoint` is on the
    /// default server (TypeSafe takes the pinned `jev-1.14.0` without listing it), and `endpoint.model`, so the
    /// picker always shows the current choice. The server's list follows in its own order. The request is not
    /// retried, so the list takes at most 30 s. Throws `ModelClientError`.
    public func models(at endpoint: Endpoint, transport: any HTTPTransport = URLSessionTransport()) async throws
        -> [ModelOption]
    {
        let data = try await transport.send(endpoint.jsonGet(path: "models", timeout: 30), retryDelays: [])
        let listed: [ModelOption]
        do {
            switch self {
            case .chat:
                listed = try JSONDecoder().decode(ChatModelList.self, from: data).data
                    .filter { $0.architecture?.takesImagesAndWritesText ?? true }
                    .map { ModelOption(id: $0.id, name: $0.name) }
            case .jev:
                listed = try JSONDecoder().decode(JevModelList.self, from: data).models
                    .map { ModelOption(id: $0.name, detail: $0.description) }
            }
        } catch {
            throw ModelClientError.malformedResponse("no model list in the answer")
        }

        var unlisted: [ModelOption] = []
        func addUnlisted(_ id: String, _ detail: String) {
            guard !id.isEmpty, !listed.contains(where: { $0.id == id }), !unlisted.contains(where: { $0.id == id })
            else { return }
            unlisted.append(ModelOption(id: id, detail: detail))
        }
        if endpoint.baseURL == defaultEndpoint.baseURL {
            addUnlisted(defaultEndpoint.model, "The default. The server takes it but does not list it.")
        }
        addUnlisted(endpoint.model, "The current choice. The server does not list it.")
        return unlisted + listed
    }
}

// MARK: Wire types

private struct ChatModelList: Decodable {
    struct Model: Decodable {
        let id: String
        let name: String?
        let architecture: Architecture?
    }

    struct Architecture: Decodable {
        let inputModalities: [String]?
        let outputModalities: [String]?

        private enum CodingKeys: String, CodingKey {
            case inputModalities = "input_modalities"
            case outputModalities = "output_modalities"
        }

        var takesImagesAndWritesText: Bool {
            (inputModalities?.contains("image") ?? true) && (outputModalities?.contains("text") ?? true)
        }
    }

    let data: [Model]
}

private struct JevModelList: Decodable {
    struct Model: Decodable {
        let name: String
        let description: String?
    }

    let models: [Model]
}
