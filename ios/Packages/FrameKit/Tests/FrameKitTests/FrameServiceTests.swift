import Foundation
import Testing
@testable import FrameKit

@Suite struct RoutingTests {
    @Test func unknownPathGets404() async {
        let service = makeService()
        #expect(await service.respond(to: request("/nope")).status == 404)
        #expect(await service.respond(to: request("/status/extra")).status == 404)
    }

    @Test(arguments: [("POST", "/status", "GET"), ("POST", "/frame.jpg", "GET"), ("PUT", "/stream", "GET"),
                      ("GET", "/config", "POST"), ("GET", "/claim", "POST")])
    func wrongMethodGets405(method: String, path: String, allowed: String) async {
        let reply = await makeService().respond(to: request(method, path))
        #expect(reply.status == 405)
        #expect(reply.response?.header("Allow") == allowed)
    }

    @Test(arguments: ["/status", "/frame.jpg", "/stream", "/config"])
    func missingTokenGets401(path: String) async {
        let method = path == "/config" ? "POST" : "GET"
        let reply = await makeService().respond(to: request(method, path, token: nil, body: "{}"))
        #expect(reply.status == 401)
        #expect(reply.jsonBody?["error"] is String)
    }

    @Test func wrongTokenGets401() async {
        let service = makeService()
        #expect(await service.respond(to: request("/status", token: "secret-tokeN")).status == 401)
        #expect(await service.respond(to: request("/status", token: "secret-token-longer")).status == 401)
        #expect(await service.respond(to: request("/status?t=wrong", token: nil)).status == 401)
        #expect(await service.respond(to: request("/status?t=", token: nil)).status == 401)
    }

    @Test func emptyFixedTokenAuthorizesNobody() async {
        let service = makeService(auth: .token(""))
        #expect(await service.respond(to: request("/status?t=", token: nil)).status == 401)
    }

    @Test func tokenInQueryOrBearerHeaderIsAccepted() async {
        let service = makeService()
        #expect(await service.respond(to: request("/status?t=\(testToken)", token: nil)).status == 200)
        #expect(await service.respond(to: request("/status")).status == 200)
        let lowercaseScheme = parse("GET /status HTTP/1.1\r\nauthorization: bearer \(testToken)\r\n\r\n")!
        #expect(await service.respond(to: lowercaseScheme).status == 200)
    }

    @Test func statusBeforeFirstFrame() async throws {
        let reply = await makeService().respond(to: request("/status"))
        #expect(reply.status == 200)
        #expect(reply.response?.header("Content-Type") == "application/json")
        let body = try #require(reply.jsonBody)
        #expect(body["live"] as? Bool == false)
        #expect(body["seq"] as? Int == 0)
        #expect(body["clients"] as? Int == 0)
        #expect(body["lan"] as? Bool == false)
    }

    @Test func statusReportsLatestFrame() async throws {
        let clock = ManualClock()
        let store = FrameStore(now: clock.function)
        let service = makeService(store: store, config: FrameConfig(lan: true))
        // 10 frames 200 ms apart: all inside the 2 s window, so 5 per second.
        for n in 1...10 {
            if n > 1 { clock.advance(.milliseconds(200)) }
            store.publish(FrameMeta(width: 1280, height: 590, orientation: .left)) { fakeJPEG(n) }
        }
        clock.advance(.milliseconds(180))
        let body = try #require(await service.respond(to: request("/status")).jsonBody)
        #expect(Set(body.keys) == ["live", "seq", "ageMs", "width", "height", "orientation", "fpsIn", "fpsOut", "clients", "lan"])
        #expect(body["live"] as? Bool == true)
        #expect(body["seq"] as? Int == 10)
        #expect(body["ageMs"] as? Int == 180)
        #expect(body["width"] as? Int == 1280)
        #expect(body["height"] as? Int == 590)
        #expect(body["orientation"] as? String == "left")
        #expect(body["fpsIn"] as? Double == 5.0)
        #expect(body["fpsOut"] as? Double == 0)
        #expect(body["lan"] as? Bool == true)

        store.setLive(false)
        let paused = try #require(await service.respond(to: request("/status")).jsonBody)
        #expect(paused["live"] as? Bool == false)
        #expect(paused["seq"] as? Int == 10)
    }

    @Test func frameBeforeFirstFrameGets503() async {
        #expect(await makeService().respond(to: request("/frame.jpg")).status == 503)
    }

    @Test func frameHasJPEGAndFrameHeaders() async throws {
        let clock = ManualClock()
        let store = FrameStore(now: clock.function)
        let service = makeService(store: store)
        publish(store, 1)
        publish(store, 2, width: 600, height: 1300, orientation: .right)
        clock.advance(.milliseconds(42))
        let reply = await service.respond(to: request("/frame.jpg"))
        guard case .frame(let response) = reply else {
            Issue.record("expected a frame reply, got \(reply)")
            return
        }
        #expect(response.status == 200)
        #expect(response.body == fakeJPEG(2))
        #expect(response.header("Content-Type") == "image/jpeg")
        #expect(response.header("X-Frame-Seq") == "2")
        #expect(response.header("X-Frame-Age-Ms") == "42")
        #expect(response.header("X-Frame-Width") == "600")
        #expect(response.header("X-Frame-Height") == "1300")
        #expect(response.header("X-Frame-Orientation") == "right")
        let head = String(decoding: response.head, as: UTF8.self)
        #expect(head.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(head.contains("Content-Length: \(fakeJPEG(2).count)\r\n"))
        #expect(head.contains("Connection: close\r\n"))
    }

    @Test func failingEncoderGets500() async {
        let store = FrameStore()
        store.publish(FrameMeta(width: 1, height: 1)) { throw CocoaError(.featureUnsupported) }
        #expect(await makeService(store: store).respond(to: request("/frame.jpg")).status == 500)
    }

    @Test func streamFPSDefaultsTo5AndAccepts1To30() async {
        let service = makeService()
        guard case .stream(5) = await service.respond(to: request("/stream")) else {
            Issue.record("default fps is 5")
            return
        }
        guard case .stream(1) = await service.respond(to: request("/stream?fps=1")),
              case .stream(30) = await service.respond(to: request("/stream?fps=30")) else {
            Issue.record("fps 1 and 30 are in range")
            return
        }
        for bad in ["0", "31", "2.5", "x", ""] {
            #expect(await service.respond(to: request("/stream?fps=\(bad)")).status == 400, "fps=\(bad)")
        }
    }
}

@Suite struct LongPollTests {
    @Test func timesOutWith204WhenNoNewerFrame() async {
        let store = FrameStore()
        let service = makeService(store: store)
        publish(store, 1)
        let start = ContinuousClock.now
        let reply = await service.respond(to: request("/frame.jpg?after=1&wait=80"))
        let elapsed = ContinuousClock.now - start
        #expect(reply.status == 204)
        #expect(reply.response?.body.isEmpty == true)
        #expect(elapsed >= .milliseconds(80))
        #expect(elapsed < .seconds(1))
        #expect(!String(decoding: reply.response!.head, as: UTF8.self).contains("Content-Length"))
    }

    @Test func answersAtOnceWhenANewerFrameAlreadyExists() async {
        let store = FrameStore()
        let service = makeService(store: store)
        publish(store, 1)
        publish(store, 2)
        let start = ContinuousClock.now
        let reply = await service.respond(to: request("/frame.jpg?after=1&wait=30000"))
        #expect(ContinuousClock.now - start < .milliseconds(500))
        #expect(reply.response?.header("X-Frame-Seq") == "2")
    }

    @Test func answersPromptlyWhenANewerFrameIsPublished() async {
        let store = FrameStore()
        let service = makeService(store: store)
        publish(store, 1)
        let start = ContinuousClock.now
        async let reply = service.respond(to: request("/frame.jpg?after=1&wait=10000"))
        #expect(await eventually { store.status().clients == 1 })
        publish(store, 2)
        let answer = await reply
        #expect(ContinuousClock.now - start < .seconds(2))
        #expect(answer.status == 200)
        #expect(answer.response?.header("X-Frame-Seq") == "2")
        #expect(answer.response?.body == fakeJPEG(2))
        #expect(store.status().clients == 0)
    }

    @Test func framesUpToAfterDoNotAnswer() async {
        let store = FrameStore()
        let service = makeService(store: store)
        publish(store, 1)
        async let reply = service.respond(to: request("/frame.jpg?after=3&wait=300"))
        #expect(await eventually { store.status().clients == 1 })
        publish(store, 2)
        publish(store, 3)
        #expect(await reply.status == 204)
    }

    @Test func waitsForTheFirstFrame() async {
        let store = FrameStore()
        let service = makeService(store: store)
        async let reply = service.respond(to: request("/frame.jpg?after=0&wait=5000"))
        #expect(await eventually { store.status().clients == 1 })
        publish(store, 1)
        #expect(await reply.response?.header("X-Frame-Seq") == "1")
    }

    @Test(arguments: ["after=x&wait=10", "after=-1&wait=10", "after=1&wait=30001", "after=1&wait=-1", "after=1&wait=1.5"])
    func badParametersGet400(query: String) async {
        let reply = await makeService().respond(to: request("/frame.jpg?\(query)"))
        #expect(reply.status == 400)
        #expect(reply.jsonBody?["error"] is String)
    }

    @Test func cancellationEndsTheWait() async {
        let store = FrameStore()
        publish(store, 1)
        let start = ContinuousClock.now
        let waiter = Task { await store.waitForFrame(after: 1, timeout: .seconds(30)) }
        try? await Task.sleep(for: .milliseconds(20))
        waiter.cancel()
        #expect(await waiter.value == false)
        #expect(ContinuousClock.now - start < .seconds(2))
    }
}

@Suite struct ConfigTests {
    private func post(_ service: FrameService, _ body: String) async -> Reply {
        await service.respond(to: request("POST", "/config", body: body))
    }

    @Test func partialUpdateReturnsFullConfigAndNotifiesOnce() async throws {
        let changes = Locked<[FrameConfig]>([])
        let service = makeService(onConfigChange: { config in changes.withLock { $0.append(config) } })
        let reply = await post(service, #"{"fpsCap": 12.5, "maxEdge": 2560}"#)
        #expect(reply.status == 200)
        let body = try #require(reply.jsonBody)
        #expect(Set(body.keys) == ["fpsCap", "maxEdge", "quality", "lan"])
        #expect(body["fpsCap"] as? Double == 12.5)
        #expect(body["maxEdge"] as? Int == 2560)
        #expect(body["quality"] as? Double == 0.7)
        #expect(body["lan"] as? Bool == false)
        #expect(changes.withLock { $0 } == [FrameConfig(fpsCap: 12.5, maxEdge: 2560)])
        #expect(service.config.current == FrameConfig(fpsCap: 12.5, maxEdge: 2560))

        #expect(await post(service, #"{"fpsCap": 12.5}"#).status == 200)
        #expect(changes.withLock { $0.count } == 1, "no callback when nothing changed")
    }

    @Test func rangeEdgesAreAccepted() async {
        let service = makeService()
        #expect(await post(service, #"{"fpsCap": 1, "maxEdge": 320, "quality": 0.1}"#).status == 200)
        #expect(await post(service, #"{"fpsCap": 30, "maxEdge": 2560, "quality": 1.0}"#).status == 200)
        #expect(await post(service, "{}").status == 200)
    }

    @Test(arguments: [
        #"{"fpsCap": 0.9}"#, #"{"fpsCap": 31}"#, #"{"fpsCap": "5"}"#, #"{"fpsCap": true}"#,
        #"{"maxEdge": 319}"#, #"{"maxEdge": 2561}"#, #"{"maxEdge": 1280.5}"#,
        #"{"quality": 0.09}"#, #"{"quality": 1.01}"#,
        #"{"lan": "yes"}"#, #"{"lan": 1}"#,
        #"{"fps": 5}"#, #"[1]"#, #"5"#, "not json", "",
    ])
    func invalidBodiesGet400AndChangeNothing(body: String) async throws {
        let changes = Counter()
        let service = makeService(onConfigChange: { _ in changes.increment() })
        let reply = await post(service, body)
        #expect(reply.status == 400)
        let error = try #require(reply.jsonBody?["error"] as? String)
        #expect(!error.isEmpty)
        #expect(service.config.current == FrameConfig())
        #expect(changes.value == 0)
    }

    @Test func outOfRangeErrorNamesTheField() async {
        let reply = await post(makeService(), #"{"quality": 2}"#)
        #expect((reply.jsonBody?["error"] as? String)?.contains("quality") == true)
    }

    @Test func lanChangeSwitchesTheListener() async {
        let switched = Locked<[Bool]>([])
        let service = makeService(switchLAN: { on in switched.withLock { $0.append(on) } })
        #expect(await post(service, #"{"lan": true}"#).jsonBody?["lan"] as? Bool == true)
        #expect(await post(service, #"{"lan": true}"#).status == 200)
        #expect(await post(service, #"{"lan": false}"#).jsonBody?["lan"] as? Bool == false)
        #expect(switched.withLock { $0 } == [true, false])
    }

    @Test func failedLANSwitchGets400AndKeepsConfig() async {
        let service = makeService(switchLAN: { _ in throw FrameServerError.noLANAddress })
        let reply = await post(service, #"{"lan": true, "fpsCap": 10}"#)
        #expect(reply.status == 400)
        #expect(service.config.current == FrameConfig())
    }
}

@Suite struct ClaimTests {
    @Test func firstClaimWinsAndLaterClaimsGet403() async throws {
        let clock = ManualClock()
        let service = makeService(auth: .claim, now: clock.function)
        #expect(await service.respond(to: request("/status?t=", token: nil)).status == 401, "no token before the claim")

        clock.advance(.seconds(9))
        let first = await service.respond(to: request("POST", "/claim", token: nil))
        #expect(first.status == 200)
        let token = try #require(first.jsonBody?["token"] as? String)
        #expect(token.count == 64)
        #expect(token.allSatisfy { $0.isHexDigit })

        #expect(await service.respond(to: request("/status", token: token)).status == 200)
        #expect(await service.respond(to: request("POST", "/claim", token: nil)).status == 403)
        #expect(await service.respond(to: request("POST", "/claim", token: token)).status == 403)
    }

    @Test func claimAfter10SecondsGets403() async {
        let clock = ManualClock()
        let service = makeService(auth: .claim, now: clock.function)
        clock.advance(.seconds(10))
        let reply = await service.respond(to: request("POST", "/claim", token: nil))
        #expect(reply.status == 403)
        #expect(reply.jsonBody?["error"] is String)
    }

    @Test func fixedTokenRejectsClaims() async {
        #expect(await makeService(auth: .token(testToken)).respond(to: request("POST", "/claim", token: nil)).status == 403)
    }

    @Test func claimedTokensDiffer() {
        let clock = ManualClock()
        let tokens = (0..<3).compactMap { _ in TokenAuthority(.claim, now: clock.function).claim() }
        #expect(Set(tokens).count == 3)
    }

    @Test func constantTimeEqualComparesWholeStrings() {
        #expect(TokenAuthority.constantTimeEqual("abc", "abc"))
        #expect(!TokenAuthority.constantTimeEqual("abc", "abd"))
        #expect(!TokenAuthority.constantTimeEqual("xbc", "abc"))
        #expect(!TokenAuthority.constantTimeEqual("abc", "abcd"))
        #expect(!TokenAuthority.constantTimeEqual("", "a"))
    }
}
