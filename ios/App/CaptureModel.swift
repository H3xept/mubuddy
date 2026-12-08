import FrameKit
import Foundation
import Observation

/// What the app knows about the broadcast. It owns the client that every screen uses to reach the frame server.
@MainActor @Observable
final class CaptureModel {
    enum Phase: Equatable {
        /// No server answers on 127.0.0.1: no broadcast runs.
        case stopped
        case running(FrameStatus)
        /// A broadcast runs, but the server rejects this app's requests, with the reason.
        case failed(String)
    }

    private(set) var phase = Phase.stopped
    /// Why the server rejected the last config, for example `lan: no Wi-Fi or hotspot address`.
    private(set) var configError: String?
    /// The settings the app wants, kept across launches. The server starts each broadcast with its defaults,
    /// so the app sends these after it connects: also when it relaunches while a broadcast runs.
    var config = CaptureModel.savedConfig() {
        didSet {
            guard config != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(config), forKey: Self.configKey)
            Task { await sendConfig() }
        }
    }

    /// Carries the token that the extension also reads from the keychain.
    let client: FrameClient
    /// Why the keychain did not give the token; the server then answers `401`.
    private let tokenError: String?
    private var configSent = false

    private static let configKey = "frameConfig"

    init() {
        do {
            client = FrameClient(token: try Self.token())
            tokenError = nil
        } catch {
            client = FrameClient()
            tokenError = "\(error)"
        }
        BroadcastSignal.started.observe { [weak self] in
            self?.configSent = false
            Task { await self?.refresh() }
        }
        BroadcastSignal.finished.observe { [weak self] in
            self?.phase = .stopped
        }
    }

    var isRunning: Bool {
        if case .running = phase { true } else { false }
    }

    /// Reads `/status` once a second until the task is cancelled.
    func poll() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    func refresh() async {
        do {
            phase = .running(try await client.status())
            if !configSent { await sendConfig() }
        } catch let error as FrameAPIError {
            phase = .failed(tokenError ?? "The frame server answered \(error.status): \(error.message)")
        } catch {
            phase = .stopped
            configSent = false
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

    private static func savedConfig() -> FrameConfig {
        UserDefaults.standard.data(forKey: configKey).flatMap { try? JSONDecoder().decode(FrameConfig.self, from: $0) } ?? FrameConfig()
    }

    /// The token the extension also reads from the keychain. The simulator rig's frame server takes a fixed one.
    private static func token() throws -> String {
        #if targetEnvironment(simulator)
        SimulatorRig.token
        #else
        try SharedToken.loadOrCreate()
        #endif
    }
}
