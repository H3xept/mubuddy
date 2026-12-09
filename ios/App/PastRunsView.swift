import AgentKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// One run log or all of them, as the zip of `RunExport`. The share sheet builds the zip only when the user picks a
/// destination.
private struct RunArchive: Transferable {
    /// One run directory; nil for every run.
    let run: URL?

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .zip) { archive in
            let zip = try await Task.detached(priority: .userInitiated) {
                if let run = archive.run { return try RunExport.archive(run: run) }
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyyMMdd-HHmmss"
                return try RunExport.archive(runs: RunModel.runsDirectory, as: "HIDPhone-runs-\(formatter.string(from: .now))")
            }.value
            return SentTransferredFile(zip)
        }
    }
}

/// The run logs on the phone, newest first. A run opens as its report; Export sends one run or all of them as a zip
/// with the reports, the step logs and the screenshots, to study each step on the Mac.
struct PastRunsView: View {
    @Environment(\.dismiss) private var dismiss
    /// Nil until the logs are read.
    @State private var logs: [RunLog]?

    var body: some View {
        NavigationStack {
            Group {
                if let logs, logs.isEmpty {
                    ContentUnavailableView(
                        "No runs yet", systemImage: "clock",
                        description: Text("Each run of the agent is logged here, with the screenshot of each step."))
                } else if let logs {
                    List(logs, id: \.name) { log in
                        NavigationLink {
                            RunReportView(log: log)
                        } label: {
                            PastRunRow(log: log)
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Past Runs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                if let logs, !logs.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: RunArchive(run: nil), preview: SharePreview("\(logs.count) agent runs")) {
                            Label("Export All", systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("runs.exportAll")
                    }
                }
            }
        }
        .task {
            logs = await Task.detached(priority: .userInitiated) { RunLog.all(in: RunModel.runsDirectory) }.value
        }
    }
}

/// The goal, how the run ended, when it started, and its steps.
private struct PastRunRow: View {
    let log: RunLog

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(log.goal.isEmpty ? log.name : log.goal).lineLimit(2)
                Group {
                    if let started = log.started {
                        Text("\(started, format: .dateTime.day().month().hour().minute()) · \(steps)")
                    } else {
                        Text(steps)
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
    }

    private var steps: String {
        log.steps.count == 1 ? "1 step" : "\(log.steps.count) steps"
    }

    private var symbol: String {
        guard let end = log.end else { return "clock" }
        if end.isDone { return "checkmark.circle.fill" }
        return end.reason == StopReason.cancelled.code ? "stop.circle.fill" : "exclamationmark.triangle.fill"
    }

    private var color: Color {
        guard let end = log.end else { return .secondary }
        if end.isDone { return .green }
        return end.reason == StopReason.cancelled.code ? .secondary : .orange
    }
}

/// The report of one run, written afresh from its log when it opens, so that it shows a run that is still going as
/// far as it got.
private struct RunReportView: View {
    let log: RunLog
    @State private var report: URL?
    @State private var failure: String?

    var body: some View {
        Group {
            if let report {
                ReportWebView(file: report, directory: log.directory)
            } else if let failure {
                ContentUnavailableView("No report", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else {
                ProgressView()
            }
        }
        .navigationTitle(log.goal.isEmpty ? log.name : log.goal)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: RunArchive(run: log.directory), preview: SharePreview(log.goal.isEmpty ? log.name : log.goal)) {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("runs.export")
            }
        }
        .task {
            let directory = log.directory
            do {
                report = try await Task.detached(priority: .userInitiated) {
                    try RunReport.write(RunLog(directory: directory))
                }.value
            } catch {
                failure = "\(error)"
            }
        }
    }
}

/// The report page, which loads the screenshots from the run directory beside it.
private struct ReportWebView: UIViewRepresentable {
    let file: URL
    let directory: URL

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.loadFileURL(file, allowingReadAccessTo: directory)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}
