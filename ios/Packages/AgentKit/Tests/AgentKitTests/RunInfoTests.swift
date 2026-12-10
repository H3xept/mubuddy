import Foundation
import Testing

@testable import AgentKit

struct RunInfoTests {
    let jev = Endpoint(baseURL: URL(string: "https://api.typesafe.ai/v1")!, model: "jev-test", apiKey: "ts-secret")

    @Test func theRunInfoHoldsTheModelsAndTheChatOptionsButNoKey() {
        let chat = Endpoint(
            baseURL: URL(string: "https://openrouter.ai/api/v1")!, model: "z-ai/glm-5.4", apiKey: "sk-secret",
            reasoningEffort: .low, maxTokens: 900, jsonMode: true)
        #expect(ControlMethod.modelWithJev.runInfo(ModelSettings([.chat: chat, .jev: jev])) == [
            "method": "modelWithJev", "chat": "z-ai/glm-5.4", "jev": "jev-test", "chat_effort": "low",
            "chat_max_tokens": "900", "chat_json": "true",
        ])
    }

    @Test func theRunInfoOfAMethodWithoutJevNamesTheOptionsLeftToTheServer() {
        let chat = Endpoint(baseURL: URL(string: "http://localhost:1234/v1")!, model: "local-vl")
        #expect(ControlMethod.model.runInfo(ModelSettings([.chat: chat, .jev: jev])) == [
            "method": "model", "chat": "local-vl", "chat_effort": "default", "chat_max_tokens": "default",
            "chat_json": "false",
        ])
    }
}
