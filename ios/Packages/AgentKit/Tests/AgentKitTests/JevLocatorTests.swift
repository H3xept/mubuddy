import Foundation
import ImageIO
import Testing

@testable import AgentKit

struct JevLocatorTests {
    func jevBody(visible: Double) -> String {
        """
        {"model": "jev-1.14.0", "answers": {
          "box": {"type": "box", "box": {"left": 0.1, "top": 0.2, "right": 0.3, "bottom": 0.45}, "confidence": 0.8},
          "visible": {"type": "noul", "noul": \(visible)}
        }, "usage": {"input_tokens": 1624, "output_tokens": 20}}
        """
    }

    func locator(_ transport: FakeTransport) -> JevLocator {
        JevLocator(client: JevClient(
            endpoint: Endpoint(baseURL: URL(string: "https://api.typesafe.ai/v1")!, model: "jev-1.14.0", apiKey: "k"),
            transport: transport))
    }

    @Test func tapsTheCentreOfTheBox() async throws {
        let location = try await locator(FakeTransport(status: 200, body: jevBody(visible: 0.7)))
            .locate("the Wi-Fi row", in: try makeScreenshot(width: 590, height: 1280))
        #expect(location == .found(
            x: 200, y: 325, grounding: Grounding(target: "the Wi-Fi row", confidence: 0.7, box: [100, 200, 300, 450])))
    }

    @Test func belowTheThresholdTheTargetIsNotVisible() async throws {
        let location = try await locator(FakeTransport(status: 200, body: jevBody(visible: 0.69)))
            .locate("the Wi-Fi row", in: try makeScreenshot(width: 590, height: 1280))
        #expect(location == .notVisible(confidence: 0.69))
    }

    @Test func sendsTheFittedScreenshotAsTheAssetOfScreen() async throws {
        let transport = FakeTransport(status: 200, body: jevBody(visible: 0.9))
        _ = try await locator(transport).locate("the Wi-Fi row", in: try makeScreenshot(width: 590, height: 1280))

        let request = try #require(await transport.requests.first)
        #expect(request.url?.absoluteString == "https://api.typesafe.ai/v1/systemone")
        #expect(request.value(forHTTPHeaderField: "TypeSafe-Danger-Zone-Images") == "true")
        let body = request.jsonBody
        let state = try #require(body["state"] as? [String: String])
        #expect(state["task"] == "the Wi-Fi row")
        let ref = try #require(state["screen"])
        let assets = try #require(body["assets"] as? [String: [String: String]])
        let base64 = try #require(assets[ref]?["data_base64"])
        let image = try #require(Data(base64Encoded: base64))
        let source = try #require(CGImageSourceCreateWithData(image as CFData, nil))
        let size = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(size[kCGImagePropertyPixelWidth] as? Int == 472)
        #expect(size[kCGImagePropertyPixelHeight] as? Int == 1024)
    }

    @Test func aReplyWithoutTheAnswersIsAnError() async {
        let transport = FakeTransport(status: 200, body: #"{"answers": {}}"#)
        await #expect(throws: ModelClientError.self) {
            try await locator(transport).locate("the Wi-Fi row", in: try makeScreenshot(width: 590, height: 1280))
        }
    }

    /// Jev is an outside model: a box that reaches past the image must still give a point on the screen.
    @Test func aBoxPastTheEdgeTapsOnTheScreen() async throws {
        let body = """
            {"answers": {
              "box": {"type": "box", "box": {"left": -0.1, "top": 0.95, "right": 0.05, "bottom": 1.1}, "confidence": null},
              "visible": {"type": "noul", "noul": 0.9}
            }}
            """
        let location = try await locator(FakeTransport(status: 200, body: body))
            .locate("the Back button", in: try makeScreenshot(width: 590, height: 1280))
        #expect(location == .found(
            x: 0, y: 1000, grounding: Grounding(target: "the Back button", confidence: 0.9, box: [-100, 950, 50, 1100])))
    }

    func holdsBody(visible: Double, typed: Double) -> String {
        """
        {"answers": {
          "box": {"type": "box", "box": {"left": 0.1, "top": 0.2, "right": 0.3, "bottom": 0.45}, "confidence": 0.8},
          "visible": {"type": "noul", "noul": \(visible)},
          "typed": {"type": "noul", "noul": \(typed)}
        }}
        """
    }

    func holds(_ transport: FakeTransport) async throws -> Bool {
        try await locator(transport)
            .holds("milk", in: "the search field", on: try makeScreenshot(width: 590, height: 1280))
    }

    @Test func theTextHoldsOnlyWhenTheElementIsVisibleAndHoldsIt() async throws {
        #expect(try await holds(FakeTransport(status: 200, body: holdsBody(visible: 0.69, typed: 0.95))) == false)
        #expect(try await holds(FakeTransport(status: 200, body: holdsBody(visible: 0.9, typed: 0.84))) == false)
        #expect(try await holds(FakeTransport(status: 200, body: holdsBody(visible: 0.7, typed: 0.85))) == true)
    }

    @Test func holdsAsksOneRequestWithTheTargetAndTheText() async throws {
        let transport = FakeTransport(status: 200, body: holdsBody(visible: 0.9, typed: 0.9))
        _ = try await holds(transport)

        let requests = await transport.requests
        #expect(requests.count == 1)
        let state = try #require(requests.first?.jsonBody["state"] as? [String: String])
        #expect(state["task"] == "the search field")
        #expect(state["text"] == "milk")
    }
}

struct JevClientTests {
    /// Jev leans toward the first option of a Choice, so the caller's order must reach it.
    @Test func sendsTheOptionsOfAChoiceInTheirOrder() async throws {
        let options = ["tap", "type", "scroll down", "scroll up", "home", "wait", "no way", "back", "zoom"]
        let transport = FakeTransport(status: 200, body: #"{"answers": {"next": {"type": "choice", "choice": "tap"}}}"#)
        let client = JevClient(endpoint: ModelRole.jev.defaultEndpoint, transport: transport)

        let answers = try await client.ask(
            state: [:], screen: nil, questions: ["next": .choice(instructions: "What next?", options: options)])

        #expect(answers.choice("next") == "tap")
        let body = String(decoding: try #require(await transport.requests.first?.httpBody), as: UTF8.self)
        let positions = options.map { body.range(of: "\"\($0)\":null")?.lowerBound }
        #expect(!positions.contains(nil))
        #expect(positions.compactMap { $0 } == positions.compactMap { $0 }.sorted())
    }
}
