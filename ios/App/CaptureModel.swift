import FrameKit
import Observation

/// What the app knows about the broadcast, and the one place that talks to the frame server.
@MainActor @Observable
final class CaptureModel {
    enum Phase: Equatable {
        /// No server answers on 127.0.0.1: no broadcast runs.
        case stopped
        case running(FrameStatus)
        /// A broadcast runs, but another client holds its token or its claim window is over.
        case unclaimed
    }

    private(set) var phase = Phase.stopped
    /// Why the server rejected the last config, for example `lan: no Wi-Fi address`.
    private(set) var configError: String?
    /// The settings the app wants. The server starts each broadcast with its defaults, so the app sends these after it connects.
    var config = FrameConfig() {
        didSet { if config != oldValue { Task { await sendConfig() } } }
    }

    private(set) var client = FrameClient()
    private var configSent = false
    private var refreshing = false

    init() {
        BroadcastSignal.started.observe { [weak self] in
            self?.configSent = false
            Task { await self?.refresh() }
        }
        BroadcastSignal.finished.observe { [weak self] in
            self?.phase = .stopped
        }
    }

    /// Reads `/status` once a second until the task is cancelled.
    func poll() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    func refresh() async {
        // One at a time: two refreshes at once would send two claims, and the second claim always fails.
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            phase = .running(try await connectedStatus())
            if !configSent { await sendConfig() }
        } catch is FrameAPIError {
            phase = .unclaimed
        } catch {
            phase = .stopped
            configSent = false
        }
    }

    /// `/status`, after a claim when the server does not know this app's token.
    private func connectedStatus() async throws -> FrameStatus {
        do {
            return try await client.status()
        } catch let error as FrameAPIError where error.status == 401 {
            client.token = try await client.claim()
            configSent = false
            return try await client.status()
        }
    }

    private func sendConfig() async {
        do {
            config = try await client.configure(config)
            configSent = true
            configError = nil
        } catch let error as FrameAPIError {
            configError = error.message
            configSent = true
            config.lan = false
        } catch {
            // No server: `refresh` sends the config when the next broadcast starts.
        }
    }
}
