import Foundation
import Testing
@testable import FrameKit

/// Runs the real `NWListener` on 127.0.0.1 with a free port and talks to it with URLSession.
@Suite(.serialized) struct EndToEndTests {
    private let session = URLSession(configuration: .ephemeral)

    private func get(_ url: String, token: String? = testToken, method: String = "GET", body: String? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        request.timeoutInterval = 5
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body { request.httpBody = Data(body.utf8) }
        let (data, response) = try await session.data(for: request)
        return (data, response as! HTTPURLResponse)
    }

    private func startServer(_ store: FrameStore, lanAddress: String? = nil) async throws -> (FrameServer, String) {
        let server = FrameServer(store: store, options: .init(port: 0, auth: .token(testToken), lanAddress: { lanAddress }))
        try await server.start()
        let port = try #require(server.port)
        #expect(port != 0)
        return (server, "http://127.0.0.1:\(port)")
    }

    @Test func servesStatusAndFrames() async throws {
        let store = FrameStore()
        let (server, base) = try await startServer(store)
        defer { server.stop() }

        let (statusData, statusResponse) = try await get("\(base)/status")
        #expect(statusResponse.statusCode == 200)
        #expect(statusResponse.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let status = try #require(try JSONSerialization.jsonObject(with: statusData) as? [String: Any])
        #expect(status["seq"] as? Int == 0)
        #expect(status["live"] as? Bool == false)

        #expect(try await get("\(base)/frame.jpg").1.statusCode == 503)
        #expect(try await get("\(base)/frame.jpg", token: nil).1.statusCode == 401)

        publish(store, 1, width: 590, height: 1280, orientation: .down)
        let (jpeg, frameResponse) = try await get("\(base)/frame.jpg")
        #expect(frameResponse.statusCode == 200)
        #expect(jpeg == fakeJPEG(1))
        #expect(frameResponse.value(forHTTPHeaderField: "Content-Type") == "image/jpeg")
        #expect(frameResponse.value(forHTTPHeaderField: "X-Frame-Seq") == "1")
        #expect(frameResponse.value(forHTTPHeaderField: "X-Frame-Width") == "590")
        #expect(frameResponse.value(forHTTPHeaderField: "X-Frame-Height") == "1280")
        #expect(frameResponse.value(forHTTPHeaderField: "X-Frame-Orientation") == "down")
        #expect(frameResponse.value(forHTTPHeaderField: "X-Frame-Age-Ms") != nil)

        async let polled = get("\(base)/frame.jpg?after=1&wait=5000")
        #expect(await eventually { store.status().clients == 1 })
        publish(store, 2)
        let (polledJPEG, polledResponse) = try await polled
        #expect(polledResponse.value(forHTTPHeaderField: "X-Frame-Seq") == "2")
        #expect(polledJPEG == fakeJPEG(2))
    }

    /// URLSession parses multipart responses itself, so this test reads the raw bytes over TCP.
    @Test func streamsOverTheSocketAndNoticesTheClientLeaving() async throws {
        let store = FrameStore()
        let (server, _) = try await startServer(store)
        defer { server.stop() }
        publish(store, 1)

        let client = RawClient(port: server.port!)
        client.send("GET /stream?fps=30 HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer \(testToken)\r\n\r\n")
        #expect(await eventually { partSeqs(client.received) == [1] })
        publish(store, 2)
        #expect(await eventually { partSeqs(client.received) == [1, 2] })
        let text = String(decoding: client.received, as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=frame\r\n"))
        #expect(mjpegParts(client.received)?.map(\.body) == [fakeJPEG(1), fakeJPEG(2)])
        #expect(store.status().clients == 1)

        client.close()
        #expect(await eventually { store.status().clients == 0 })
    }

    @Test func serverClosesTheConnectionAfterAResponse() async throws {
        let (server, _) = try await startServer(FrameStore())
        defer { server.stop() }
        let client = RawClient(port: server.port!)
        client.send("GET /status HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer \(testToken)\r\n\r\n")
        #expect(await eventually { client.peerClosed })
        let text = String(decoding: client.received, as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(text.contains("\r\nConnection: close\r\n"))
        client.close()
    }

    @Test func stopClosesTheListenerAndEndsLongPolls() async throws {
        let store = FrameStore()
        let (server, base) = try await startServer(store)
        publish(store, 1)
        let start = ContinuousClock.now
        let poll = Task { try await get("\(base)/frame.jpg?after=1&wait=30000") }
        #expect(await eventually { store.status().clients == 1 })
        server.stop()
        _ = try? await poll.value
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(store.status().clients == 0)
        #expect(server.port == nil)
        await #expect(throws: URLError.self) { try await get("\(base)/status") }
    }

    @Test func lanConfigOpensAndClosesTheSecondListener() async throws {
        // IPv6 loopback stands in for the LAN address: a second address on the same port.
        let store = FrameStore()
        let (server, base) = try await startServer(store, lanAddress: "::1")
        defer { server.stop() }
        let lanBase = "http://[::1]:\(server.port!)"

        await #expect(throws: URLError.self) { try await get("\(lanBase)/status") }
        let (on, onResponse) = try await get("\(base)/config", method: "POST", body: #"{"lan": true}"#)
        #expect(onResponse.statusCode == 200)
        #expect((try JSONSerialization.jsonObject(with: on) as? [String: Any])?["lan"] as? Bool == true)
        #expect(server.config.lan)
        #expect(try await get("\(lanBase)/status").1.statusCode == 200)

        #expect(try await get("\(lanBase)/config", method: "POST", body: #"{"lan": false}"#).1.statusCode == 200)
        await #expect(throws: URLError.self) { try await get("\(lanBase)/status") }
        #expect(try await get("\(base)/status").1.statusCode == 200)
    }

    @Test func lanWithoutAddressGets400() async throws {
        let (server, base) = try await startServer(FrameStore(), lanAddress: nil)
        defer { server.stop() }
        let (body, response) = try await get("\(base)/config", method: "POST", body: #"{"lan": true}"#)
        #expect(response.statusCode == 400)
        #expect((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["error"] as? String == "lan: no Wi-Fi or hotspot address")
        #expect(server.config.lan == false)
    }

    @Test func busyPortFailsStart() async throws {
        let (first, _) = try await startServer(FrameStore())
        defer { first.stop() }
        let second = FrameServer(store: FrameStore(), options: .init(port: first.port!, auth: .token(testToken)))
        await #expect(throws: (any Error).self) { try await second.start() }
        #expect(second.port == nil)
    }
}
