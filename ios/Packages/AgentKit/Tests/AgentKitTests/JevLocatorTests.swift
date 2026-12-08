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
}
