import SwiftUI

@main
struct BoardProbeApp: App {
    @State private var probe: Probe

    init() {
        ProbeLog.add("launch")
        _probe = State(initialValue: Probe())
    }

    var body: some Scene {
        WindowGroup {
            VStack(alignment: .leading, spacing: 8) {
                Text(probe.state).font(.headline)
                Text(probe.status).font(.caption.monospaced())
                HStack {
                    Button("Run checks") { Task { await probe.runChecks() } }
                    Button("Tap centre") { Task { await probe.tapCentre() } }
                    Button("Abort", role: .destructive) { Task { await probe.abort() } }
                }
                .buttonStyle(.bordered)
                .disabled(probe.busy)
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(Array(ProbeLog.shared.lines.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption2.monospaced())
                        }
                    }
                }
            }
            .padding()
        }
    }
}
