import Foundation
import ImageIO
import Testing

@testable import AgentKit

struct ScreenshotTests {
    func pixelSize(of jpeg: Data) throws -> (Int, Int) {
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        return (properties[kCGImagePropertyPixelWidth] as! Int, properties[kCGImagePropertyPixelHeight] as! Int)
    }

    @Test(arguments: [(590, 1280, 472, 1024), (2000, 1000, 1024, 512)])
    func fittedShrinksTheLongSide(width: Int, height: Int, fittedWidth: Int, fittedHeight: Int) throws {
        let fitted = try makeScreenshot(width: width, height: height).fitted(maxSide: 1024, quality: 0.6)
        #expect((fitted.width, fitted.height) == (fittedWidth, fittedHeight))
        #expect(try pixelSize(of: fitted.jpeg) == (fittedWidth, fittedHeight))
    }

    @Test func fittedKeepsAScreenshotThatFits() throws {
        let screen = try makeScreenshot(width: 1024, height: 500)
        #expect(try screen.fitted(maxSide: 1024, quality: 0.6) == screen)
    }

    @Test func fittedRejectsBytesThatAreNoImage() {
        #expect(throws: PhoneError.self) {
            try Screenshot(jpeg: Data("not an image".utf8), width: 2000, height: 1000).fitted(maxSide: 1024, quality: 0.6)
        }
    }
}

struct AgentDecisionTests {
    @Test(arguments: [
        (AgentAction.drag(x1: 500, y1: 800, x2: 500, y2: 200, ms: 400), "Drag up"),
        (.drag(x1: 500, y1: 200, x2: 520, y2: 800, ms: 400), "Drag down"),
        (.drag(x1: 900, y1: 500, x2: 100, y2: 520, ms: 400), "Drag left"),
        (.swipe(.up), "Swipe up"),
        (.swipe(.right), "Swipe right"),
        (.giveUp(reason: "No Camera app"), "Give up"),
        (.wait(ms: 1500), "Wait 1.5 s"),
        (.openApp(name: "Settings"), "Open Settings"),
        (.key(combo: "cmd+space"), "Press cmd+space"),
        (.type(text: "hello"), #"Type "hello""#),
        (.type(text: "first line\nsecond line\r\nand a third line that is longer than forty characters\n"),
         #"Type "first line⏎second line⏎and a third line that is longer than forty characters⏎""#),
    ])
    func titleNamesTheAction(action: AgentAction, title: String) {
        #expect(AgentDecision(action: action).title == title)
    }

    @Test func aGroundedTapIsTitledByItsTarget() {
        let grounding = Grounding(target: "the Wi-Fi row", confidence: 0.9, box: nil)
        #expect(AgentDecision(action: .tap(x: 1, y: 2), grounding: grounding).title == #"Tap "the Wi-Fi row""#)
        let long = Grounding(target: "the blue Send button at the bottom right of the message field", confidence: 0.9, box: nil)
        #expect(AgentDecision(action: .tap(x: 1, y: 2), grounding: long).title
            == #"Tap "the blue Send button at the bottom right of the message field""#)
    }
}

struct RunRecorderTests {
    @Test func writesOneLineAndOneScreenshotPerStepAndTheEnd() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "RunRecorderTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let recorder = try RunRecorder(directory: directory, info: ["goal": "Turn on Wi-Fi", "method": "modelWithJev"])
        let grounding = Grounding(target: "the Wi-Fi row", confidence: 0.93, box: [40, 280, 960, 320])
        let screen = Screenshot(jpeg: Data([0xFF, 0xD8]), width: 590, height: 1280)
        try recorder.record(StepRecord(
            index: 1, screen: screen,
            decision: .act(AgentDecision(action: .tap(x: 500, y: 300), grounding: grounding, note: "Total 12 €")),
            result: "ok", decideSeconds: 1.2345, actSeconds: 0.5))
        try recorder.record(StepRecord(
            index: 2, screen: screen, decision: .skip(HistoryEntry(action: "oops", result: "parse error: x")),
            result: "parse error: x", decideSeconds: 1, actSeconds: 0))
        try recorder.finish(.stopped(.stepLimit(2)))

        #expect(try Data(contentsOf: directory.appending(path: "001.jpg")) == screen.jpeg)
        let lines = try String(contentsOf: directory.appending(path: "steps.jsonl"), encoding: .utf8)
            .split(separator: "\n").map { try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any] }
        #expect(lines.count == 2)
        let action = try #require(lines[0]["action"] as? [String: Any])
        #expect(action["x"] as? Int == 500)
        #expect(action["target"] as? String == "the Wi-Fi row")
        #expect(action["note"] as? String == "Total 12 €")
        #expect((lines[0]["grounding"] as? [String: Any])?["box"] as? [Int] == [40, 280, 960, 320])
        #expect(lines[0]["decide_s"] as? Double == 1.235)
        #expect(lines[1]["action"] as? String == "oops")
        #expect(lines[1]["screen"] as? String == "002.jpg")

        let run = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appending(path: "run.json")))
            as! [String: String]
        #expect(run["goal"] == "Turn on Wi-Fi")
        #expect(run["end"] == "stopped")
        #expect(run["text"] == StopReason.stepLimit(2).text)
        #expect(run["reason"] == "step_limit")
    }
}
