import Foundation
import Testing

@testable import AgentKit

struct ModelSettingsTests {
    /// A server on the user's own network usually takes no key; any other one, like the OpenRouter default, needs one.
    @Test(arguments: [
        ("https://openrouter.ai/api/v1", "z-ai/glm-5.4", true),
        ("http://localhost:1234/v1", "qwen", false),
        ("http://127.0.0.1:1234/v1", "qwen", false),
        ("http://[::1]:1234/v1", "qwen", false),
        ("http://192.168.1.20:8080/v1", "qwen", false),
        ("http://10.0.0.5:8080/v1", "qwen", false),
        ("http://172.20.0.5:8080/v1", "qwen", false),
        ("http://mac.local:8080/v1", "qwen", false),
        ("http://172.32.0.5:8080/v1", "qwen", true),
        ("http://localhost:1234/v1", "", true),
    ])
    func aChatEndpointWithoutAKeyIsMissingUnlessItIsLocal(baseURL: String, model: String, missing: Bool) {
        let settings = ModelSettings([.chat: Endpoint(baseURL: URL(string: baseURL)!, model: model)])
        #expect(settings.missing(for: .model) == (missing ? [.chat] : []))
    }

    @Test func aKeyFillsAnEndpointThatNeedsOne() {
        var settings = ModelSettings()
        settings[.chat].apiKey = "sk-chat"
        #expect(settings.missing(for: .modelWithJev) == [.jev])
        settings[.jev].apiKey = "ts-jev"
        #expect(settings.missing(for: .modelWithJev) == [])
    }

    /// A log line, an error text or a dump must never carry a key.
    @Test func noTextOfTheSettingsShowsAKey() {
        let settings = ModelSettings([.chat: Endpoint(baseURL: URL(string: "https://openrouter.ai/api/v1")!, model: "m",
                                                      apiKey: "sk-secret-123")])
        var dumped = ""
        dump(settings, to: &dumped)
        for text in ["\(settings)", String(reflecting: settings), "\(settings[.chat])", dumped] {
            #expect(!text.contains("sk-secret"), "\(text)")
        }
    }
}

struct ModelCheckTests {
    let chat = Endpoint(baseURL: URL(string: "https://api.example.com/v1")!, model: "m", apiKey: "k")

    func jevBody(choice: String) -> String {
        #"{"answers": {"colour": {"type": "choice", "choice": "\#(choice)", "confidence": 0.9}}}"#
    }

    @Test(arguments: ["Red", "red.", "The image is red."])
    func aChatModelThatNamesTheColourPasses(reply: String) async throws {
        try await ModelRole.chat.check(chat, transport: FakeTransport(status: 200, body: chatBody(reply)))
    }

    /// A server that drops the image part can still answer; only the colour proves that the model saw it.
    @Test(arguments: ["ok", "I cannot see images.", "Colored"])
    func aChatModelThatDoesNotNameTheColourFails(reply: String) async {
        await #expect(throws: ModelClientError.self) {
            try await ModelRole.chat.check(chat, transport: FakeTransport(status: 200, body: chatBody(reply)))
        }
    }

    /// The Test button waits for one request at most: a busy server is reported, not retried.
    @Test func theCheckSendsOneRequest() async {
        let transport = FakeTransport([.http(503, "busy"), .http(200, chatBody("red"))])
        await #expect(throws: ModelClientError.http(status: 503, message: "busy")) {
            try await ModelRole.chat.check(chat, transport: transport)
        }
        #expect(await transport.requests.count == 1)
    }

    @Test func jevThatChoosesTheColourPasses() async throws {
        try await ModelRole.jev.check(
            ModelRole.jev.defaultEndpoint, transport: FakeTransport(status: 200, body: jevBody(choice: "red")))
    }

    @Test func jevThatChoosesAnotherColourFails() async {
        await #expect(throws: ModelClientError.self) {
            try await ModelRole.jev.check(
                ModelRole.jev.defaultEndpoint, transport: FakeTransport(status: 200, body: jevBody(choice: "blue")))
        }
    }
}

struct ModelListTests {
    let chat = Endpoint(baseURL: URL(string: "https://api.example.com/v1")!, model: "", apiKey: "k")

    /// The chat role needs image input and text output; a server that says nothing about either keeps the model.
    @Test func theChatListKeepsOnlyModelsThatReadImagesAndWriteText() async throws {
        let body = """
            {"data": [
              {"id": "a/vision", "name": "A: Vision", "architecture": {"input_modalities": ["text", "image"], "output_modalities": ["text"]}},
              {"id": "a/text-only", "name": "A: Text", "architecture": {"input_modalities": ["text"], "output_modalities": ["text"]}},
              {"id": "a/painter", "name": "A: Painter", "architecture": {"input_modalities": ["text", "image"], "output_modalities": ["image"]}},
              {"id": "llava:13b", "object": "model"}
            ]}
            """
        let transport = FakeTransport(status: 200, body: body)
        let models = try await ModelRole.chat.models(at: chat, transport: transport)
        #expect(models == [ModelOption(id: "a/vision", name: "A: Vision"), ModelOption(id: "llava:13b")])
        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://api.example.com/v1/models")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer k")
    }

    /// TypeSafe lists only its aliases, but the pinned default must stay one tap away.
    @Test func theJevListPutsTheUnlistedDefaultFirst() async throws {
        let body = """
            {"models": [
              {"name": "jev-latest", "description": "The most recent stable release.", "release_date": "2026-10-14"},
              {"name": "jev-preview", "description": "The most recent release.", "release_date": "2026-10-14"}
            ]}
            """
        var endpoint = ModelRole.jev.defaultEndpoint
        endpoint.model = "jev-latest"
        let models = try await ModelRole.jev.models(at: endpoint, transport: FakeTransport(status: 200, body: body))
        #expect(models.map(\.id) == ["jev-1.14.0", "jev-latest", "jev-preview"])
        #expect(models[1].detail == "The most recent stable release.")
    }

    /// The picker shows the current choice even when the server no longer lists it, and never twice.
    @Test(arguments: [("gone/model", ["gone/model", "a/vision"]), ("a/vision", ["a/vision"])])
    func theCurrentModelIsAlwaysOffered(current: String, ids: [String]) async throws {
        var endpoint = chat
        endpoint.model = current
        let body = #"{"data": [{"id": "a/vision"}]}"#
        let models = try await ModelRole.chat.models(at: endpoint, transport: FakeTransport(status: 200, body: body))
        #expect(models.map(\.id) == ids)
    }

    @Test func anAnswerWithoutAListIsAnError() async {
        await #expect(throws: ModelClientError.malformedResponse("no model list in the answer")) {
            try await ModelRole.jev.models(
                at: ModelRole.jev.defaultEndpoint, transport: FakeTransport(status: 200, body: #"{"data": []}"#))
        }
    }

    /// A busy server shows at once in the picker: one request, no retry.
    @Test func aBusyServerIsReportedWithoutRetry() async {
        let transport = FakeTransport([.http(429, "slow down"), .http(200, #"{"data": []}"#)])
        await #expect(throws: ModelClientError.http(status: 429, message: "slow down")) {
            try await ModelRole.chat.models(at: chat, transport: transport)
        }
        #expect(await transport.requests.count == 1)
    }
}

struct ControlMethodTests {
    static let targetTap = #"{"action": "tap", "target": "the Wi-Fi row"}"#
    static let jevBox = """
        {"answers": {
          "box": {"type": "box", "box": {"left": 0.1, "top": 0.2, "right": 0.3, "bottom": 0.4}, "confidence": 0.8},
          "visible": {"type": "noul", "noul": 0.9}
        }}
        """
    let input = StepInput(goal: "Turn on Wi-Fi", screen: Screenshot(jpeg: Data([1]), width: 472, height: 1024), history: [])

    /// A swap would send taps by coordinates past Jev, or ask Jev where the model gave a point.
    @Test func modelPointsByCoordinatesAndModelWithJevByTarget() async throws {
        let alone = FakeTransport([.http(200, chatBody(Self.targetTap))])
        let aloneDecision = try await ControlMethod.model.makeDecider(ModelSettings(), transport: alone).decide(input)
        guard case let .skip(entry) = aloneDecision else { Issue.record("expected a skip, got \(aloneDecision)"); return }
        #expect(entry.result.hasPrefix("parse error"))
        #expect(await alone.requests.count == 1)

        let withJev = FakeTransport([.http(200, chatBody(Self.targetTap)), .http(200, Self.jevBox)])
        let decision = try await ControlMethod.modelWithJev.makeDecider(ModelSettings(), transport: withJev).decide(input)
        guard case let .act(chosen) = decision else { Issue.record("expected an action, got \(decision)"); return }
        #expect(chosen.action == .tap(x: 200, y: 300))
        #expect(await withJev.requests.last?.url?.lastPathComponent == "systemone")
    }
}
