// All prompt wording lives in this file, so it can be tuned in one place.

enum PromptText {
    static let coordinatesSystem = system(.coordinates)
    static let targetSystem = system(.target)

    /// The two system prompts differ only where the model points: the paragraph on pointing, the fields of
    /// `tap` and `longpress`, and the example. Every other paragraph is shared.
    private static func system(_ pointing: Pointing) -> String {
        let c = ActionLimits.coordinate
        let lp = ActionLimits.longpressMs
        let dr = ActionLimits.dragMs
        let w = ActionLimits.waitMs
        let t = ActionLimits.textLength
        let coordinates = """
            x and y are integers from \(c.lowerBound) to \(c.upperBound) on the screenshot, whatever its pixel \
            size. (0, 0) is the top-left corner and (\(c.upperBound), \(c.upperBound)) is the bottom-right corner. \
            x grows to the right, y grows down.
            """
        let longpressMs = """
            ms is optional, \(lp.lowerBound) to \(lp.upperBound), default \(ActionLimits.longpressDefaultMs).
            """
        let pointingText, tap, longpress, example: String
        switch pointing {
        case .coordinates:
            pointingText = "Coordinates: \(coordinates) Aim at the center of the element you want."
            tap = """
                {"action": "tap", "x": X, "y": Y}
                  Tap a point.
                """
            longpress = """
                {"action": "longpress", "x": X, "y": Y, "ms": MS}
                  Touch and hold. \(longpressMs)
                """
            example = #"{"action": "tap", "x": 512, "y": 88, "reason": "Open the Wi-Fi row"}"#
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
            example = #"{"action": "tap", "target": "the Wi-Fi row", "reason": "Open the Wi-Fi settings"}"#
        }
        return """
            You operate an iPhone for the user. Each step you get the user's goal, the steps taken \
            so far with their results, and a screenshot of the screen now. You answer with the one \
            next action. A Bluetooth mouse and keyboard carry it out, then you get a new screenshot.

            \(pointingText)

            Actions:
            \(tap)
            \(longpress)
            {"action": "drag", "x1": X1, "y1": Y1, "x2": X2, "y2": Y2, "ms": MS}
              Press at (x1, y1), glide to (x2, y2) over ms, and lift. Drag up to scroll down. \
            ms is optional, \(dr.lowerBound) to \(dr.upperBound), default \(ActionLimits.dragDefaultMs).
            {"action": "type", "text": TEXT}
              Type \(t.lowerBound) to \(t.upperBound) characters into the focused text field. \
            Tap the field first. A "\\n" in the text presses Return.
            {"action": "key", "combo": COMBO}
              Press a key combo: zero or more modifiers and one key, joined by "+", no spaces. \
            Modifiers: cmd, ctrl, alt, shift. Keys: one character, or return, escape, backspace, \
            forwarddelete, tab, space, up, down, left, right, home, end, pageup, pagedown. \
            Examples: "return", "backspace", "cmd+a", "shift+tab".
            {"action": "home"}
              Go to the home screen.
            {"action": "open_app", "name": NAME}
              Open an app by its name through Spotlight.
            {"action": "wait", "ms": MS}
              Wait \(w.lowerBound) to \(w.upperBound) ms, e.g. while something loads.
            {"action": "done", "summary": TEXT}
              The goal is reached. Tell the user the result.
            {"action": "ask_user", "question": TEXT}
              Ask the user and pause. Use it when you need information only the user has, when \
            the goal is unclear, and always before a payment, a purchase, sending a message, \
            deleting data, or any other step that cannot be undone.

            Every action may also have "reason": one short sentence on why you take it.
            Example: \(example)

            Rules:
            - Reply with exactly one JSON object and nothing else: no prose, no code fence.
            - Base each action on the screenshot. If the last action did not change the screen as \
            expected, try something different instead of repeating it.
            - To find an app, prefer open_app.
            - HIDPhone is the agent's own app. If the screenshot shows it, leave it first (home) \
            and never act inside it.
            - If a step result is a parse error, send a corrected JSON object.
            """
    }

    /// Longest history action text, in characters. Longer text (e.g. a raw reply that failed
    /// to parse) is cut and ends in "...".
    static let maxHistoryActionLength = 300

    static func user(goal: String, history: [HistoryEntry], limit: Int) -> String {
        var lines = ["Goal: \(goal)", ""]
        let shown = history.suffix(max(limit, 0))
        if shown.isEmpty {
            lines.append("Steps so far: none. This is the first step.")
        } else {
            lines.append("Steps so far, oldest first:")
            let skipped = history.count - shown.count
            if skipped > 0 {
                lines.append("(\(skipped) earlier steps not shown)")
            }
            for (offset, entry) in shown.enumerated() {
                let action = entry.action.count > maxHistoryActionLength
                    ? String(entry.action.prefix(maxHistoryActionLength)) + "..."
                    : entry.action
                lines.append("\(skipped + offset + 1). \(action) -> \(entry.result)")
            }
        }
        lines.append("")
        lines.append("The screenshot shows the screen now. Reply with exactly one JSON object.")
        return lines.joined(separator: "\n")
    }
}
