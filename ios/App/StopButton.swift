import SwiftUI

/// Ends the agent run, so that no further action reaches the phone. Then fails every queued board command and the one
/// in flight with `cancelled`, and makes the board release every button and key once its current gesture ends.
struct StopButton: View {
    @Environment(RunModel.self) private var run
    /// Runs at the press, before the abort.
    var onPress: () -> Void = {}

    var body: some View {
        Button("Stop", systemImage: "stop.fill", role: .destructive) {
            onPress()
            run.stop()
        }
    }
}
