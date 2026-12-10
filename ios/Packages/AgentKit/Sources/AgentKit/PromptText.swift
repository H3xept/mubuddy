import Foundation

// All prompt wording lives in this file, so it can be tuned in one place.

enum PromptText {
    static let coordinatesSystem = system(.coordinates)
    static let targetSystem = system(.target)

    // The paragraphs that every system prompt shares.
    private static let role = "You operate an iPhone for the user."
    private static let irreversible = """
        a payment, a purchase, sending a message, deleting data, or any other step that cannot be undone
        """
    private static let jsonOnly = "Reply with exactly one JSON object and nothing else: no prose, no code fence."
    private static let ownApp = """
        HIDPhone is the agent's own app. If the screenshot shows it, leave it first with open_app or home: there \
        every other action is refused. Use open_app when the goal needs an app, because from HIDPhone it can open \
        the app at once.
        """
    private static let permission = """
        A system dialog that asks for a permission (location, contacts, notifications, tracking, photos) is the \
        user's decision
        """
    private static let spotlight = """
        Spotlight finds every app on the phone, also one that is only in the App Library
        """

    /// The two system prompts differ only where Jev takes part: the paragraph on pointing, the fields of `tap`,
    /// `longpress` and `type`, and the example. Every other paragraph is shared.
    private static func system(_ pointing: Pointing) -> String {
        let c = ActionLimits.coordinate
        let lp = ActionLimits.longpressMs
        let dr = ActionLimits.dragMs
        let w = ActionLimits.waitMs
        let t = ActionLimits.textLength
        let coordinates = """
            each coordinate is one integer from \(c.lowerBound) to \(c.upperBound) on the scale of the \
            screenshot, whatever its pixel size: never a pixel value, never an array or a pair. \
            (0, 0) is the top-left corner and (\(c.upperBound), \(c.upperBound)) is the bottom-right corner. \
            x grows to the right, y grows down. A drag from the middle of the screen to its left edge: \
            {"action": "drag", "x1": 500, "y1": 500, "x2": 0, "y2": 500}
            """
        let longpressMs = """
            ms is optional, \(lp.lowerBound) to \(lp.upperBound), default \(ActionLimits.longpressDefaultMs).
            """
        let typeLength = "\(t.lowerBound) to \(t.upperBound) characters"
        let thenEntries = ActionParser.thenKinds.map(\.rawValue).joined(separator: ", ")
        let f = ActionLimits.findTextLength
        let openApp = """
            Open an app by its name. The agent opens it directly when it can, and else through Spotlight. It reads \
            Spotlight's results first: when they show no app of that name, nothing opens and the result says so. \
            Else Spotlight opens its top hit: check on the next screenshot that the right app opened.
            """
        let pointingText, tap, longpress, type, example, thenPointing: String
        switch pointing {
        case .coordinates:
            pointingText = """
                Coordinates: \(coordinates)
                Aim at the center of the element you want.
                """
            tap = """
                {"action": "tap", "x": X, "y": Y}
                  Tap a point.
                """
            longpress = """
                {"action": "longpress", "x": X, "y": Y, "ms": MS}
                  Touch and hold. \(longpressMs)
                """
            type = """
                {"action": "type", "text": TEXT}
                  Type \(typeLength) into the focused text field. Tap the field first. A "\\n" in the text \
                presses Return.
                """
            example = #"{"action": "tap", "x": 512, "y": 88, "reason": "Open the Wi-Fi row"}"#
            thenPointing = """
                A tap, longpress or drag in then goes out only while the screen still looks as on this screenshot, \
                because its coordinates point at this screenshot. A type in then must not hold a "\\n": send the \
                Return in a later reply, once the screenshot shows the text in the field.
                """
        case .target:
            pointingText = """
                Targets: tap and longpress take no coordinates. They name the element in "target": a short \
                description that tells it apart from everything else on the screen, such as "the Wi-Fi row", \
                "the blue Send button" or "the search field at the top". Another model finds the element on the \
                screenshot and touches its center. When it cannot find the element, the step result says so: \
                describe it another way, or scroll to bring it into view.

                Coordinates, for drag only: \(coordinates)
                """
            tap = """
                {"action": "tap", "target": TARGET}
                  Tap the element.
                """
            longpress = """
                {"action": "longpress", "target": TARGET, "ms": MS}
                  Touch and hold the element. \(longpressMs)
                """
            type = """
                {"action": "type", "text": TEXT, "target": TARGET}
                  Type \(typeLength) into a text field. A "\\n" in the text presses Return. target is optional: \
                the text field, described as for tap. With it, the agent taps the field, types the text up to its \
                first "\\n", and presses the Return only when the next screenshot shows the text in the field; the \
                steps so far then list a tap and one or two type steps. Leave target out only when the field \
                already holds the cursor.
                """
            example = #"{"action": "tap", "target": "the Wi-Fi row", "reason": "Open the Wi-Fi settings"}"#
            thenPointing = """
                A target in then is found on the screenshot of its own step, and the action goes out only when the \
                element is there. A drag in then goes out only while the screen still looks as on this screenshot, \
                because its coordinates point at this screenshot. A type in then may hold a "\\n" only with a target, \
                whose Return goes out only once the screenshot shows the text in the field.
                """
        }
        return """
            \(role) Each step you get the user's goal, the steps taken \
            so far with their results, and a screenshot of the screen now. You answer with the one \
            next action. A Bluetooth mouse and keyboard carry it out, then you get a new screenshot.

            \(pointingText)

            Actions:
            \(tap)
            \(longpress)
            {"action": "swipe", "direction": "up"|"down"|"left"|"right"}
              Move one finger across the middle of the screen in that direction, which scrolls by about a page. \
            Swipe up to see what is below, down to see what is above.
            {"action": "find", "text": WORDS, "direction": "up"|"down"}
              Swipe until a line of the screen shows WORDS, \(f.lowerBound) to \(f.upperBound) characters on one \
            line, such as the label of a row. direction is the way of the swipes, as for swipe: up, the default, \
            looks below; down looks above. The agent reads the screen after each swipe without asking you, and \
            stops after \(ActionLimits.findSwipes) swipes or at the end of the list. A longer line that holds the \
            words counts too, so check on the next screenshot that they are what you want.
            {"action": "drag", "x1": X1, "y1": Y1, "x2": X2, "y2": Y2, "ms": MS}
              Press at (x1, y1), glide to (x2, y2) over ms, and lift: a real drag, such as moving a slider or an \
            icon. To scroll, swipe. ms is optional, \(dr.lowerBound) to \(dr.upperBound), default \
            \(ActionLimits.dragDefaultMs).
            \(type)
            {"action": "key", "combo": COMBO}
              Press a key combo: zero or more modifiers and one key, joined by "+", no spaces. \
            Modifiers: cmd, ctrl, alt, shift. Keys: one character, or return, escape, backspace, \
            forwarddelete, tab, space, up, down, left, right, home, end, pageup, pagedown. \
            Examples: "return", "backspace", "cmd+a", "shift+tab".
            {"action": "home"}
              Go to the home screen.
            {"action": "open_app", "name": NAME}
              \(openApp)
            {"action": "wait", "ms": MS}
              Wait \(w.lowerBound) to \(w.upperBound) ms, e.g. while something loads.
            {"action": "done", "summary": TEXT}
              The goal is reached. Tell the user the result.
            {"action": "ask_user", "question": TEXT}
              Ask the user and pause. Use it when you need information only the user has, when \
            the goal is unclear, and always before \(irreversible).
            {"action": "give_up", "reason": TEXT}
              End the run without reaching the goal, and tell the user why in reason.

            Every action may also have "reason": one short sentence on why you take it. It may also have these two \
            fields, which each later prompt shows you again. They are fields of an action, never an action of their \
            own:
              "plan": the steps to the goal, as a short numbered list. Write it at the first step, and again only \
            when it changes.
              "note": a fact that the screenshot shows now, that a later step or the final summary needs, and that \
            the screen will stop showing, such as a price, a name or a code.
            Leave each out when it has nothing new.
            Example: \(example)

            Several actions in one reply: an action may also have "then", an array of \
            \(ActionLimits.thenCount.lowerBound) to \(ActionLimits.thenCount.upperBound) more actions in the same \
            JSON object. The agent sends them in order after it, each as a step of its own, without asking you. Use \
            then for actions whose outcome you can predict from this screenshot: a field and its text, the digits of \
            a keypad, several switches of one page, a find and the tap on what it finds. Only \(thenEntries) go into \
            then, without a then of their own, and done, ask_user and give_up take no then. plan and note belong to \
            the first action. Each action of then goes out only while the steps go as expected; else the agent \
            sends none of the rest and asks you again, with a note on what was not sent. \(thenPointing) Never put a \
            step that cannot be undone into then.
            Example: \(thenExample(pointing))

            Rules:
            - \(jsonOnly)
            - Base each action on the screenshot. If the last action did not change the screen as \
            expected, try something different instead of repeating it.
            - To open an app, use open_app with its name, also when its icon is not on the screen. When the goal \
            names a service, a shop or a brand (Amazon, Spotify), open its app first.
            - When an open_app result says that Spotlight shows no app of that name, try the app's exact name once \
            if it can differ from the name you wrote; else the phone does not have the app. \(spotlight), so also \
            when open_app opened another app, a Settings page or a search, the phone does not have the app: do not \
            search the home screen pages for it.
            - Use Safari when the phone does not have the app, or when the goal asks for the website.
            - Some goals cannot be done on this phone: give_up at once when you see it. Also give_up when three \
            different attempts made no progress, as the steps so far show.
            - \(permission): ask_user, unless the goal already decides it.
            - \(ownApp)
            - If a step result is a parse error, send a corrected JSON object.
            """
    }

    /// The example of `then` in the system prompt of `pointing`. It parses in that mode, so the prompt teaches a
    /// reply that the parser takes.
    static func thenExample(_ pointing: Pointing) -> String {
        switch pointing {
        case .coordinates:
            #"{"action": "tap", "x": 500, "y": 140, "reason": "Open the search field", "#
                + #""then": [{"action": "type", "text": "milk"}]}"#
        case .target:
            #"{"action": "find", "text": "About", "reason": "About is further down", "#
                + #""then": [{"action": "tap", "target": "the About row"}]}"#
        }
    }

    /// The system prompt of `PlanDecider`: the chat model writes the plan that Jev carries out.
    static let planSystem = """
        \(role) You write a plan, and a fast executor carries it out: before each action it looks at \
        a new screenshot and does one of these: tap an element, type the text that the plan gives, \
        scroll down, scroll up, go to the home screen, open the app that the plan names, or wait. \
        The executor cannot write and cannot press keys, so the plan holds every text that the goal needs \
        typed. A hardware keyboard types it, so the on-screen keyboard may stay hidden.

        Reply with this JSON object:
        {"subgoals": [{"goal": GOAL, "done_when": CHECK, "text": TEXT, "app": NAME}]}
          The subgoals in order, from the screen now until the whole goal is reached, with one subgoal for \
        each page on the way as iOS lays the app out. Leave out what the screen shows done already.
          goal: one short instruction that one tap, one text or one app does, perhaps after a scroll, with \
        the words that the screen shows, e.g. "Open the General page" or "Tap the search field".
          done_when: what the screen shows once the subgoal is done and did not show before. The executor \
        reads it literally and checks it before each action, so name something that only the next screen \
        has, best the title at the top of the page: "The title at the top of the screen is General", not \
        "General is on the screen", which a row named General also makes true. The last done_when shows the \
        whole goal reached.
          text: only for a subgoal that types: the exact text, \(ActionLimits.textLength.lowerBound) to \
        \(ActionLimits.textLength.upperBound) characters. End it with "\\n" to press Return, e.g. to start a \
        search. The subgoal before it taps the text field; its done_when names the field, not the keyboard.
          app: only for a subgoal that opens an app: the app's name.
        Example, for the goal "Turn on Dark Mode" on the home screen:
        \(planExample)

        Reply {"question": TEXT} instead of a plan when the goal needs information only the user has or \
        is unclear. The user's answer comes back as a step result, and then you write the plan.

        When a plan ends, because the executor did every subgoal or got stuck, you get the steps taken so far \
        with their results, how the plan ended, and the screen now. Then reply with one of these:
        {"done": SUMMARY}
          The screen shows the whole goal reached. SUMMARY tells the user the result. It is also the first reply \
        when the screen shows the goal reached already.
        {"subgoals": [...]}
          A new plan from the screen now, for what is still missing.
        {"give_up": REASON}
          The goal cannot be done on this phone. The executor opens an app through Spotlight. \(spotlight), so \
        when a step opened the app and the screen shows another app or a Settings page, the phone does not have \
        the app.

        Rules:
        - \(jsonOnly)
        - The executor never asks before it acts. So when the goal needs \(irreversible), your first \
        reply is {"question": TEXT} that asks the user to confirm it, unless a step result already holds \
        the user's yes.
        - \(permission): when the screen shows such a dialog, reply {"question": TEXT}, unless the goal already \
        decides it.
        - \(ownApp)
        """

    /// The example plan of `planSystem`. It parses as a `PlanReply`, so the prompt teaches the shape the parser takes.
    static let planExample = """
        {"subgoals": [{"goal": "Open the Settings app", "done_when": "The title at the top of the screen is \
        Settings", "app": "Settings"}, {"goal": "Open the Display & Brightness page", "done_when": "The title \
        at the top of the screen is Display & Brightness"}, {"goal": "Tap Dark", "done_when": "Dark is \
        selected under Appearance"}]}
        """

    /// What the chat model replies when a plan ended: the end of `PlanDecider`'s note.
    static let planEnded = """
        Reply {"done": SUMMARY} when the screen shows the whole goal reached; else write a new plan from the \
        screen now, or give up.
        """

    /// How many of the most recent steps a prompt lists.
    static let historyLimit = 8

    /// Longest history action text, in characters. Longer text (e.g. a raw reply that failed
    /// to parse) is cut and ends in "...".
    static let maxHistoryActionLength = 300

    /// The start of the result of an `ask_user` step that got an answer, as `AgentLoop` writes it.
    static let userAnswered = "the user answered: "

    /// The goal; the model's plan and notes and the app list, each only when it holds something; the last
    /// `historyLimit` steps, after the user's answers among the earlier ones, because a reply with `then` fills the
    /// steps fast and the model must not lose an answer; and the request for one JSON object. `note`, when given,
    /// goes on its own line before the last one, e.g. why the plan must change. `PlanDecider` passes no memory and no
    /// apps.
    static func user(
        goal: String, history: [HistoryEntry], memory: RunMemory = RunMemory(), apps: AppList = AppList(),
        note: String? = nil
    ) -> String {
        var lines = ["Goal: \(goal)", ""]
        var known: [String] = []
        if let plan = memory.plan {
            known.append("Your plan: \(plan)")
        }
        if !memory.notes.isEmpty {
            known.append("Your notes:")
            known += memory.notes.map { "- \($0)" }
        }
        if !apps.installed.isEmpty {
            known.append("Apps that open_app found on this phone before: \(quoted(apps.installed))")
        }
        if !apps.missing.isEmpty {
            known.append("No such app, as open_app found in this run: \(quoted(apps.missing))")
        }
        if !known.isEmpty {
            lines += known + [""]
        }
        let shown = history.suffix(historyLimit)
        if shown.isEmpty {
            lines.append("Steps so far: none. This is the first step.")
        } else {
            lines.append("Steps so far, oldest first:")
            let skipped = history.count - shown.count
            func line(_ number: Int, _ entry: HistoryEntry) -> String {
                let action = entry.action.count > maxHistoryActionLength
                    ? String(entry.action.prefix(maxHistoryActionLength)) + "..."
                    : entry.action
                return "\(number). \(action) -> \(entry.result)"
            }
            if skipped > 0 {
                let answers = history.prefix(skipped).enumerated().filter { $0.element.result.hasPrefix(userAnswered) }
                if answers.isEmpty {
                    lines.append("(\(skipped) earlier steps not shown)")
                } else {
                    lines.append("(\(skipped) earlier steps not shown, but for the user's answers among them)")
                    lines += answers.map { line($0.offset + 1, $0.element) }
                }
            }
            for (offset, entry) in shown.enumerated() {
                lines.append(line(skipped + offset + 1, entry))
            }
        }
        lines.append("")
        if let note {
            lines.append(note)
        }
        lines.append("The screenshot shows the screen now. Reply with exactly one JSON object.")
        return lines.joined(separator: "\n")
    }

    /// The note of the step after a `type` with a target whose rest was not sent. The check also says no to some
    /// fields that hold the text, so the note tells the model how to go on without typing the text again.
    static func restNotSent(target: String, rest: String) -> String {
        "You asked to type into \"\(target)\". The text up to its first line break was typed, but a check could not "
            + "confirm that the screenshot shows it in that element, so the rest was not sent: \(jsonString(rest)). "
            + "If the screenshot shows the text in the right field, send the rest with a type without target. Do "
            + "not type the text again."
    }

    /// Why the decider did not send the rest of a reply.
    enum Dropped {
        case stepNotOk
        case screenChanged
        case notVisible(String)
        case noLocation(String, why: String)
        case textCheck
        case findEnded

        var text: String {
            switch self {
            case .stepNotOk: "the step before did not end ok"
            case .screenChanged:
                "the screen changed since your reply, so their coordinates would point at a screen you did not see"
            case let .notVisible(target): "the target \(PromptText.jsonString(target)) is not on the screen"
            case let .noLocation(target, why):
                "the target \(PromptText.jsonString(target)) gave no usable location (\(why))"
            case .textCheck: "the text check failed"
            case .findEnded: "the find ended without its words"
            }
        }
    }

    /// The note after the decider stopped sending a reply: `lead` says what ended, `actions` (compact JSON) lists
    /// what was not sent, and `reason` says why.
    static func dropped(_ actions: [String], because reason: Dropped, after lead: String? = nil) -> String {
        var parts = lead.map { [$0] } ?? []
        if !actions.isEmpty {
            parts.append(
                "These actions of your last reply were not sent, because \(reason.text): "
                    + actions.joined(separator: ", ") + ".")
        }
        parts.append("Decide again from the screenshot.")
        return parts.joined(separator: " ")
    }

    /// What a `find` did when the screen shows its words and nothing of its reply follows.
    static func findShown(_ words: String, swipes: Int) -> String {
        swipes == 0
            ? "The screen shows \(jsonString(words)) already, so find needed no swipe. Act on it."
            : "The screen now shows \(jsonString(words)), after \(count(swipes, "swipe")) of your find. Act on it."
    }

    /// How a `find` ended without its words.
    static func findEnded(_ words: String, swipes: Int, why: String) -> String {
        "Your find for \(jsonString(words)) ended without the words after \(count(swipes, "swipe")): \(why)."
    }

    private static func count(_ n: Int, _ noun: String) -> String {
        n == 1 ? "1 \(noun)" : "\(n) \(noun)s"
    }

    /// The names as JSON strings, joined by ", ". A name is text that a model wrote in an earlier step or run, so a
    /// quote or a line break in it stays inside its string.
    private static func quoted(_ names: [String]) -> String {
        names.map(jsonString).joined(separator: ", ")
    }

    private static func jsonString(_ text: String) -> String {
        let data = try! JSONSerialization.data(
            withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
}
