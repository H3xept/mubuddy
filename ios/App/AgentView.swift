import AgentKit
import SwiftUI

/// The Agent tab: what is missing, the steps of the current or last run, its end, and at the bottom the goal with Run
/// or Stop. An empty tab offers example goals. The end-to-end checks drive it through the `agent.*` accessibility
/// identifiers.
struct AgentView: View {
    @Environment(RunModel.self) private var run
    @Environment(CaptureModel.self) private var capture
    @Environment(BoardModel.self) private var board
    @Environment(AgentSettings.self) private var settings
    @State private var answer = ""
    @State private var opened: RunModel.Step?
    @State private var showsPastRuns = false
    @FocusState private var typing: Bool
    @FocusState private var answering: Bool

    /// Goals that the empty tab offers; a tap puts one into the goal field.
    private static let examples = [
        "Open Settings and show the About page",
        "Search Safari for the weather in Verona",
        "Add a reminder called Feed the cat",
    ]

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    if !missing.isEmpty {
                        Section("Before you run") {
                            ForEach(missing) { MissingRow(item: $0) }
                        }
                    }
                    if !run.steps.isEmpty || progress != nil {
                        Section {
                            ForEach(run.steps) { step in
                                StepRow(step: step) { opened = step }.id(Self.rowID(step))
                            }
                            if let progress {
                                progress.id("progress")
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
                    ContentUnavailableView {
                        Label("What should the phone do?", systemImage: "sparkles")
                    } description: {
                        Text("Type a goal below. The agent looks at the screen, then taps and types until it is done.")
                    } actions: {
                        // The keyboard leaves no room for them, and a typed goal needs none.
                        if run.goal.isEmpty && !typing {
                            ForEach(Self.examples, id: \.self) { example in
                                Button(example) { run.goal = example }
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.capsule)
                                    .accessibilityIdentifier("agent.example")
                            }
                        }
                    }
                }
            }
            .bottomBar { composer }
            .navigationTitle("Agent")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Past Runs", systemImage: "clock.arrow.circlepath") { showsPastRuns = true }
                        .accessibilityIdentifier("agent.pastRuns")
                }
                if case .ended = run.phase {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("New Run", systemImage: "square.and.pencil") {
                            run.clear()
                            typing = true
                        }
                        .accessibilityIdentifier("agent.new")
                    }
                }
            }
        }
        .sheet(item: $opened) { StepDetail(step: $0) }
        .sheet(isPresented: $showsPastRuns) { PastRunsView() }
        .sensoryFeedback(trigger: run.phase) { _, phase in
            guard case let .ended(end) = phase else { return nil }
            return end.isDone ? .success : .warning
        }
    }

    private var composer: some View {
        @Bindable var run = run
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                statusMark.accessibilityHidden(true)
                Text(status)
                    .lineLimit(1)
                    .accessibilityIdentifier("agent.status")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Type a goal", text: $run.goal, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($typing)
                    .submitLabel(.go)
                    .onSubmit(start)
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
                        Button("Run", systemImage: "play.fill", action: start)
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
                    .focused($answering)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .onAppear { answering = true }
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

    private func start() {
        guard canRun else { return }
        typing = false
        answer = ""
        run.start()
    }

    private func send() {
        let text = answer.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        answer = ""
        run.reply(text)
    }

    /// The row below the steps while the run works. Until the model has the step's screenshot, a placeholder of the
    /// last screenshot's shape stands in, so the row keeps its height from step to step.
    private var progress: ProgressRow? {
        let shape = run.steps.last.map { $0.thumbnail.size.width / $0.thumbnail.size.height } ?? 9 / 19.5
        return switch run.phase {
        case .looking:
            ProgressRow(title: "Choosing the next action…", detail: "The agent takes a screenshot.", screen: nil, shape: shape)
        case let .deciding(_, screen):
            ProgressRow(title: "Choosing the next action…", detail: "The model looks at this screen.", screen: screen, shape: shape)
        case .stopping:
            ProgressRow(title: "Stopping…", detail: "No further action reaches the phone.", screen: nil, shape: shape)
        case .idle, .asking, .ended:
            nil
        }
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

    /// A dot, a spinner or a symbol that shows the kind of the status line at a glance.
    @ViewBuilder
    private var statusMark: some View {
        switch run.phase {
        case .idle:
            Image(systemName: "circle.fill")
                .font(.system(size: 8))
                .foregroundStyle(missing.isEmpty ? Color.green : .orange)
        case .looking, .deciding, .stopping:
            ProgressView().controlSize(.mini)
        case .asking:
            Image(systemName: "questionmark.circle.fill").foregroundStyle(.blue)
        case let .ended(end):
            Image(systemName: end.isDone ? "checkmark.circle.fill" : "stop.circle.fill")
                .foregroundStyle(end.isDone ? Color.green : .secondary)
        }
    }

    /// The newest element of the list, scrolled into view whenever it changes.
    private var tail: String {
        switch run.phase {
        case .looking, .deciding, .stopping: "progress"
        case .asking: "question"
        case .ended: "end"
        case .idle: run.steps.last.map(Self.rowID) ?? ""
        }
    }

    private static func rowID(_ step: RunModel.Step) -> String {
        "step \(step.id)"
    }

    private var missing: [MissingItem] {
        var items: [MissingItem] = []
        switch capture.phase {
        case .stopped:
            items.append(MissingItem(
                id: "frames", symbol: "record.circle", title: Hint.noFrames, detail: Hint.startFrames, startsBroadcast: hasBroadcast))
        case .failed:
            // The server's own answer is on the Status tab; here the user needs only the remedy.
            items.append(MissingItem(
                id: "frames", symbol: "record.circle", title: "No access to the frames",
                detail: "Stop the broadcast, then start it again. The Status tab shows why.", startsBroadcast: hasBroadcast))
        case .running:
            break
        }
        if !board.link.isReady {
            items.append(MissingItem(id: "board", symbol: "cpu", title: Hint.noBoard, detail: Hint.connectBoard))
        } else if board.status?.hidReady == false {
            items.append(MissingItem(id: "board", symbol: "cpu", title: Hint.boardNotReady, detail: Hint.readyBoard))
        }
        for role in settings.models.missing(for: settings.method) {
            items.append(MissingItem(
                id: role.rawValue, symbol: "key", title: "\(role.title) not set up", detail: role.summary, role: role))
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
    let symbol: String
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
            VStack(alignment: .leading, spacing: 12) {
                label
                BroadcastButton()
            }
            .padding(.vertical, 4)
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
            Image(systemName: item.symbol).foregroundStyle(.orange)
        }
    }
}

/// The width of a row's thumbnail; the height follows the screenshot.
private let thumbnailWidth: CGFloat = 40

/// One finished step. A tap anywhere on the row opens its screenshot.
private struct StepRow: View {
    let step: RunModel.Step
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 12) {
                StepScreen(image: step.thumbnail, marks: step.record.marks)
                    .frame(width: thumbnailWidth)
                StepText(record: step.record)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the screenshot of step \(step.id)")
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

/// What the run does now, next to the screenshot the model decides on.
private struct ProgressRow: View {
    let title: String
    let detail: String
    /// Nil until the model has the step's screenshot.
    let screen: UIImage?
    /// The width of the placeholder for a missing screenshot, over its height.
    let shape: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let screen {
                    Image(uiImage: screen).resizable().scaledToFit().overlay(Color.black.opacity(0.35))
                } else {
                    Rectangle().fill(.quaternary).aspectRatio(shape, contentMode: .fit)
                }
            }
            .frame(width: thumbnailWidth)
            .clipShape(.rect(cornerRadius: 6))
            .overlay { ProgressView().tint(screen == nil ? nil : .white) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// How the run ended: Done with the model's summary, or Stopped with the reason.
private struct EndCard: View {
    let end: RunEnd

    var body: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(end.isDone ? "Done" : "Stopped").font(.headline).foregroundStyle(color)
                    if let text {
                        Text(text)
                    }
                }
            } icon: {
                Image(systemName: symbol).foregroundStyle(color)
            }
            .listRowBackground(color.opacity(0.12))
        }
    }

    private var color: Color {
        switch end {
        case .done: .green
        case .stopped(.cancelled): .gray
        case .stopped: .orange
        }
    }

    private var symbol: String {
        switch end {
        case .done: "checkmark.circle.fill"
        case .stopped(.cancelled): "stop.circle.fill"
        case .stopped: "exclamationmark.triangle.fill"
        }
    }

    /// The summary or the reason. A run that the user stopped needs none.
    private var text: String? {
        switch end {
        case let .done(summary): summary
        case .stopped(.cancelled): nil
        case let .stopped(reason): reason.text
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
