# AgentKit

The pure core of the Phase 3 agent: it builds the prompt, calls the model, parses the reply into an action (`docs/protocol.md` section 3), and expands the action into board command lines (section 1). It has no UI, BLE, frame fetching, or Keychain code. Foundation only.

## Use in the agent loop

```swift
import AgentKit

let client = ModelClient(config: ModelClientConfig(
    baseURL: URL(string: "https://api.openai.com/v1")!,
    model: "gpt-4.1",
    apiKey: keyFromKeychain,           // empty string: no Authorization header
    timeout: 60,
    requestJSONObject: false))         // true adds response_format json_object
let prompts = PromptBuilder()          // lists the last 8 steps
var history: [HistoryEntry] = []
let runner = ActionRunner(session: board.session)   // ios/App; `board` is the app's BoardModel

for _ in 0..<stepLimit {
    let jpeg = try await frames.fresh()                       // Phase 3 frame fetch
    let prompt = prompts.build(goal: goal, history: history)
    let reply = try await client.complete(prompt: prompt, jpeg: jpeg)   // ModelClientError

    let decision: AgentDecision
    do {
        decision = try ActionParser.parse(reply)
    } catch {
        // Show the model what was wrong and ask again.
        history.append(HistoryEntry(action: reply, result: "parse error: \(error)"))
        continue
    }
    log.record(decision.jsonText, reason: decision.reason)

    let result: String
    switch await runner.run(ActionPlanner.steps(for: decision.action)) {
    case .ok:
        result = "ok"
    case .failed(let reason):                   // the board refused a command or did not run it
        result = "failed: \(reason)"
    case .unknown(let reason):                  // a command may have run; the next frame shows what happened
        result = "unknown: \(reason)"
    case .finished(let summary):
        return .finished(summary)
    case .needsUser(let question):
        return .needsUser(question)
    }
    history.append(HistoryEntry(decision: decision, result: result))
    try await frames.waitForSettle()
}
```

`ActionRunner` (`ios/App/ActionRunner.swift`) runs the steps of one action in order and stops at the first step that is
not `ok`. A `.command` goes through `BoardSession.send`, which returns the reply detail or throws `BoardError`; the
runner adds no id, because BoardKit does. A `.pause` sleeps, and a `.paste` writes `UIPasteboard.general`. The runner
maps every `BoardError` to `failed` or `unknown` by the table "Errors" in the BoardKit README, and the text of each
outcome is `BoardError.description`, written for the model.

`ActionPlanner` maps screenshot coordinates straight to board units. That fits portrait and landscape: the frame is
always upright, and board units span the screen as it is shown (`docs/protocol.md`, "Coordinates").

## Parts

- `ActionParser.parse(_:)`: takes the first balanced top-level `{...}` that is valid JSON, so bare JSON, a ```json fence, and prose around the object all work. Throws `ActionParseError`; its `message` is written for the model. Applies the `ms` defaults (longpress 800, drag 400).
- `ActionPlanner.steps(for:)`: returns `PlanStep`s. Coordinates map with `round(v * 32767 / 1000)`. Text with only printable ASCII, tab, and newline goes out as `type` chunks of at most 200 bytes, `\n` as `key return`, and each leading space of a chunk as `key space`. Any other text becomes `.paste(text)` followed by `.command("key cmd+v")`. `open_app` uses the same typing rules for the name.
- `ModelClient.complete(prompt:jpeg:)`: `POST {baseURL}/chat/completions` with the system message, then a user message with the text and a `data:image/jpeg;base64,...` image. Returns the assistant text. Throws `ModelClientError` (`http`, `timeout`, `network`, `malformedResponse`) or `CancellationError`. Inject an `HTTPTransport` to replace `URLSession`.
- `PromptBuilder`: all wording lives in `Sources/AgentKit/PromptText.swift`. The system prompt is fixed; the user text holds the goal and the recent steps.

## Test

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

`DEVELOPER_DIR` is needed when the Command Line Tools are the active developer directory, because they lack the `Testing` module for SwiftPM.
