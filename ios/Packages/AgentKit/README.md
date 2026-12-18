# AgentKit

The core of the agent loop: the user types a goal, a model chooses one action per step from a screenshot, the phone
carries it out, and the loop repeats until the goal is reached or a stop rule ends the run. The package has no UI,
Bluetooth, or Keychain code. It imports Foundation, ImageIO, CoreGraphics, UniformTypeIdentifiers, and FrameKit (for
`FramePhone`, which reads the screen from the frame API), and it builds for iOS and macOS.

## Shape

```
AgentLoop      screenshot -> Decider -> Phone -> history; owns the step limit, the stop rules and the events
Decider        one step in, one decision out.  ChatDecider (methods model, modelWithJev), PlanDecider (jevWithPlan)
Locator        a sentence + a screenshot in, a point or "not visible" out; and whether a text shows typed into that
               element.  JevLocator
Phone          screenshot() and perform(action).  FramePhone is the one adapter; the loop's tests use a fake
FramePhone     frames from a frame server; runs the steps of ActionPlanner through an executor (the app's
               ActionRunner, the rig's SimulatorBoard); settles 0.5 s without a changed frame (1 s after open_app),
               at most 3 s; after `home` 0.5 s without a new frame, at most 1.5 s, and `home` once more when
               SameScreen finds that frame equal to the frame before; in open_app asks its AppCheck before Return;
               refuses every action except home, open_app and wait while its `ownAppInFront` says yes
SameScreen     the 32 x 32 grey thumbnail of a frame: the changed cells of two frames, and the mean check of `home`
AppCheck       a Spotlight screenshot + an app name in, present / absent / unsure out.  SpotlightAppCheck reads
               the frame on the device (ScreenReader) and decides from the place of each line
KnownApps      the apps that open_app found (kept for later runs) and did not find (this run)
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
let apps = KnownApps(installed: savedNames, save: { names in store(names) })   // one per run
var phone = FramePhone(frames: frames, noFrames: noFramesText, execute: runner.run)
phone.ownAppInFront = { await hidPhoneIsActive() }              // only where the agent runs on the phone it drives
phone.apps = apps
let loop = AgentLoop(phone: phone, decider: decider, apps: apps)  // stepLimit: 30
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
further action, also when the cancellation arrives while the model is deciding. `FramePhone` checks for it before each
command of an action, so Stop also holds between the commands of one action. An action that was already on its way
to the phone still ends as a `.step`, so the log holds every action the phone got.

## The loop

Each step takes a screenshot, emits `.deciding`, asks the decider, acts, appends a `HistoryEntry`, and emits `.step`.

The decider gets, besides the goal, the screenshot and the history:

- The `RunMemory`: the `plan` and the `note`s of the model's earlier replies (docs/protocol.md section 3). The loop
  updates it from every `.act` before it acts: a new plan replaces the old one, a reply without one keeps it, a note
  is added. It keeps the plan to 600 characters, a note to 200, and the 8 newest notes, each once, so that no reply
  can fill every later prompt. `ChatDecider` shows it in the user prompt; `PlanDecider` ignores it.
- The `AppList` of the run's `KnownApps`, read at the start of the step: the names that `open_app` found in Spotlight,
  in this run or an earlier one, and the names it found missing in this run. `FramePhone` writes it during
  `open_app`. Names compare without case; a name of more than 40 characters is not kept, and each list keeps its 40
  newest names. A name found missing leaves the installed names. The app stores the installed names in
  `Application Support/apps.json`; the rig keeps them in memory. The user prompt shows each name JSON-quoted, because
  a model wrote it.

The `HistoryEntry` of an action that went to the phone carries its `ActionResult` as `outcome` (`unknown` when the
phone threw); a skip, `ask_user`, `done` and `give_up` carry none. A decider reads the outcome where the result text
would be a guess: `PlanDecider` ends a plan at once when the `open_app` of an app subgoal failed.

| What happens | Outcome |
| --- | --- |
| `done` | The run ends with `.done(summary)`. |
| `give_up` | The run ends with `.gaveUp(reason)`, whose text reads `Gave up: <reason>`. |
| `ask_user` | `ask` gets the question. The answer becomes the step result `the user answered: ...`; nil emits the step with the result `no answer`, then ends the run with `.unanswered`, or with `.cancelled` when the task is cancelled. |
| Any other action | `Phone.perform`. The step result is `ActionResult.text`, and the entry's `outcome` the `ActionResult`. When the phone throws, or the task is cancelled while it acts, the step is still emitted, with the result `unknown: ...`. |
| `.skip` from the decider | Its entry goes into the history, so the next step sees why. |
| 3 skips in a row | `.stuck` |
| 3 actions in a row that are the same but for their `reason`, `plan` and `note`, each of which left the screen unchanged or failed | `.stuck`. A `wait` neither counts nor breaks the row. A located tap compares by its target, not its point. |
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

`ChatDecider(client:locator:reader:)` has two modes, and each has its own system prompt in `PromptText.swift`. The two
prompts share every paragraph except the one on pointing, the fields of `tap`, `longpress` and `type`, the examples,
the pointing rules of `then`, and `open_app`: with Jev, the phone checks Spotlight's results before Return, and the
prompt says that a result can name a missing app. `reader` (default `VisionScreenReader`) reads the screen for `find`.

- `locator: nil`, method `model`: the model gives `tap` and `longpress` as `x`, `y` from 0 to 1000. Models answered
  `"x": [336, 599]` and pixel values, so the prompt shows a complete `tap` and `drag`, and the parse error for a bad
  coordinate (`badCoordinate`) shows the right shape for its action.
- With a locator, method `modelWithJev`: the model gives `"target": "the Wi-Fi row"`. A reply with `x` or `y` is a
  parse error, so a model that sends coordinates cannot get past Jev. `ActionParser.reply(_:pointing:)` checks the
  whole reply first, the first action and every entry of `then`, so a bad reply spends no Jev request; then the
  decider locates the target and puts the point into the action. A target that is not visible is a skip with the
  result `the target is not on the screen: <target>`. `drag` keeps its coordinates. To scroll, both prompts teach
  `swipe`, which needs no point at all, and `find`.

`JevLocator` sends one request with a Box question and a Noul `visible` question, on the screenshot fitted to 1024 px
at JPEG quality 0.6. Below `visible` 0.7 it answers `.notVisible`; otherwise the tap point is the centre of the box,
clamped to 0 to 1000, because Jev's box can reach past the image. These values are the verdict of
`docs/spike-agent-loop.md`. The decision keeps the answer as its `Grounding` (the target, the `visible` score, the
box), and the history shows the target, not the point.

### Type into a target

With a locator, `type` may carry `target` (docs/protocol.md section 3). `ChatDecider` is an actor, one per run,
because it carries the rest of such a reply from one step to the next; each part is its own loop step, so Stop, the
record and the stuck rule see each one, and the decisions it makes without the chat model carry a short `reason` and
no plan or note.

1. The reply: locate the target as for `tap`. Found: the decision is the tap, with the reply's reason, plan and note,
   and the text waits. Not visible: the same skip as for a tap, and nothing waits.
2. The next step: the tap's outcome is `.ok` or `.unchanged` (a tap on a field that holds the cursor already changes
   nothing on the phone). Then the decision is `type` with the text up to its first line break, and the rest, if
   any, waits. Any other outcome: the chat model decides; the history shows the failed tap, and the note lists the
   `type` that was not sent.
3. The step after that, when a rest waits: the outcome is `.ok` or `.unchanged` and `Locator.holds(head, in: target,
   on:)` is true. Then the decision is `type` with the rest, which starts with the line break. Otherwise the chat
   model decides, and its prompt carries the note that the rest was not sent, with the rest.

The waiting text is taken at the start of the `decide` that consumes it, so no skip and no error leaves it for a later
step. Jev cannot tell whether the cursor is in an element: frames without the focus passed that question. So the
check is the typed text itself, and a tap that hit another element never gets the Return. `JevLocator.holds` asks
its two questions and a Noul `typed` in one request; true when `visible` and `typed` both reach their thresholds.

The measurement of `typedQuestion` on the iPhone 17 simulator, with the hardware keyboard, on 31 fields that hold
the text and 40 that do not (still empty, another text, a longer text, a prefix, the text in another field, a missed
tap, password dots), each asked twice, in two sets: no field without the text passed, and the highest such score
with a visible target was 0.68, so `minTyped` is 0.85. Of the fields with the text, 78 % passed in the first set and
59 % in the second: the phone capitalises a first letter, and such a text scores 0.74 to 0.88. A wrong "no" costs
one chat request. One case passed the `typed` question and stopped only at `visible` (0.60 to 0.66): the text in the
title of a reminder, with the note row under it as the target. A frame with the on-screen keyboard was not measured.

### Several actions in one reply

A chat request takes about 5 s, so a reply may carry `then`: 1 to 3 further actions that go out in order after its
first action, each as its own loop step, without a chat request (docs/protocol.md section 3 gives the grammar).
`ChatDecider` keeps one piece of state for what a reply left: the action in progress (a `type` with a target, or a
`find`), the entries not sent yet, and the screenshot that the model saw. It takes that state at the start of each
`decide`, so no skip and no error leaves it for a later step, and works in this order:

1. The action in progress goes on or ends first; the entries never overtake it. When it fails, no entry goes out.
2. Else the next entry goes out only while its gates hold. Gate 1: the step before ended `.ok`; anything else means
   that the steps did not go as the model foresaw. Gate 2, for an entry with coordinates (`tap`, `longpress` of
   method `model`, `drag`): `SameScreen.holds` finds the screen that the model saw, because its coordinates point at
   that screenshot. Gate 3, for an entry with a target: the locator finds it on the screenshot of this step.
3. When an entry is not sent, nothing else of the reply is, and the same `decide` asks the chat model, with a note
   (`PromptText.dropped`) that lists each action not sent, as compact JSON, and the reason. No step is spent on a skip.
4. Nothing left: one chat request, the checks of the whole reply, and its first action.

The `plan` and `note` of a reply come from its first action; an entry's decision carries its own `reason` only.
`ChatDecider` reads a chat reply strictly: a `{` before the first valid object that is never closed is a parse error,
because a reply cut off after a complete entry of `then` would otherwise run that entry as the reply. `PlanDecider`
and `ModelCheck` keep the lenient scan.

`find` is a decider action: the phone never gets it. The decider reads the screenshot with its `ScreenReader` and looks
for the words in one line, as whole words in order, without case, diacritics, or the spaces and punctuation between
them. Shown: the next entry goes on in the same `decide`. Not shown: one `swipe` per step, at most 6. The list's end
(the screenshot after a swipe is the same screen as before it), a swipe whose outcome is not `.ok`, 6 swipes, or a
reader error ends it without the words, and the chat model hears how and after how many swipes. One `decide` makes at
most one chat request, so a `find` that ends in the step of its own reply, found or not, is a skip whose result says
so.

A prompt lists the last 8 steps, and `then` fills them fast; `PromptText.user` also lists each older step whose
result is a user answer (`the user answered: ...`), so the model never loses one.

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
- The end of a plan: its last subgoal is done, it stalls (`no way`, a tap target below `visible` 0.7, 4 actions on
  one subgoal), or the `open_app` of an app subgoal failed (the last history entry's `outcome` is `.failed`, as when
  Spotlight shows no such app): waiting cannot open that app, so the plan ends with that result. The chat model then
  gets the current screenshot, the history and how the plan ended, and replies `{"done": summary}`, a new plan, or
  `{"give_up": reason}`. The chat model judges the goal, not Jev: for "add a reminder called Buy bread" Jev saw the
  goal done on a list that held "Buy milk", and not done after it was. A run has at most 3 plans; a fourth one makes
  the decider return `give_up`.

Limits seen in the live checks: a plan written mid-run can be wrong (qwen wrote "scroll down to find About" on the
Settings root) and costs 4 actions before a new plan; a `done_when` that Jev does not see true costs the same; a plan
written on the home screen guesses the app's layout, so its subgoals after the open often end in a new plan; Jev
cannot press keys, so `text` ends with `\n` to submit.

## Parts

- `ActionParser.parse(_:)`: the first action of a reply in coordinate pointing, after the checks of the whole reply (`ActionParser.reply(_:pointing:)`, which also gives the entries of `then`). It takes the first balanced top-level `{...}` that is valid JSON, so bare JSON, a ```json fence, and prose around the object all work; a `{` before it that is never closed is `invalidJSON`. Throws `ActionParseError`; its `message` is written for the model, and for an entry of `then` it names the entry. Applies the `ms` defaults (longpress 800, drag 400) and the `find` direction `up`. In `give_up`, `reason` is the action's required field. Every action takes the optional strings `plan` and `note`; `null` counts as absent, and a `plan` written as a list of strings becomes one line per entry.
- `ActionPlanner.steps(for:)`: returns `PlanStep`s. Coordinates map with `round(v * 32767 / 1000)`. Text with only printable ASCII, tab, and newline goes out as `type` chunks of at most 200 bytes, `\n` as `key return`, and each leading space of a chunk as `key space`. Any other text becomes `.paste(text)` followed by `.command("key cmd+v")`. `swipe` is the drag of `ActionPlanner.drag(for:)`: 500 of 1000 across the centre of the screen in 400 ms, about a page of a list on the rig. `open_app` is `home`, `cmd+space`, a pause, `cmd+a`, the name by the same typing rules, and `openTopHit` (`key return`). `ActionRunner` in `ios/App` runs the steps on the board.
- `FramePhone`: the wait after an action counts only frames that changed (docs/protocol.md section 3). `SameScreen` turns a frame into the 32 x 32 grey thumbnail; a cell changed when it differs by more than `cellLimit` = 4 grey levels, and rows 0 and 1 (the status bar and the Dynamic Island) do not count. A frame that changes at most `blinkCells` = 2 cells and has none against the frame counted before the last one is a blinking cursor and does not count; a larger two-state loop does, so it waits to the bound. `FramePhone.Waits` holds the times: the quiet time is `settleQuiet` = 0.5 s, `launchQuiet` = 1 s after `open_app`, and the bound 3 s, so a screen that keeps changing costs 3 s. `FramePhone` remembers where the last action left the mouse pointer. When the first counted frame changed only the pointer's old and new place, the quiet time is `pointerQuiet` = 0.8 s; a later frame that changes only the pointer's place does not count. `wait` pauses, and settles only when the newest frame differs from the one before the action. `home` has its own wait, 0.5 s without any new frame and at most 1.5 s, and the mean check of `SameScreen` (0.05): its timing is tuned on the phone, and `open_app` depends on it. The times of the wait after an action, the pointer rules and Spotlight on the phone are not proven on the Mac: the `settle` and `app_check` events of a step's trace show them on the phone.
- `FramePhone.openApp`: always through Spotlight, because iOS asks the user before an app opens another app by its URL (docs/spikes.md). It types the name and reads the results with `appCheck`: the newest frame, then each frame that counts as a change, until `.present` or `resultsWait` = 1.5 s. `.present` records the name in `apps` and sends `openTopHit`, `.unsure` or a read that throws sends `openTopHit` and records nothing, `.absent` sends `home`, records the name as missing and fails with `Spotlight shows no app named "NAME"`. While `ownAppInFront` says yes, every action except `home`, `open_app` and `wait` fails without a command.
- `SpotlightAppCheck`: the `AppCheck` on the device, with no model request. `VisionScreenReader` reads the frame at the accurate level; the fast level misread too many names. Vision builds its model at the first read of each build of a program (26 s on the Mac, then 0.05 to 0.15 s a read). So the app starts `VisionScreenReader.warmUp()` when it starts, `simphone run` waits for it before the run, and a read throws when it is not done after `limit` = 2 s: `open_app` then presses Return, and a `find` ends. `answer(_:_:)` holds the rule, and each constant's comment gives the measured range behind it (iPhone 17 simulator, iOS 27.2, English, on-screen keyboard): `.unsure` unless the search field starts with the name and a section header shows; `.present` when the first tile of the "Top Hit" names the app, also shortened or misspelled (`sameApp`); `.absent` when the "Top Hit" is a wide row or missing, no "Apps" section shows and the header after "Suggestions" was read. Over 109 frames with a known answer: no wrong `.present`, no wrong `.absent`, 3 sure frames `.unsure`. A phone in another language reads `.unsure` every time. `SpotlightAppCheckTests` holds 17 of the line sets and two of the frames.

  The reader captures one monotonic deadline before scheduling work. The worker checks it before starting and after
  completing the read, and the timer sleeps until that same deadline. Delayed timer scheduling cannot admit a late
  result. Cancellation is checked before scheduling and before returning a result; a Vision read already running
  on its own thread can finish, but its result is discarded after the caller ends.
- `KnownApps`: the actor that holds the run's `AppList`. `found` adds a name to the installed ones and saves them through the closure it was made with; `absent` adds it to the missing ones of this run and drops it from the installed ones.
- `AgentDecision`: the action, the model's `reason`, `plan` and `note`, the `grounding`, a `title` for the UI (`Tap "the Wi-Fi row"`, `Swipe up`, `Drag down`, `Wait 1.5 s`; one line, a target or a text never cut, a line break as `⏎`, so the UI limits the lines), and `jsonText`, the compact contract JSON that the history shows. `jsonText` leaves out `plan` and `note`: the prompt shows them on their own, and the stuck rule compares `jsonText`.
- `ModelClient.complete(prompt:jpeg:)`: `POST {baseURL}/chat/completions` with the system message, then a user message with the text and a `data:image/jpeg;base64,...` image. Returns the assistant text.
- `JevClient.ask(state:screen:questions:)`: `POST {baseURL}/systemone` with `TypeSafe-Danger-Zone-Images: true`. The screenshot goes in as an image asset that the state key `screen` points at. Jev takes images of 280 to 1568 px per side and never resizes one. A Choice's options go out in the caller's order, because Jev leans toward the first one.
- `ModelClientError`: the one error type of both clients (`http`, `timeout`, `network`, `malformedResponse`). Its texts say "model server".
- `Endpoint.needsKey`: false for a server on the user's own network (`localhost`, `127.0.0.0/8`, `::1`, a `.local` name, 10/8, 172.16/12, 192.168/16), which usually takes no key. `ModelSettings.missing(for:)` reports an endpoint without a model name, or without a key when it needs one. The key never shows in a description or a dump.
- `ModelRole.check(_:)`: the settings screen's Test button. It sends a 320 x 320 red JPEG and asks its colour, in one word (chat) or as a Choice of four colours (Jev), and passes only when the answer is red. That proves the server, the key, the model name and image input: a server that drops the image cannot know the colour. It sends one request with no retry, so it takes at most the client's timeout (60 s chat, 30 s Jev).
- `ModelRole.models(at:)`: the settings screen's model picker, so the user picks a model name instead of typing it. It sends `GET {baseURL}/models` with the key and no retry, at most 30 s. A chat server answers in the OpenAI shape; the list keeps a model only when the server's `architecture` says it reads images and writes text, and keeps every model of a server that says nothing (Ollama, LM Studio). TypeSafe lists only its aliases (`jev-latest`, `jev-preview`) but takes versioned names, so the role's default comes first on its default server. The current model also comes first when the server does not list it, so the picker always shows the choice in use.
- `Screenshot.fitted(maxSide:quality:)`: shrinks the long side with ImageIO and re-encodes the JPEG. A screenshot that already fits comes back unchanged.
- `RunRecorder`: `run.json` holds the `info` it was given (never a key) and, at the end, `end`, `text` and, for a stopped run, `reason` (`StopReason.code`: `cancelled`, `step_limit`, `stuck`, `unanswered`, `gave_up`, `phone`, `model`). `ControlMethod.runInfo(models)` gives the method's part of `info`: `method`, the model of each role, and the chat options `chat_effort`, `chat_max_tokens` and `chat_json`. Each line of `steps.jsonl` holds the step, its `title`, the decision's fields (`x`, `y` and `target` for a located tap, `plan` and `note` when the reply had them), the grounding's `confidence` and `box`, the result, the seconds of the decision and of the action, and `trace` when the step has trace events: one flat object per event, `name`, `s` (its seconds) and each of its numbers and labels, e.g. `{"name": "http", "s": 5.21, "connection": "new", "wait_s": 4.8, ...}`. `finish(end, trace:)` adds the events that no step took (a decision that failed or was stopped) as a last line `{"end_trace": [...]}`. `NNN.jpg` is the screenshot of step NNN.
- `StepTrace`: one per run. `URLSessionTransport(trace:)` adds an `http` event per attempt (host, path, protocol, new or reused connection, status, bytes, and `connect_s`, `upload_s`, `wait_s`, `download_s`), `ModelClient` a `chat` event per completion (with the token counts of `usage`), `JevClient` a `jev` event per request (with `op`: `locate`, `holds`, `app_check` or `plan`), and `FramePhone` its own events. `AgentLoop(trace:)` drains it into each `StepRecord.trace`; an event that comes after its step was emitted lands in the next step.
- `RunLog(directory:)`: reads a run directory of any recorder version. A run without `end` never finished, and a line of `steps.jsonl` that the app cut off is left out. Each step gets a `StepOutcome` from its action and its result: `done`; `ok` (the screen changed, a `wait`, an answered question); `unchanged`; `failed` (`failed:` or `unknown:` from the phone, `give_up`, a question without an answer); `skipped` (no action). The outcome reads only the log, so the logs on the phone from before it get one too. A step's `trace` and the `end_trace` read back as `TraceEvent`s (`Step.trace`, `endTrace`): a JSON number is a number, a string a label; a log without them gives none.
- `RunReport`: `report.html` of one run: the end, a table of the steps with their outcomes, then each step with the screenshot the model saw (the touch in red, the locator's box in blue), the screenshot of the next step as the screen after the action, the decision as JSON or the raw reply, the result, the seconds and the trace events, one line each, and the end trace after the last step. It loads the screenshots from its own directory and needs no network; text from the user and the model is escaped. `index.html` lists several runs.
- `RunExport`: writes the reports, then zips one run directory or the directory of all runs with `NSFileCoordinator` (`.forUploading`). The zip unpacks into one folder; the next export deletes the zip before.
- `RunStatus`: what the app shows of a run outside the app, in its Live Activity and its notifications. `after(record)` gives the next step `trouble` when `record` gave no action, or its action failed or left the screen unchanged (a `wait` excepted, as in the stuck rule), and `thinking` otherwise. `ended(end, steps:)` gives `done`, `stopped` for the user's Stop, and `failed` with a title for every other reason (`Stuck`, `Gave up`, `No answer`, `Out of steps`, `Phone error`, `Model error`). `needsUser` is true for a question, `done` and `failed`: the app alerts only for these. A `detail` is one line of at most 200 characters, because ActivityKit refuses a state above 4 KB.

## Credit

Two ideas come from the project [esp32-iphone-agent](https://github.com/onehumanbeing/esp32-iphone-agent) (MIT): several actions in one model reply (`then`), and the mouse pointer's place in the wait after an action (`ScreenWatch`). A third idea, `open_app` by the app's URL, was built and removed: iOS asks the user before it opens the other app (docs/spikes.md). No code, prompt text or table of that project is in this repository.

## Test

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

`DEVELOPER_DIR` is needed when the Command Line Tools are the active developer directory, because they lack the `Testing` module for SwiftPM.
The tests use fakes for the phone, the decider, the locator and the HTTP transport; none of them reaches a server.
