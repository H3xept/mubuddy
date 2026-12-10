import Foundation

/// Sends HTTP requests. `URLSessionTransport` is the real one; tests inject a fake.
public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    public let session: URLSession
    /// Gets one `http` event per attempt. Without it a request goes out as it would without the transport.
    public let trace: StepTrace?

    public init(session: URLSession = .shared, trace: StepTrace? = nil) {
        self.session = session
        self.trace = trace
    }

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard let trace else { return try await session.data(for: request) }
        return try await session.data(for: request, delegate: MetricsDelegate(trace: trace))
    }
}

/// Adds the metrics of one task to the trace. URLSession calls it once per task, also for a task that failed or was
/// cancelled, and sometimes only after `data(for:delegate:)` returned; so the event comes from here and not from the
/// caller.
private final class MetricsDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    private let trace: StepTrace

    init(trace: StepTrace) {
        self.trace = trace
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        trace.add(Self.event(metrics, url: task.originalRequest?.url))
    }

    /// An `http` event from the last transaction that went to the network, which is the one that got the response
    /// after any redirect. A task also reports a look into the local cache as a transaction, with no protocol, no
    /// bytes and a status that means nothing. The labels carry the host and the path of `url`, never its query or
    /// a header: either can hold a key.
    static func event(_ metrics: URLSessionTaskMetrics, url: URL?) -> TraceEvent {
        var event = TraceEvent(name: "http", seconds: metrics.taskInterval.duration)
        let transaction = metrics.transactionMetrics.last { $0.resourceFetchType == .networkLoad }
        if let url = transaction?.request.url ?? url {
            event.labels["host"] = url.host()
            event.labels["path"] = url.path()
        }
        guard let transaction else { return event }
        event.labels["protocol"] = transaction.networkProtocolName
        event.labels["connection"] = transaction.isReusedConnection ? "reused" : "new"
        if let response = transaction.response as? HTTPURLResponse {
            event.labels["status"] = String(response.statusCode)
        }
        // The body before its encoding: over HTTP/3 the count of the body bytes sent is 0. On HTTP/2 `upload_s` ends
        // when the body is in the socket buffer, so the upload shows in `wait_s`; read both with `protocol`.
        event.numbers["sent_bytes"] = Double(
            transaction.countOfRequestHeaderBytesSent + transaction.countOfRequestBodyBytesBeforeEncoding)
        event.numbers["received_bytes"] = Double(
            transaction.countOfResponseHeaderBytesReceived + transaction.countOfResponseBodyBytesReceived)
        // A connection to an IP address looks up no name, so its setup starts at `connectStart`.
        event.numbers["connect_s"] = transaction.isReusedConnection
            ? 0 : seconds(transaction.domainLookupStartDate ?? transaction.connectStartDate, transaction.connectEndDate)
        event.numbers["upload_s"] = seconds(transaction.requestStartDate, transaction.requestEndDate)
        event.numbers["wait_s"] = seconds(transaction.requestEndDate, transaction.responseStartDate)
        event.numbers["download_s"] = seconds(transaction.responseStartDate, transaction.responseEndDate)
        return event
    }

    private static func seconds(_ start: Date?, _ end: Date?) -> Double? {
        guard let start, let end else { return nil }
        return end.timeIntervalSince(start)
    }
}

/// The errors of `ModelClient` and `JevClient`.
public enum ModelClientError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The server answered with a non-2xx status. `message` is the API error message,
    /// or the start of the body when it has none.
    case http(status: Int, message: String)
    /// One attempt of the request took longer than the client's timeout, and so did each retry.
    case timeout
    /// The request did not complete, e.g. no connection or a TLS failure.
    case network(String)
    /// A 2xx response without the answer the client asked for.
    case malformedResponse(String)

    public var description: String {
        switch self {
        case let .http(status, message): "Model server error \(status): \(message)"
        case .timeout: "The model server did not answer in time."
        case let .network(message): "Cannot reach the model server: \(message)"
        case let .malformedResponse(message): "Unexpected model server response: \(message)"
        }
    }
}

extension HTTPTransport {
    /// Sends `request` and returns the body of its 2xx response.
    ///
    /// Each attempt has `request.timeoutInterval` in total, and past it fails with `.timeout`. URLSession's own
    /// timeout limits only the time between two bytes: a server that kept streaming held one request for 227 s.
    /// A transient failure (a timeout, a lost connection, HTTP 429, 502, 503 or 529) is sent again after each of
    /// `retryDelays`, so at most twice by default. A cancelled task gets no retry: its sleep throws.
    /// Throws `ModelClientError`, or `CancellationError` when the task is cancelled.
    func send(_ request: URLRequest, retryDelays: [Duration] = [.seconds(1), .seconds(2)]) async throws -> Data {
        var delays = retryDelays[...]
        while true {
            do {
                return try await sendOnce(request)
            } catch let failure as Failure {
                guard failure.transient, let delay = delays.popFirst() else { throw failure.error }
                try await Task.sleep(for: delay)
            }
        }
    }

    private func sendOnce(_ request: URLRequest) async throws -> Data {
        try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask { try await receive(request) }
            group.addTask {
                try await Task.sleep(for: .seconds(request.timeoutInterval))
                throw Failure(.timeout, transient: true)
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    private func receive(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await self.data(for: request)
        } catch {
            // A cancelled task makes URLSession throw `URLError(.cancelled)`. The same error without a cancelled
            // task is a request that URLSession gave up on itself, and the user needs its text.
            if Task.isCancelled { throw CancellationError() }
            guard let error = error as? URLError else { throw Failure(.network(String(describing: error))) }
            switch error.code {
            case .timedOut: throw Failure(.timeout, transient: true)
            case .networkConnectionLost: throw Failure(.network(error.localizedDescription), transient: true)
            default: throw Failure(.network(error.localizedDescription))
            }
        }
        guard let http = response as? HTTPURLResponse else {
            throw Failure(.malformedResponse("not an HTTP response"))
        }
        guard (200...299).contains(http.statusCode) else {
            throw Failure(
                .http(status: http.statusCode, message: errorMessage(in: data, hiding: credentials(of: request))),
                transient: [429, 502, 503, 529].contains(http.statusCode))
        }
        return data
    }
}

/// The key values that `request` carries: the `Authorization` value without `Bearer `, and `x-api-key`.
private func credentials(of request: URLRequest) -> [String] {
    let authorization = request.value(forHTTPHeaderField: "Authorization").map { value in
        value.hasPrefix("Bearer ") ? String(value.dropFirst("Bearer ".count)) : value
    }
    return [authorization, request.value(forHTTPHeaderField: "x-api-key")].compactMap { $0 }.filter { !$0.isEmpty }
}

/// `errorMessage(in:)` with each of `secrets` replaced by `<key>`: a provider can echo the key that it refused, and
/// the message reaches the run log and the screen (AGENTS.md rule 16). The body is cleaned before the cut to 300
/// characters, which could split a key, and the message again after JSON decoding, which could unescape one.
private func errorMessage(in data: Data, hiding secrets: [String]) -> String {
    guard !secrets.isEmpty else { return errorMessage(in: data) }
    func hide(_ text: String) -> String {
        secrets.reduce(text) { $0.replacingOccurrences(of: $1, with: "<key>") }
    }
    return hide(errorMessage(in: Data(hide(String(decoding: data, as: UTF8.self)).utf8)))
}

/// One failed attempt of `send`, and whether a later attempt can succeed.
private struct Failure: Error {
    let error: ModelClientError
    let transient: Bool

    init(_ error: ModelClientError, transient: Bool = false) {
        self.error = error
        self.transient = transient
    }
}

/// The message of a JSON error body: a string `error`, `message` or `detail`, or the `message` of an `error` or
/// `detail` object (OpenAI, proxies, TypeSafe). Else the body text, cut to 300 characters.
func errorMessage(in data: Data) -> String {
    if let body = try? JSONDecoder().decode([String: JSONValue].self, from: data) {
        for key in ["error", "message", "detail"] {
            switch body[key] {
            case let .string(message)?: return message
            case let .object(object)?: if case let .string(message)? = object["message"] { return message }
            default: break
            }
        }
    }
    let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { return "empty body" }
    return text.count > 300 ? String(text.prefix(300)) + "..." : text
}
