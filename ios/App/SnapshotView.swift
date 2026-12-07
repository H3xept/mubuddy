import FrameKit
import SwiftUI

/// One frame from `/frame.jpg`. The share sheet gets the JPEG bytes as the server sent them.
private struct Snapshot: Transferable {
    let jpeg: Data
    let image: UIImage

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .jpeg) { $0.jpeg }
    }
}

struct SnapshotView: View {
    @Environment(CaptureModel.self) private var capture
    @State private var snapshot: Snapshot?
    @State private var failure: String?

    var body: some View {
        Form {
            Section {
                Button("Take snapshot") {
                    Task { await take() }
                }
                .disabled(!capture.isRunning)
                if let failure {
                    Text(failure).foregroundStyle(.red)
                }
            } footer: {
                Text(capture.isRunning
                    ? "Fetches the latest frame. While HIDPhone is in front, that frame shows HIDPhone."
                    : "Start the broadcast on the Home tab first.")
            }
            if let snapshot {
                Section {
                    Image(uiImage: snapshot.image).resizable().scaledToFit()
                    ShareLink("Share or save to Photos", item: snapshot, preview: SharePreview("Snapshot", image: Image(uiImage: snapshot.image)))
                }
            }
        }
    }

    private func take() async {
        do {
            let jpeg = try await capture.client.frame()
            guard let image = UIImage(data: jpeg) else {
                failure = "The frame server sent \(jpeg.count) bytes that are not an image."
                return
            }
            snapshot = Snapshot(jpeg: jpeg, image: image)
            failure = nil
        } catch let error as FrameAPIError {
            failure = "The frame server answered \(error.status): \(error.message)"
        } catch {
            failure = "No broadcast runs."
        }
    }
}
