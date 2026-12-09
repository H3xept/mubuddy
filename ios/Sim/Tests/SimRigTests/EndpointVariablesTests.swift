import AgentKit
import Foundation
import Testing

@testable import SimRig

struct EndpointVariablesTests {
    @Test func unsetVariablesKeepTheDefaultEndpoints() throws {
        let models = try ModelSettings(environment: [:])
        for role in ModelRole.allCases {
            #expect(models[role] == role.defaultEndpoint)
        }
    }

    @Test func theChatOptionsComeFromTheEnvironment() throws {
        let models = try ModelSettings(environment: [
            "HIDPHONE_CHAT_EFFORT": "none", "HIDPHONE_CHAT_MAX_TOKENS": "900", "HIDPHONE_CHAT_JSON": "0",
        ])
        #expect(models[.chat].reasoningEffort == .off)
        #expect(models[.chat].maxTokens == 900)
        #expect(!models[.chat].jsonMode)
        #expect(models[.jev] == ModelRole.jev.defaultEndpoint)
    }

    /// A value that the run cannot use stops it before the first step, like a bad URL, rather than run without it.
    @Test(arguments: [
        ("HIDPHONE_CHAT_EFFORT", "fast"), ("HIDPHONE_CHAT_EFFORT", "Low"), ("HIDPHONE_CHAT_MAX_TOKENS", "0"),
        ("HIDPHONE_CHAT_MAX_TOKENS", "-5"), ("HIDPHONE_CHAT_MAX_TOKENS", "4k"), ("HIDPHONE_CHAT_JSON", "yes"),
        ("HIDPHONE_CHAT_URL", ""),
    ])
    func aBadValueIsAnErrorThatNamesItsVariable(name: String, value: String) {
        let error = #expect(throws: EndpointVariableError.self) {
            try ModelSettings(environment: [name: value])
        }
        #expect(error?.description.hasPrefix(name + " ") == true)
    }
}
