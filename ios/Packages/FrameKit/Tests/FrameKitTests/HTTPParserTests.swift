import Foundation
import Testing
@testable import FrameKit

@Suite struct HTTPParserTests {
    private func feed(_ chunks: [String]) -> HTTPRequestParser.Outcome {
        var parser = HTTPRequestParser()
        var outcome = HTTPRequestParser.Outcome.needMore
        for chunk in chunks {
            outcome = parser.feed(Data(chunk.utf8))
        }
        return outcome
    }

    private func status(_ raw: String) -> Int? {
        if case .failure(let status) = feed([raw]) { return status }
        return nil
    }

    /// A head of exactly `size` bytes, padded with an `X-Pad` header.
    private func head(size: Int) -> String {
        let start = "GET /status HTTP/1.1\r\nX-Pad: "
        let end = "\r\n\r\n"
        return start + String(repeating: "a", count: size - start.utf8.count - end.utf8.count) + end
    }

    @Test func parsesRequestFedOneByteAtATime() throws {
        let raw = "POST /config?t=a%2Bb+c&after=3&after=9 HTTP/1.1\r\nHost: x\r\nX-Two: 1\r\nx-two: 2\r\nContent-Length: 13\r\n\r\n{\"lan\": true}"
        var parser = HTTPRequestParser()
        var outcomes: [HTTPRequestParser.Outcome] = []
        for byte in Data(raw.utf8) {
            outcomes.append(parser.feed(Data([byte])))
        }
        for outcome in outcomes.dropLast() {
            guard case .needMore = outcome else {
                Issue.record("expected needMore before the last byte, got \(outcome)")
                return
            }
        }
        guard case .request(let request) = outcomes.last else {
            Issue.record("expected a request, got \(String(describing: outcomes.last))")
            return
        }
        #expect(request.method == "POST")
        #expect(request.path == "/config")
        #expect(request.query["t"] == "a+b c")
        #expect(request.query["after"] == "3")
        #expect(request.header("X-TWO") == "1, 2")
        #expect(String(decoding: request.body, as: UTF8.self) == "{\"lan\": true}")
    }

    @Test func waitsForTheWholeBody() {
        var parser = HTTPRequestParser()
        guard case .needMore = parser.feed(Data("POST /config HTTP/1.1\r\nContent-Length: 4\r\n\r\nab".utf8)) else {
            Issue.record("a partial body must not complete the request")
            return
        }
        guard case .request(let request) = parser.feed(Data("cdEXTRA".utf8)) else {
            Issue.record("expected a request")
            return
        }
        #expect(request.body == Data("abcd".utf8))
    }

    @Test func headUpTo8KBIsAccepted() {
        guard case .request = feed([head(size: 8192)]) else {
            Issue.record("an 8192-byte head is within the limit")
            return
        }
    }

    @Test func headOver8KBGets431() {
        #expect(status(head(size: 8193)) == 431)
    }

    @Test func endlessHeadGets431WithoutWaitingForTheEnd() {
        let chunk = "GET / HTTP/1.1\r\n" + String(repeating: "X-A: b\r\n", count: 1100)
        #expect(status(chunk) == 431)
    }

    @Test func bodyUpTo4KBIsAccepted() {
        let body = String(repeating: "x", count: 4096)
        guard case .request(let request) = feed(["POST /config HTTP/1.1\r\nContent-Length: 4096\r\n\r\n" + body]) else {
            Issue.record("a 4096-byte body is within the limit")
            return
        }
        #expect(request.body.count == 4096)
    }

    @Test func bodyOver4KBGets413BeforeTheBodyArrives() {
        #expect(status("POST /config HTTP/1.1\r\nContent-Length: 4097\r\n\r\n") == 413)
        #expect(status("POST /config HTTP/1.1\r\nContent-Length: 99999999999999999999999\r\n\r\n") == 413)
    }

    @Test(arguments: [
        "GET /status\r\n\r\n",
        "GET  /status HTTP/1.1\r\n\r\n",
        "GET status HTTP/1.1\r\n\r\n",
        "G(T /status HTTP/1.1\r\n\r\n",
        "GET /status HTTP/1.1\r\nNoColon\r\n\r\n",
        "GET /status HTTP/1.1\r\nBad Name: x\r\n\r\n",
        "GET /status HTTP/1.1\r\nA: b\r\n folded\r\n\r\n",
        "GET /status HTTP/1.1\r\nContent-Length: 1x\r\n\r\n",
        "GET /status HTTP/1.1\r\nContent-Length: -1\r\n\r\n",
        "GET /status HTTP/1.1\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\n",
        "GET /status?t=%zz HTTP/1.1\r\n\r\n",
        "GET /status FTP/1.1\r\n\r\n",
    ])
    func malformedRequestsGet400(raw: String) {
        #expect(status(raw) == 400)
    }

    @Test func unsupportedVersionGets505() {
        #expect(status("GET /status HTTP/2.0\r\n\r\n") == 505)
    }

    @Test func transferEncodingGets501() {
        #expect(status("POST /config HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n") == 501)
    }
}
