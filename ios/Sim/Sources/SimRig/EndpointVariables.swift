import AgentKit
import Foundation

/// The environment variables of one role's endpoint: its server, its model, its key, and for the chat role its
/// options. Jev sends none of the options, so it has no variables for them.
public struct EndpointVariables {
    public let url: String
    public let model: String
    public let key: String
    /// Read when `key` is unset: the chat role's default server is OpenRouter.
    public let fallbackKey: String?
    /// `none`, `minimal`, `low`, `medium` or `high`.
    public let effort: String?
    /// A positive integer.
    public let maxTokens: String?
    /// `1` or `0`.
    public let json: String?

    public init(_ role: ModelRole) {
        let prefix = "HIDPHONE_\(role.rawValue.uppercased())_"
        url = prefix + "URL"
        model = prefix + "MODEL"
        key = prefix + "KEY"
        fallbackKey = role == .chat ? "OPENROUTER_API_KEY" : nil
        effort = role == .chat ? prefix + "EFFORT" : nil
        maxTokens = role == .chat ? prefix + "MAX_TOKENS" : nil
        json = role == .chat ? prefix + "JSON" : nil
    }

    /// The lines of the usage text.
    public var usage: [String] {
        var lines = ["\(url), \(model), \(key)" + (fallbackKey.map { " (else \($0))" } ?? "")]
        if let effort, let maxTokens, let json {
            let efforts = ReasoningEffort.allCases.map(\.rawValue).joined(separator: ", ")
            lines.append("\(effort) (\(efforts)), \(maxTokens) (a positive integer), \(json) (1 or 0)")
        }
        return lines
    }
}

/// A variable whose value the run cannot use. The description names the variable.
public struct EndpointVariableError: Error, Equatable, CustomStringConvertible {
    public let description: String
}

extension ModelSettings {
    /// The endpoints that `environment` sets. An unset variable keeps the default endpoint's value; a key that is
    /// unset stays empty.
    public init(environment: [String: String]) throws(EndpointVariableError) {
        self.init()
        for role in ModelRole.allCases {
            let names = EndpointVariables(role)
            if let text = environment[names.url] {
                guard let url = URL(string: text) else {
                    throw EndpointVariableError(description: "\(names.url) is not a URL")
                }
                self[role].baseURL = url
            }
            self[role].model = environment[names.model] ?? self[role].model
            self[role].apiKey = environment[names.key] ?? names.fallbackKey.flatMap { environment[$0] } ?? ""
            if let name = names.effort, let text = environment[name] {
                guard let effort = ReasoningEffort(rawValue: text) else {
                    let efforts = ReasoningEffort.allCases.map(\.rawValue).joined(separator: ", ")
                    throw EndpointVariableError(description: "\(name) is not one of \(efforts)")
                }
                self[role].reasoningEffort = effort
            }
            if let name = names.maxTokens, let text = environment[name] {
                guard let limit = Int(text), limit > 0 else {
                    throw EndpointVariableError(description: "\(name) is not a positive integer")
                }
                self[role].maxTokens = limit
            }
            if let name = names.json, let text = environment[name] {
                switch text {
                case "1": self[role].jsonMode = true
                case "0": self[role].jsonMode = false
                default: throw EndpointVariableError(description: "\(name) is not 1 or 0")
                }
            }
        }
    }
}
