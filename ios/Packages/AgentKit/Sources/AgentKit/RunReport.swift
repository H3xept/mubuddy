import Foundation
import ImageIO

/// A run log as one HTML page, to find the step where a run went wrong: the goal, the end, a table of the steps with
/// their outcomes, then each step with the screenshot that the model saw (the touch and the locator's box drawn on
/// it), the screenshot after the action, the decision, the result, and where its time went. The page needs no
/// network: it loads the screenshots from its own directory, so it works in the app and in a copy of the directory on
/// the Mac.
public enum RunReport {
    /// The report of one run, in the run directory.
    public static let fileName = "report.html"
    /// The list of runs, in the directory that holds them.
    public static let indexName = "index.html"

    /// Writes report.html into the run directory and returns its URL.
    @discardableResult
    public static func write(_ log: RunLog) throws -> URL {
        let url = log.directory.appending(path: fileName)
        try Data(html(log).utf8).write(to: url, options: .atomic)
        return url
    }

    /// Writes index.html into `root`, with a link to the report of each run in `logs`, and returns its URL.
    @discardableResult
    public static func writeIndex(_ logs: [RunLog], in root: URL) throws -> URL {
        let url = root.appending(path: indexName)
        try Data(indexHTML(logs).utf8).write(to: url, options: .atomic)
        return url
    }

    public static func html(_ log: RunLog) -> String {
        var page = head(title: "Run: \(log.goal)")
        page += "<header>\n<h1>\(escape(log.goal.isEmpty ? "No goal" : log.goal))</h1>\n"
        page += "<p class=\"end \(endClass(log.end))\"><strong>\(endTitle(log.end))</strong>"
        if let text = log.end?.text, !text.isEmpty { page += " \(escape(text))" }
        page += "</p>\n<dl class=\"info\">\n"
        if let started = log.started { page += item("Started", escape(dateText(started))) }
        for (key, value) in log.info.sorted(by: { $0.key < $1.key }) where key != "goal" {
            page += item(escape(key), escape(value))
        }
        page += item("Steps", "\(log.steps.count) in \(seconds(log.seconds))")
        page += item("Directory", escape(log.name))
        page += "</dl>\n<p class=\"counts\">\(counts(log.steps))</p>\n</header>\n"

        page += "<table class=\"steps\">\n<thead><tr><th>#</th><th>Action</th><th>Outcome</th><th>Result</th>"
        page += "<th>Decide</th><th>Act</th></tr></thead>\n<tbody>\n"
        for step in log.steps {
            page += "<tr class=\"\(step.outcome.rawValue)\"><td><a href=\"#step-\(step.index)\">\(step.index)</a></td>"
            page += "<td>\(escape(step.title ?? "No action"))</td><td>\(badge(step.outcome))</td>"
            page += "<td>\(escape(step.result))</td><td>\(seconds(step.decideSeconds))</td>"
            page += "<td>\(seconds(step.actSeconds))</td></tr>\n"
        }
        page += "</tbody>\n</table>\n"

        for (position, step) in log.steps.enumerated() {
            let next = position + 1 < log.steps.count ? log.steps[position + 1] : nil
            page += section(step, next: next, directory: log.directory)
        }
        if !log.endTrace.isEmpty {
            // The events of a decision that failed or was stopped: no step took them.
            page += "<section class=\"step\">\n<h2>After the last step</h2>\n<dl>\n"
            page += item("Trace", trace(log.endTrace)) + "</dl>\n</section>\n"
        }
        return page + "</body>\n</html>\n"
    }

    public static func indexHTML(_ logs: [RunLog]) -> String {
        var page = head(title: "Agent runs")
        page += "<header>\n<h1>Agent runs</h1>\n<p>\(logs.count == 1 ? "1 run" : "\(logs.count) runs"), newest first. "
        page += "Each run opens as its report.</p>\n</header>\n"
        page += "<table class=\"runs\">\n<thead><tr><th>Started</th><th>Goal</th><th>Method</th><th>End</th>"
        page += "<th>Steps</th><th>Outcomes</th></tr></thead>\n<tbody>\n"
        for log in logs {
            page += "<tr><td>\(log.started.map { escape(dateText($0)) } ?? "")</td>"
            page += "<td><a href=\"\(escape(pathComponent(log.name)))/\(fileName)\">"
            page += "\(escape(log.goal.isEmpty ? log.name : log.goal))</a></td>"
            page += "<td>\(escape(log.info["method"] ?? ""))</td>"
            page += "<td><span class=\"end \(endClass(log.end))\">\(endTitle(log.end))</span>"
            if let reason = log.end?.reason { page += " <code>\(escape(reason))</code>" }
            page += "</td><td>\(log.steps.count)</td><td>\(counts(log.steps))</td></tr>\n"
        }
        return page + "</tbody>\n</table>\n</body>\n</html>\n"
    }

    // MARK: Parts

    private static func section(_ step: RunLog.Step, next: RunLog.Step?, directory: URL) -> String {
        var html = "<section id=\"step-\(step.index)\" class=\"step \(step.outcome.rawValue)\">\n"
        html += "<h2>\(step.index). \(escape(step.title ?? "No action")) \(badge(step.outcome))</h2>\n"
        html += "<div class=\"screens\">\n"
        html += figure(step.screen, caption: "Seen by the model", marks: step, directory: directory)
        if let next {
            html += figure(next.screen, caption: "After the action: the screen of step \(next.index)", marks: nil,
                directory: directory)
        } else {
            html += "<figure class=\"none\"><figcaption>The run ended at this step: no later screenshot.</figcaption>"
            html += "</figure>\n"
        }
        html += "</div>\n<dl>\n"
        if let reason = step.reason, step.action != AgentAction.Kind.giveUp.rawValue {
            html += item("Reason", escape(reason))
        }
        if let target = step.target {
            var text = "“\(escape(target))”"
            if let confidence = step.confidence { text += ", visible \(String(format: "%.2f", confidence))" }
            if let box = step.box { text += ", box \(box.map(String.init).joined(separator: ", "))" }
            html += item("Target", text)
        }
        if step.action == nil {
            html += item("Model reply", "<pre>\(escape(step.actionText))</pre>")
        } else {
            html += item("Action", "<code>\(escape(step.actionText))</code>")
        }
        html += item("Result", escape(step.result))
        html += item(
            "Time", "decided in \(seconds(step.decideSeconds)), acted in \(seconds(step.actSeconds))")
        if !step.trace.isEmpty {
            html += item("Trace", trace(step.trace))
        }
        return html + "</dl>\n</section>\n"
    }

    /// One line per event.
    private static func trace(_ events: [TraceEvent]) -> String {
        "<pre>\(escape(events.map(\.text).joined(separator: "\n")))</pre>"
    }

    /// A screenshot, with the touch and the box of `marks` drawn over it in the screenshot's own pixels, so that a
    /// dot stays round.
    private static func figure(_ file: String, caption: String, marks: RunLog.Step?, directory: URL) -> String {
        var html = "<figure><div class=\"shot\"><img src=\"\(escape(pathComponent(file)))\" alt=\"\(escape(caption))\">"
        if let marks, let size = pixelSize(directory.appending(path: file)) {
            html += overlay(marks, width: size.width, height: size.height)
        }
        return html + "</div><figcaption>\(escape(caption))</figcaption></figure>\n"
    }

    private static func overlay(_ step: RunLog.Step, width: Int, height: Int) -> String {
        func x(_ value: Int) -> String { String(format: "%.1f", Double(value) * Double(width) / 1000) }
        func y(_ value: Int) -> String { String(format: "%.1f", Double(value) * Double(height) / 1000) }
        let line = String(format: "%.1f", Double(width) / 150)
        var svg = ""
        if let box = step.box {
            svg += "<rect class=\"box\" x=\"\(x(box[0]))\" y=\"\(y(box[1]))\" "
            svg += "width=\"\(x(box[2] - box[0]))\" height=\"\(y(box[3] - box[1]))\" stroke-width=\"\(line)\"/>"
        }
        if let end = step.touchEnd {
            if let start = step.touchStart {
                svg += "<line class=\"drag\" x1=\"\(x(start.x))\" y1=\"\(y(start.y))\" x2=\"\(x(end.x))\" "
                svg += "y2=\"\(y(end.y))\" stroke-width=\"\(line)\"/>"
            }
            let radius = String(format: "%.1f", Double(width) / 40)
            svg += "<circle class=\"touch\" cx=\"\(x(end.x))\" cy=\"\(y(end.y))\" r=\"\(radius)\" stroke-width=\"\(line)\"/>"
        }
        guard !svg.isEmpty else { return "" }
        return "<svg viewBox=\"0 0 \(width) \(height)\" aria-hidden=\"true\">\(svg)</svg>"
    }

    /// The pixel size from the image header, without decoding the image; nil when the file is missing.
    private static func pixelSize(_ url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
        else { return nil }
        return (width, height)
    }

    private static func counts(_ steps: [RunLog.Step]) -> String {
        StepOutcome.allCases.compactMap { outcome in
            let count = steps.count { $0.outcome == outcome }
            return count == 0 ? nil : "<span class=\"badge \(outcome.rawValue)\">\(count) \(outcome.title)</span>"
        }.joined(separator: " ")
    }

    private static func badge(_ outcome: StepOutcome) -> String {
        "<span class=\"badge \(outcome.rawValue)\">\(outcome.title)</span>"
    }

    private static func endTitle(_ end: RunLog.End?) -> String {
        guard let end else { return "Unfinished" }
        return end.isDone ? "Done" : "Stopped"
    }

    private static func endClass(_ end: RunLog.End?) -> String {
        guard let end else { return "unfinished" }
        if end.isDone { return "done" }
        return end.reason == StopReason.cancelled.code ? "cancelled" : "stopped"
    }

    private static func item(_ term: String, _ html: String) -> String {
        "<dt>\(term)</dt><dd>\(html)</dd>\n"
    }

    private static func seconds(_ value: Double) -> String {
        String(format: "%.2f s", value)
    }

    private static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    /// A file name as a relative URL.
    private static func pathComponent(_ name: String) -> String {
        name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/")))
            ?? name
    }

    /// Text as HTML: the goal, the model's replies and the results come from people and models.
    static func escape(_ text: String) -> String {
        var html = ""
        html.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "&": html += "&amp;"
            case "<": html += "&lt;"
            case ">": html += "&gt;"
            case "\"": html += "&quot;"
            case "'": html += "&#39;"
            default: html.append(character)
            }
        }
        return html
    }

    private static func head(title: String) -> String {
        """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(title))</title>
        <style>
        :root { color-scheme: light dark; --ok: #1a7f37; --unchanged: #b35900; --failed: #cf222e; --skipped: #6e7781;
          --done: #0969da; --line: rgba(128,128,128,.3); }
        body { font: 15px/1.45 -apple-system, system-ui, sans-serif; margin: 0 auto; padding: 16px; max-width: 1100px; }
        h1 { font-size: 1.4em; margin: 0 0 6px; } h2 { font-size: 1.1em; margin: 0 0 10px; }
        dl { display: grid; grid-template-columns: max-content 1fr; gap: 4px 12px; margin: 10px 0; }
        dt { color: gray; } dd { margin: 0; overflow-wrap: anywhere; }
        code, pre { font: 12px ui-monospace, Menlo, monospace; white-space: pre-wrap; overflow-wrap: anywhere; margin: 0; }
        table { border-collapse: collapse; width: 100%; margin: 12px 0 24px; }
        th, td { text-align: left; vertical-align: top; padding: 5px 8px; border-bottom: 1px solid var(--line); }
        .steps td:nth-last-child(-n+2) { white-space: nowrap; font-variant-numeric: tabular-nums; }
        /* On a phone the seconds stay in each step's section below the table. */
        @media (max-width: 600px) { .steps th:nth-last-child(-n+2), .steps td:nth-last-child(-n+2) { display: none; } }
        .badge { display: inline-block; padding: 1px 8px; border-radius: 10px; color: white; font-size: 12px;
          font-weight: 600; white-space: nowrap; background: var(--skipped); }
        .badge.ok { background: var(--ok); } .badge.unchanged { background: var(--unchanged); }
        .badge.failed { background: var(--failed); } .badge.done { background: var(--done); }
        .end.done { color: var(--ok); } .end.stopped { color: var(--failed); } .end.cancelled, .end.unfinished { color: gray; }
        .step { border-top: 1px solid var(--line); padding: 16px 0; scroll-margin-top: 8px; }
        .screens { display: flex; gap: 12px; flex-wrap: wrap; }
        figure { margin: 0; width: calc(50% - 6px); max-width: 300px; }
        figure.none { display: flex; align-items: center; color: gray; font-size: 13px; }
        figcaption { color: gray; font-size: 13px; margin-top: 4px; }
        .shot { position: relative; }
        .shot img { display: block; width: 100%; border-radius: 8px; border: 1px solid var(--line); }
        .shot svg { position: absolute; inset: 0; width: 100%; height: 100%; }
        .box { fill: none; stroke: #0969da; } .drag { stroke: #cf222e; stroke-linecap: round; }
        .touch { fill: rgba(207,34,46,.85); stroke: white; }
        </style>
        </head>
        <body>

        """
    }
}
