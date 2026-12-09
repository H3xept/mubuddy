import Foundation
import Testing

@testable import AgentKit

struct JevAppCheckTests {
    func jevBody(app: Double, search: Double, top: Double) -> String {
        """
        {"answers": {
          "app": {"type": "noul", "noul": \(app)},
          "search": {"type": "noul", "noul": \(search)},
          "top": {"type": "noul", "noul": \(top)}
        }}
        """
    }

    func check(_ transport: FakeTransport) -> JevAppCheck {
        JevAppCheck(client: JevClient(
            endpoint: Endpoint(baseURL: URL(string: "https://api.typesafe.ai/v1")!, model: "jev-1.14.0", apiKey: "k"),
            transport: transport))
    }

    @Test(arguments: [
        // No search on the screen: a low app score says nothing about the app.
        (0.05, 0.5, 0.0, AppPresence.unsure),
        (0.9, 0.9, 0.9, .present),
        (0.1, 0.9, 0.1, .absent),
        // Listed below another top hit: Return would open the other one.
        (0.9, 0.9, 0.2, .unsure),
        (0.5, 0.9, 0.5, .unsure),
    ])
    func mapsTheScoresToThePresence(app: Double, search: Double, top: Double, presence: AppPresence) async throws {
        let transport = FakeTransport(status: 200, body: jevBody(app: app, search: search, top: top))
        #expect(try await check(transport).presence(of: "Notes", in: try makeScreenshot(width: 590, height: 1280))
            == presence)
    }

    /// An unreachable Jev must not hold `open_app`: one attempt with a short timeout, no retry.
    @Test func sendsOneRequestWithTheNameAndRetriesNothing() async throws {
        let transport = FakeTransport([.http(503, "{}"), .http(200, jevBody(app: 0.9, search: 0.9, top: 0.9))])
        await #expect(throws: ModelClientError.self) {
            try await check(transport).presence(of: "Notes", in: try makeScreenshot(width: 590, height: 1280))
        }
        let requests = await transport.requests
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.timeoutInterval == 5)
        #expect((request.jsonBody["state"] as? [String: String])?["name"] == "Notes")
    }

    /// Jev scores the `search` question lower and less steadily with "name" before "screen", and the thresholds
    /// were measured with "screen" first.
    @Test func statesTheScreenBeforeTheName() async throws {
        let transport = FakeTransport(status: 200, body: jevBody(app: 0.9, search: 0.9, top: 0.9))
        _ = try await check(transport).presence(of: "Notes", in: try makeScreenshot(width: 590, height: 1280))

        let body = String(decoding: try #require(await transport.requests.first?.httpBody), as: UTF8.self)
        let state = try #require(body.range(of: #""state""#))
        let screen = try #require(body.range(of: #""screen""#, range: state.upperBound..<body.endIndex))
        let name = try #require(body.range(of: #""name""#, range: state.upperBound..<body.endIndex))
        #expect(screen.lowerBound < name.lowerBound)
    }

    @Test func aReplyWithoutAnAnswerIsAnError() async {
        let body = #"{"answers": {"app": {"type": "noul", "noul": 0.9}, "search": {"type": "noul", "noul": 0.9}}}"#
        await #expect(throws: ModelClientError.self) {
            try await check(FakeTransport(status: 200, body: body))
                .presence(of: "Notes", in: try makeScreenshot(width: 590, height: 1280))
        }
    }
}
