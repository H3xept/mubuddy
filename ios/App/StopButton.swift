import SwiftUI

/// Fails every queued board command and the one in flight with `cancelled`, and makes the board release every
/// button and key once its current gesture ends.
struct StopButton: View {
    @Environment(BoardModel.self) private var board
    /// Runs at the press, before the abort.
    var onPress: () -> Void = {}

    var body: some View {
        Button("Stop", systemImage: "stop.fill", role: .destructive) {
            onPress()
            Task { await board.session.abort() }
        }
    }
}
