import Foundation
import Testing

@testable import AgentKit

struct JevTraceTests {
    /// Every Jev request goes to one path, so only `op` tells a locate from a check in the trace.
    @Test func aJevRequestAddsAJevEventThatNamesItsUse() async throws {
        let transport = FakeTransport(status: 200, body: """
            {"answers": {"box": {"type": "box", "box": {"left": 0.1, "top": 0.2, "right": 0.3, "bottom": 0.45},
             "confidence": 0.8}, "visible": {"type": "noul", "noul": 0.9}}}
            """)
        var client = JevClient(endpoint: ModelRole.jev.defaultEndpoint, transport: transport)
        let trace = StepTrace()
        client.trace = trace

        _ = try await JevLocator(client: client).locate("the Wi-Fi row", in: makeScreenshot(width: 590, height: 1280))

        let sent = try #require(await transport.requests.first?.httpBody)
        let events = trace.drain()
        #expect(events.map(\.name) == ["jev"])
        #expect(events.first?.labels == ["op": "locate"])
        #expect(events.first?.numbers == ["request_bytes": Double(sent.count)])
    }
}
