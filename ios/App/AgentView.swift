import AgentKit
import SwiftUI

/// The Agent tab: what is missing, the steps of the current or last run, its end, and at the bottom the goal with Run
/// or Stop. The end-to-end checks drive it through the `agent.*` accessibility identifiers.
struct AgentView: View {
    @Environment(RunModel.self) private var run
    @Environment(CaptureModel.self) private var capture
    @Environment(BoardModel.self) private var board
    @Environment(AgentSettings.self) private var settings
    @State private var answer = ""
    @State private var opened: RunModel.Step?
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    if !missing.isEmpty {
                        Section("Before you run") {
                            ForEach(missing) { MissingRow(item: $0) }
                        }
                    }
                    if !run.steps.isEmpty || isDeciding {
                        Section {
                            ForEach(run.steps) { step in
                                StepRow(step: step) { opened = step }.id(Self.rowID(step))
                            }
                            if case let .deciding(_, screen) = run.phase {
                                DecidingRow(screen: screen).id("deciding")
                            }
                        }
                    }
                    if case let .asking(question) = run.phase {
                        questionCard(question).id("question")
                    }
                    if case let .ended(end) = run.phase {
                        EndCard(end: end).id("end")
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: tail) {
                    withAnimation { proxy.scrollTo(tail, anchor: .bottom) }
                }
            }
            .overlay {
                if run.phase == .idle && missing.isEmpty {
                    ContentUnavailableView(
                        "What should the phone do?", systemImage: "sparkles",
                        description: Text("Type a goal below. The agent looks at the screen, then taps and types until it is done."))
                }
            }
            .bottomBar { composer }
            .navigationTitle("Agent")
        }
        .sheet(item: $opened) { StepDetail(step: $0) }
    }

    private var composer: some View {
        @Bindable var run = run
        return VStack(alignment: .leading, spacing: 8) {
            Text(status)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityIdentifier("agent.status")
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Open Settings › About", text: $run.goal, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($typing)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(.fill.tertiary, in: .rect(cornerRadius: 22))
                    .disabled(run.isActive)
                    .accessibilityIdentifier("agent.goal")
                Group {
                    if run.isActive {
                        StopButton()
                            .disabled(run.phase == .stopping)
                            .accessibilityIdentifier("agent.stop")
                    } else {
                        Button("Run", systemImage: "play.fill") {
                            typing = false
                            answer = ""
                            run.start()
                        }
                        .disabled(!canRun)
                        .accessibilityIdentifier("agent.run")
                    }
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }

    private func questionCard(_ question: String) -> some View {
        Section {
            Label {
                Text(question).font(.body.weight(.medium))
            } icon: {
                Image(systemName: "questionmark.bubble.fill").foregroundStyle(.blue)
            }
            HStack {
                TextField("Your answer", text: $answer)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .accessibilityIdentifier("agent.answer")
                Button("Send", action: send)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .disabled(answer.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("agent.send")
            }
        } header: {
            Text("The agent asks")
        } footer: {
            Text("Without an answer within \(Int(RunModel.answerLimit.components.seconds / 60)) minutes, the run ends.")
        }
    }

    private func send() {
        let text = answer.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        answer = ""
        run.reply(text)
    }

    private var isDeciding: Bool {
        if case .deciding = run.phase { true } else { false }
    }

    private var canRun: Bool {
        missing.isEmpty && !run.goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// One line; its first word is the one the end-to-end checks wait for: Ready, Step, Question, Done or Stopped.
    private var status: String {
        switch run.phase {
        case .idle:
            missing.isEmpty ? "Ready" : "Not ready · set up what is listed above"
        case let .looking(step), let .deciding(step, _):
            "Step \(step)"
        case .asking:
            "Question · waiting for your answer"
        case .stopping:
            "Stopping…"
        case let .ended(end):
            "\(end.isDone ? "Done" : "Stopped") · \(run.steps.count == 1 ? "1 step" : "\(run.steps.count) steps") in \(Duration.seconds(run.ended.timeIntervalSince(run.started)).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated)))"
        }
    }

    /// The newest element of the list, scrolled into view whenever it changes.
    private var tail: String {
        switch run.phase {
        case .deciding: "deciding"
        case .asking: "question"
        case .ended: "end"
        case .idle, .looking, .stopping: run.steps.last.map(Self.rowID) ?? ""
        }
    }

    private static func rowID(_ step: RunModel.Step) -> String {
        "step \(step.id)"
    }

    private var missing: [MissingItem] {
        var items: [MissingItem] = []
        switch capture.phase {
        case .stopped:
            items.append(MissingItem(id: "frames", title: Hint.noFrames, detail: Hint.startFrames, startsBroadcast: hasBroadcast))
        case .failed:
            // The server's own answer is on the Home tab; here the user needs only the remedy.
            items.append(MissingItem(
                id: "frames", title: "No access to the frames", detail: "Stop the broadcast, then start it again. The Home tab shows why.",
                startsBroadcast: hasBroadcast))
        case .running:
            break
        }
        if !board.link.isReady {
            items.append(MissingItem(id: "board", title: Hint.noBoard, detail: Hint.connectBoard))
        } else if board.status?.hidReady == false {
            items.append(MissingItem(
                id: "board", title: "Board not ready",
                detail: "Turn on AssistiveTouch in Settings › Accessibility › Touch."))
        }
        for role in settings.models.missing(for: settings.method) {
            items.append(MissingItem(id: role.rawValue, title: "\(role.title) not set up", detail: role.summary, role: role))
        }
        return items
    }
}

private extension View {
    /// Pins `bar` to the bottom edge, over the scrolling list. From iOS 26 the list fades under it as under the system's
    /// own bars; before that, the bar has a material, so that a row never shows through the goal field.
    @ViewBuilder
    func bottomBar(@ViewBuilder _ bar: () -> some View) -> some View {
        if #available(iOS 26, *) {
            safeAreaBar(edge: .bottom, content: bar)
        } else {
            safeAreaInset(edge: .bottom) { bar().background(.bar) }
        }
    }
}

private extension RunEnd {
    var isDone: Bool {
        if case .done = self { true } else { false }
    }
}

/// Something the agent needs before it can run. An item with a role opens that model's settings; the missing broadcast
/// holds the button that starts it.
private struct MissingItem: Identifiable {
    let id: String
    let title: String
    let detail: String
    var startsBroadcast = false
    var role: ModelRole?
}

#if targetEnvironment(simulator)
/// The simulator rig sends the frames (docs/simulator.md); there is no broadcast to start.
private let hasBroadcast = false
#else
private let hasBroadcast = true
#endif

private struct MissingRow: View {
    let item: MissingItem
    @Environment(AgentSettings.self) private var settings

    var body: some View {
        if let role = item.role {
            NavigationLink {
                EndpointEditor(role: role, baseURL: settings.models[role].baseURL)
            } label: {
                label
            }
        } else if item.startsBroadcast {
            HStack {
                label
                Spacer()
                BroadcastPicker().frame(width: 44, height: 44)
            }
        } else {
            label
        }
    }

    private var label: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                Text(item.detail).font(.footnote).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
        }
    }
}

/// The width of a row's thumbnail; the height follows the screenshot.
private let thumbnailWidth: CGFloat = 40

private struct StepRow: View {
    let step: RunModel.Step
    let open: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: open) {
                StepScreen(image: step.thumbnail, marks: step.record.marks)
                    .frame(width: thumbnailWidth)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Screenshot of step \(step.id)")
            StepText(record: step.record)
        }
        .padding(.vertical, 2)
    }
}

/// The title, the reason in a secondary style, and the result when it is not plain `ok`.
private struct StepText: View {
    let record: StepRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(record.title).font(.subheadline.weight(.semibold)).lineLimit(2)
            if let detail = record.detail {
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            if let note = record.note {
                Text(note.text).font(.footnote).foregroundStyle(note.isAnswer ? Color.secondary : .orange)
            }
        }
    }
}

/// The step whose screenshot the model is deciding on.
private struct DecidingRow: View {
    let screen: UIImage

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(uiImage: screen).resizable().scaledToFit()
                .frame(width: thumbnailWidth)
                .clipShape(.rect(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.35))
                    ProgressView().tint(.white)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text("Choosing the next action…").font(.subheadline.weight(.semibold))
                Text("The model looks at this screen.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct EndCard: View {
    let end: RunEnd

    var body: some View {
        Section {
            switch end {
            case let .done(summary):
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Done").font(.headline)
                        Text(summary)
                    }
                    .foregroundStyle(.green)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                .listRowBackground(Color.green.opacity(0.12))
            case let .stopped(reason):
                Label {
                    Text(reason.text)
                } icon: {
                    Image(systemName: reason == .cancelled ? "stop.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(reason == .cancelled ? Color.secondary : .orange)
                }
            }
        }
    }
}

/// A screenshot with the tap point and the Jev box drawn on it.
private struct StepScreen: View {
    let image: UIImage
    let marks: Marks
    /// 1 for a thumbnail.
    var scale: CGFloat = 1

    var body: some View {
        Image(uiImage: image).resizable().scaledToFit()
            .overlay {
                Canvas { context, size in
                    func point(_ unit: CGPoint) -> CGPoint {
                        CGPoint(x: unit.x * size.width, y: unit.y * size.height)
                    }
                    let line = 1.5 * scale
                    if let box = marks.box {
                        let rect = CGRect(
                            x: box.minX * size.width, y: box.minY * size.height,
                            width: box.width * size.width, height: box.height * size.height)
                        context.stroke(Path(roundedRect: rect, cornerRadius: line), with: .color(.blue), lineWidth: line)
                    }
                    guard let end = marks.end.map(point) else { return }
                    if let start = marks.start.map(point) {
                        var path = Path()
                        path.move(to: start)
                        path.addLine(to: end)
                        context.stroke(path, with: .color(.red), style: StrokeStyle(lineWidth: line * 1.5, lineCap: .round))
                    }
                    let radius = 3.5 * scale
                    let dot = Path(ellipseIn: CGRect(x: end.x - radius, y: end.y - radius, width: 2 * radius, height: 2 * radius))
                    context.fill(dot, with: .color(.red))
                    context.stroke(dot, with: .color(.white), lineWidth: line * 0.8)
                }
            }
            .clipShape(.rect(cornerRadius: 6 * scale))
            .overlay { RoundedRectangle(cornerRadius: 6 * scale).strokeBorder(.separator) }
    }
}

/// One step, large: the full screenshot with its marks, what the step did, and how the run's method spent its time.
private struct StepDetail: View {
    let step: RunModel.Step
    @Environment(RunModel.self) private var run
    @Environment(\.dismiss) private var dismiss
    /// The full screenshot, decoded once off the main thread; the thumbnail stands in until then.
    @State private var screen: UIImage?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    StepScreen(image: screen ?? step.thumbnail, marks: step.record.marks, scale: 2.5)
                        .frame(maxWidth: .infinity, maxHeight: 600)
                    StepText(record: step.record)
                    Text("\(run.method.title) · decided in \(step.record.decideSeconds, format: .number.precision(.fractionLength(1))) s · acted in \(step.record.actSeconds, format: .number.precision(.fractionLength(1))) s")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
            .task {
                let jpeg = step.record.screen.jpeg
                screen = await Task.detached(priority: .userInitiated) { UIImage(data: jpeg)?.preparingForDisplay() }.value
            }
            .navigationTitle("Step \(step.id)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}

/// The marks of a step, as fractions of the screenshot: the Jev box, and the touch, which ends at `end` and for a
/// drag starts at `start`.
private struct Marks {
    var box: CGRect?
    var start: CGPoint?
    var end: CGPoint?
}

private extension StepRecord {
    var title: String {
        switch decision {
        case let .act(decision): decision.title
        case .skip: "No action"
        }
    }

    /// The reason of an action; the cause of a skip.
    var detail: String? {
        switch decision {
        case let .act(decision): decision.reason.map(Self.sentence)
        case .skip: Self.sentence(result)
        }
    }

    /// The result, when the user needs to see it: not for a skip, which `detail` explains, nor for `ok`, nor for `done`
    /// and `give_up`, whose text the end of the run shows.
    var note: (text: String, isAnswer: Bool)? {
        guard case let .act(decision) = decision, result != ActionResult.ok.text else { return nil }
        switch decision.action {
        case .done, .giveUp: return nil
        case .askUser: return (Self.sentence(result), true)
        default: return (Self.sentence(result), false)
        }
    }

    var marks: Marks {
        guard case let .act(decision) = decision else { return Marks() }
        func unit(_ x: Int, _ y: Int) -> CGPoint {
            CGPoint(x: Double(x) / 1000, y: Double(y) / 1000)
        }
        var marks = Marks()
        if let box = decision.grounding?.box {
            marks.box = CGRect(origin: unit(box[0], box[1]), size: .zero).union(CGRect(origin: unit(box[2], box[3]), size: .zero))
        }
        let action = if case let .swipe(direction) = decision.action { ActionPlanner.drag(for: direction) }
            else { decision.action }
        switch action {
        case let .tap(x, y), let .longpress(x, y, _):
            marks.end = unit(x, y)
        case let .drag(x1, y1, x2, y2, _):
            marks.start = unit(x1, y1)
            marks.end = unit(x2, y2)
        default:
            break
        }
        return marks
    }

    private static func sentence(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }
}
