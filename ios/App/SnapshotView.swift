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

/// The Snapshot tool of the Status tab: it takes one frame when it opens, and shares it or takes another.
struct SnapshotView: View {
    @Environment(CaptureModel.self) private var capture
    @State private var snapshot: Snapshot?
    @State private var failure: String?

    var body: some View {
        Group {
            if let snapshot {
                ScrollView {
                    VStack(spacing: 12) {
                        Image(uiImage: snapshot.image).resizable().scaledToFit()
                            .clipShape(.rect(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator) }
                        Text("While HIDPhone is in front, the frame shows HIDPhone.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                }
            } else if let failure {
                ContentUnavailableView {
                    Label("No snapshot", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(failure)
                } actions: {
                    Button("Try Again") { Task { await take() } }
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Snapshot")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Take Another", systemImage: "arrow.clockwise") { Task { await take() } }
                if let snapshot {
                    ShareLink(item: snapshot, preview: SharePreview("Snapshot", image: Image(uiImage: snapshot.image)))
                }
            }
        }
        .task { await take() }
    }

    private func take() async {
        do {
            let jpeg = try await capture.client.frame()
            guard let image = UIImage(data: jpeg) else {
                fail("The frame server sent \(jpeg.count) bytes that are not an image.")
                return
            }
            snapshot = Snapshot(jpeg: jpeg, image: image)
            failure = nil
        } catch let error as FrameAPIError {
            fail("The frame server answered \(error.status): \(error.message)")
        } catch {
            fail("No broadcast runs. Start it on the Status tab.")
        }
    }

    private func fail(_ reason: String) {
        snapshot = nil
        failure = reason
    }
}
