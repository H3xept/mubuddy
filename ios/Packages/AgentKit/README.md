# AgentKit

The core of the agent loop: the user types a goal, a model chooses one action per step from a screenshot, the phone
carries it out, and the loop repeats until the goal is reached or a stop rule ends the run. The package has no UI,
Bluetooth, or Keychain code. It imports Foundation, ImageIO, CoreGraphics, UniformTypeIdentifiers, and FrameKit (for
`FramePhone`, which reads the screen from the frame API), and it builds for iOS and macOS.

## Shape

```
AgentLoop      screenshot -> Decider -> Phone -> history; owns the step limit, the stop rules and the events
Decider        one step in, one decision out.  ChatDecider (methods model, modelWithJev), PlanDecider (jevWithPlan)
Locator        a sentence + a screenshot in, a point or "not visible" out.  JevLocator
Phone          screenshot() and perform(action).  FramePhone is the one adapter; the loop's tests use a fake
FramePhone     frames from a frame server; runs the steps of ActionPlanner through an executor (the app's
               ActionRunner, the rig's SimulatorBoard); settles 1 s quiet, at most 3 s; after `home` 0.5 s quiet,
               at most 1.5 s, and `home` once more when SameScreen finds that frame equal to the frame before
ControlMethod  the methods, their names, the model roles each needs, and makeDecider
ModelClient    OpenAI-compatible chat/completions with one image     } both send through HTTPTransport.send:
JevClient      TypeSafe's question-answering API (Choice, Noul, Box) } one error type, one retry rule
RunRecorder    one directory per run: run.json, steps.jsonl, NNN.jpg
RunLog         a run directory read back, with a StepOutcome for each step; RunReport and RunExport build on it
RunStatus      the run in a few words for the Dynamic Island and the notifications: thinking, trouble, a question, the end
```

A new control method is one new `Decider` and one new `ControlMethod` case. The loop, the phone and the settings
screen do not change.

## Use

```swift
import AgentKit

let decider = settings.method.makeDecider(settings.models)     // one per run: an adapter may keep state
let loop = AgentLoop(phone: phone, decider: decider)           // stepLimit: 30
let recorder = try RunRecorder(directory: runDirectory, info: ["goal": goal, "method": settings.method.rawValue])

let end = await loop.run(
    goal: goal,
    ask: { question in await ui.answer(to: question) },        // nil ends the run
    onEvent: { event in
        switch event {
        case let .deciding(step, screen): await ui.show(step, screen)
        case let .step(record): try? recorder.record(record); await ui.show(record)
        }
    })
try recorder.finish(end)
```

Stop is task cancellation: cancel the task that runs `loop.run`. The run ends with `.stopped(.cancelled)` and sends no
further action, also when the cancellation arrives while the model is deciding. An action that was already on its way
to the phone still ends as a `.step`, so the log holds every action the phone got.

## The loop

Each step takes a screenshot, emits `.deciding`, asks the decider, acts, appends a `HistoryEntry`, and emits `.step`.

| What happens | Outcome |
| --- | --- |
| `done` | The run ends with `.done(summary)`. |
| `give_up` | The run ends with `.gaveUp(reason)`, whose text reads `Gave up: <reason>`. |
| `ask_user` | `ask` gets the question. The answer becomes the step result `the user answered: ...`; nil emits the step with the result `no answer`, then ends the run with `.unanswered`, or with `.cancelled` when the task is cancelled. |
| Any other action | `Phone.perform`. The step result is `ActionResult.text`. When the phone throws, or the task is cancelled while it acts, the step is still emitted, with the result `unknown: ...`. |
| `.skip` from the decider | Its entry goes into the history, so the next step sees why. |
| 3 skips in a row | `.stuck` |
| 3 actions in a row that are the same but for their `reason`, each of which left the screen unchanged or failed | `.stuck`. A `wait` neither counts nor breaks the row. A located tap compares by its target, not its point. |
| `stepLimit` steps, at least 1 | `.stepLimit` |
| The task is cancelled | `.cancelled`. The loop checks before each step, after each await, and first after any throw, because URLSession throws `URLError(.cancelled)`. |
| The phone throws | `.phone(text)`, after the step of the action |
| The decider throws | `.model(text)`: the server cannot be reached, or it refuses the key. A bad reply is a `.skip`, not an error: one that does not parse, and an answer that holds nothing usable (an empty text, a Jev answer without a field), whose result reads `no usable answer from ...`. |

The loop never retries an action. `HTTPTransport.send` gives each attempt the client's timeout in total (60 s chat,
30 s Jev) and then throws `.timeout`: `URLRequest.timeoutInterval` alone limits only the time between two bytes, and a
streaming server once held a request for 227 s. It retries an attempt after a timeout, a lost connection or HTTP 429,
502, 503 or 529, at most twice, after 1 s and 2 s, and never after a cancellation. So one decision takes at most
about three times the timeout.

## Pointing

`ChatDecider(client:locator:)` has two modes, and each has its own system prompt in `PromptText.swift`. The two prompts
share every paragraph except the one on pointing, the fields of `tap` and `longpress`, and the example.

- `locator: nil`, method `model`: the model gives `tap` and `longpress` as `x`, `y` from 0 to 1000. Models answered
  `"x": [336, 599]` and pixel values, so the prompt shows a complete `tap` and `drag`, and the parse error for a bad
  coordinate (`badCoordinate`) shows the right shape for its action.
- With a locator, method `modelWithJev`: the model gives `"target": "the Wi-Fi row"`. A reply with `x` or `y` is a
  parse error, so a model that sends coordinates cannot get past Jev. The decider checks the other fields first, so a
  bad reply spends no Jev request, then locates the target, writes the point into the reply's JSON object, and parses
  it with the same `ActionParser` as the other mode. A target that is not visible is a skip with the result `the
  target is not on the screen: <target>`. `drag` keeps its coordinates. To scroll, both prompts teach `swipe`, which
  needs no point at all.

`JevLocator` sends one request with a Box question and a Noul `visible` question, on the screenshot fitted to 1024 px
at JPEG quality 0.6. Below `visible` 0.7 it answers `.notVisible`; otherwise the tap point is the centre of the box,
clamped to 0 to 1000, because Jev's box can reach past the image. These values are the verdict of
`docs/spike-agent-loop.md`. The decision keeps the answer as its `Grounding` (the target, the `visible` score, the
box), and the history shows the target, not the point.

## Plan

`PlanDecider(client:jev:)`, method `jevWithPlan`, is experimental. The chat model takes 4 to 10 s a step and Jev
0.4 s but writes no text, so the chat model writes a plan and Jev follows it, one request a step. `PlanDecider` holds
a `JevLocator` itself, because it adds its own questions to the same Jev request; another `Locator` cannot serve the
plan method.

- The plan: the chat model gets the first screenshot and the `planSystem` prompt, and replies
  `{"subgoals": [{"goal", "done_when", "text"?, "app"?}]}`, one subgoal per page, `done_when` naming what the page
  shows (its title), `text` everything the subgoal types (Jev cannot write), `app` the app a subgoal opens. Or it
  replies `{"question": ...}`, which becomes `ask_user`. A reply that does not parse (`ActionParser.firstJSONObject`)
  is a skip with `plan error: ...`.
- A step: one Jev request with the subgoal and its `done_when`. It asks `done` (is the subgoal done), `operation` (a
  Choice: tap, type the text, scroll down, scroll up, home, wait, no way from here; the scrolls are `swipe up` and
  `swipe down`), and `JevLocator`'s Box and `visible` for the element to tap. `done` at 0.7 moves to the next subgoal
  in the same `decide` call. A tap is the box centre with its `Grounding`. A subgoal with an `app` ignores Jev's
  choice: it opens the app on its first step, then waits 1 s a step. After the open its check is not `done_when` but
  "a page of an app has loaded": an app resumes on the page the user left, and Jev cannot name the app in front
  from a page without its name. The reason names the subgoal.
- The end of a plan: its last subgoal is done, or it stalls (`no way`, a tap target below `visible` 0.7, 4 actions on
  one subgoal). The chat model then gets the current screenshot, the history and how the plan ended, and replies
  `{"done": summary}`, a new plan, or `{"give_up": reason}`. The chat model judges the goal, not Jev: for "add a
  reminder called Buy bread" Jev saw the goal done on a list that held "Buy milk", and not done after it was. A run
  has at most 3 plans; a fourth one makes the decider return `give_up`.

Limits seen in the live checks: a plan written mid-run can be wrong (qwen wrote "scroll down to find About" on the
Settings root) and costs 4 actions before a new plan; a `done_when` that Jev does not see true costs the same; a plan
written on the home screen guesses the app's layout, so its subgoals after the open often end in a new plan; Jev
cannot press keys, so `text` ends with `\n` to submit.

## Parts

- `ActionParser.parse(_:)`: takes the first balanced top-level `{...}` that is valid JSON, so bare JSON, a ```json fence, and prose around the object all work. Throws `ActionParseError`; its `message` is written for the model. Applies the `ms` defaults (longpress 800, drag 400). In `give_up`, `reason` is the action's required field.
- `ActionPlanner.steps(for:)`: returns `PlanStep`s. Coordinates map with `round(v * 32767 / 1000)`. Text with only printable ASCII, tab, and newline goes out as `type` chunks of at most 200 bytes, `\n` as `key return`, and each leading space of a chunk as `key space`. Any other text becomes `.paste(text)` followed by `.command("key cmd+v")`. `swipe` is the drag of `ActionPlanner.drag(for:)`: 500 of 1000 across the centre of the screen in 400 ms, about a page of a list on the rig. `open_app` uses the same typing rules for the name. `ActionRunner` in `ios/App` runs the steps on the board.
- `AgentDecision`: the action, the model's `reason`, the `grounding`, a `title` for the UI (`Tap "the Wi-Fi row"`, `Swipe up`, `Drag down`, `Wait 1.5 s`; one line, a target or a text never cut, a line break as `⏎`, so the UI limits the lines), and `jsonText`, the compact contract JSON that the history shows.
- `ModelClient.complete(prompt:jpeg:)`: `POST {baseURL}/chat/completions` with the system message, then a user message with the text and a `data:image/jpeg;base64,...` image. Returns the assistant text.
- `JevClient.ask(state:screen:questions:)`: `POST {baseURL}/systemone` with `TypeSafe-Danger-Zone-Images: true`. The screenshot goes in as an image asset that the state key `screen` points at. Jev takes images of 280 to 1568 px per side and never resizes one. A Choice's options go out in the caller's order, because Jev leans toward the first one.
- `ModelClientError`: the one error type of both clients (`http`, `timeout`, `network`, `malformedResponse`). Its texts say "model server".
- `Endpoint.needsKey`: false for a server on the user's own network (`localhost`, `127.0.0.0/8`, `::1`, a `.local` name, 10/8, 172.16/12, 192.168/16), which usually takes no key. `ModelSettings.missing(for:)` reports an endpoint without a model name, or without a key when it needs one. The key never shows in a description or a dump.
- `ModelRole.check(_:)`: the settings screen's Test button. It sends a 320 x 320 red JPEG and asks its colour, in one word (chat) or as a Choice of four colours (Jev), and passes only when the answer is red. That proves the server, the key, the model name and image input: a server that drops the image cannot know the colour. It sends one request with no retry, so it takes at most the client's timeout (60 s chat, 30 s Jev).
- `ModelRole.models(at:)`: the settings screen's model picker, so the user picks a model name instead of typing it. It sends `GET {baseURL}/models` with the key and no retry, at most 30 s. A chat server answers in the OpenAI shape; the list keeps a model only when the server's `architecture` says it reads images and writes text, and keeps every model of a server that says nothing (Ollama, LM Studio). TypeSafe lists only its aliases (`jev-latest`, `jev-preview`) but takes versioned names, so the role's default comes first on its default server. The current model also comes first when the server does not list it, so the picker always shows the choice in use.
- `Screenshot.fitted(maxSide:quality:)`: shrinks the long side with ImageIO and re-encodes the JPEG. A screenshot that already fits comes back unchanged.
- `RunRecorder`: `run.json` holds the `info` it was given (never a key) and, at the end, `end`, `text` and, for a stopped run, `reason` (`StopReason.code`: `cancelled`, `step_limit`, `stuck`, `unanswered`, `gave_up`, `phone`, `model`). Each line of `steps.jsonl` holds the step, its `title`, the decision's fields (`x`, `y` and `target` for a located tap), the grounding's `confidence` and `box`, the result, and the seconds of the decision and of the action. `NNN.jpg` is the screenshot of step NNN.
- `RunLog(directory:)`: reads a run directory of any recorder version. A run without `end` never finished, and a line of `steps.jsonl` that the app cut off is left out. Each step gets a `StepOutcome` from its action and its result: `done`; `ok` (the screen changed, a `wait`, an answered question); `unchanged`; `failed` (`failed:` or `unknown:` from the phone, `give_up`, a question without an answer); `skipped` (no action). The outcome reads only the log, so the logs on the phone from before it get one too.
- `RunReport`: `report.html` of one run: the end, a table of the steps with their outcomes, then each step with the screenshot the model saw (the touch in red, the locator's box in blue), the screenshot of the next step as the screen after the action, the decision as JSON or the raw reply, the result and the seconds. It loads the screenshots from its own directory and needs no network; text from the user and the model is escaped. `index.html` lists several runs.
- `RunExport`: writes the reports, then zips one run directory or the directory of all runs with `NSFileCoordinator` (`.forUploading`). The zip unpacks into one folder; the next export deletes the zip before.
- `RunStatus`: what the app shows of a run outside the app, in its Live Activity and its notifications. `after(record)` gives the next step `trouble` when `record` gave no action, or its action failed or left the screen unchanged (a `wait` excepted, as in the stuck rule), and `thinking` otherwise. `ended(end, steps:)` gives `done`, `stopped` for the user's Stop, and `failed` with a title for every other reason (`Stuck`, `Gave up`, `No answer`, `Out of steps`, `Phone error`, `Model error`). `needsUser` is true for a question, `done` and `failed`: the app alerts only for these. A `detail` is one line of at most 200 characters, because ActivityKit refuses a state above 4 KB.

## Test

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

`DEVELOPER_DIR` is needed when the Command Line Tools are the active developer directory, because they lack the `Testing` module for SwiftPM.
The tests use fakes for the phone, the decider, the locator and the HTTP transport; none of them reaches a server.
