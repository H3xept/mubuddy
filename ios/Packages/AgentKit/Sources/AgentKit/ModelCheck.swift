import CoreGraphics

extension ModelRole {
    /// Sends one request that proves `endpoint` can fill this role: the server answers, it accepts the key, it knows
    /// the model, and the model sees the image. The image is plain red, and the check passes only when the answer
    /// names red: a server that drops the image cannot know it. Throws an error whose description says what is wrong.
    ///
    /// The request is not retried, so the check takes at most the client's timeout: 60 s for chat, 30 s for Jev.
    public func check(_ endpoint: Endpoint, transport: any HTTPTransport = URLSessionTransport()) async throws {
        let image = try Self.redImage()
        let answer: String
        switch self {
        case .chat:
            var client = ModelClient(endpoint: endpoint, transport: transport)
            client.retries = false
            let prompt = Prompt(
                system: "You check that a server works.", user: "What colour is this image? Reply with one word.")
            let reply = try await client.complete(prompt: prompt, jpeg: image.jpeg)
            if reply.lowercased().split(whereSeparator: { !$0.isLetter }).contains("red") { return }
            answer = reply
        case .jev:
            var client = JevClient(endpoint: endpoint, transport: transport)
            client.retries = false
            // Red is not the first option, because Jev leans toward the first one.
            let question = JevQuestion.choice(
                instructions: "Which colour fills the image `screen`?", options: ["blue", "green", "red", "yellow"])
            guard let choice = try await client.ask(state: [:], screen: image, questions: ["colour": question])
                .choice("colour")
            else { throw ModelClientError.malformedResponse("no answer to the question") }
            if choice == "red" { return }
            answer = choice
        }
        throw ModelClientError.malformedResponse(
            "the model answered \(JSONValue.quote(answer)) about a red image, so it does not see images")
    }

    /// A 320 x 320 red JPEG: within Jev's image limits (280 to 1568 px per side), and a few hundred bytes.
    private static func redImage() throws -> Screenshot {
        let context = CGContext(
            data: nil, width: 320, height: 320, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 320))
        return try Screenshot(encoding: context.makeImage()!, quality: 0.6)
    }
}
