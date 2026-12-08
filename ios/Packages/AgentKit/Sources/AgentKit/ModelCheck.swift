import CoreGraphics

extension ModelRole {
    /// Sends one small request that proves `endpoint` can fill this role: the server answers, it accepts the key,
    /// it knows the model, and the model takes an image. Throws an error whose description says what is wrong.
    public func check(_ endpoint: Endpoint, transport: any HTTPTransport = URLSessionTransport()) async throws {
        let image = try Self.greyImage()
        switch self {
        case .chat:
            let prompt = Prompt(system: "You check that a server works.", user: "Reply with the word ok.")
            _ = try await ModelClient(endpoint: endpoint, transport: transport).complete(prompt: prompt, jpeg: image.jpeg)
        case .jev:
            let answers = try await JevClient(endpoint: endpoint, transport: transport).ask(
                state: [:], screen: image, questions: ["grey": .noul(instructions: "Is the image `screen` grey?")])
            guard answers.noul("grey") != nil else {
                throw ModelClientError.malformedResponse("no answer to the question")
            }
        }
    }

    /// A 320 x 320 grey JPEG: within Jev's image limits (280 to 1568 px per side), and a few hundred bytes.
    private static func greyImage() throws -> Screenshot {
        let context = CGContext(
            data: nil, width: 320, height: 320, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 320))
        return try Screenshot(encoding: context.makeImage()!, quality: 0.6)
    }
}
