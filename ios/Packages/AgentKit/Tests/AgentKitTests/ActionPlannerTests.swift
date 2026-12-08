import Testing

@testable import AgentKit

struct ActionPlannerTests {
    @Test(arguments: [(0, 0), (500, 16384), (1000, 32767), (1, 33), (999, 32734)])
    func mapsCoordinatesToBoardUnits(v: Int, units: Int) {
        #expect(ActionPlanner.boardUnits(v) == units)
    }

    @Test(arguments: [
        (AgentAction.tap(x: 0, y: 1000), [PlanStep.command("tap 0 32767")]),
        (.tap(x: 500, y: 500), [.command("tap 16384 16384")]),
        (.longpress(x: 500, y: 0, ms: 800), [.command("longpress 16384 0 800")]),
        (.drag(x1: 500, y1: 800, x2: 500, y2: 200, ms: 400), [.command("drag 16384 26214 16384 6553 400")]),
        (.key(combo: "cmd+space"), [.command("key cmd+space")]),
        (.home, [.command("home")]),
        (.wait(ms: 1500), [.pause(milliseconds: 1500)]),
        (.done(summary: "Wi-Fi is on."), []),
        (.askUser(question: "Which network?"), []),
        (.giveUp(reason: "No Camera app"), []),
        (.swipe(.up), [.command("drag 16384 24575 16384 8192 400")]),
        (.swipe(.down), [.command("drag 16384 8192 16384 24575 400")]),
        (.swipe(.left), [.command("drag 24575 16384 8192 16384 400")]),
        (.swipe(.right), [.command("drag 8192 16384 24575 16384 400")]),
    ])
    func plansSingleStepActions(action: AgentAction, steps: [PlanStep]) {
        #expect(ActionPlanner.steps(for: action) == steps)
    }

    @Test func typesShortASCII() {
        #expect(ActionPlanner.steps(for: .type(text: "Hello, world! 42")) == [.command("type Hello, world! 42")])
    }

    @Test func keepsTabsAndTrailingSpacesInType() {
        #expect(ActionPlanner.steps(for: .type(text: "a\tb  ")) == [.command("type a\tb  ")])
    }

    @Test func sendsLeadingSpacesAsKeySpace() {
        #expect(ActionPlanner.steps(for: .type(text: "  hi there")) == [
            .command("key space"), .command("key space"), .command("type hi there"),
        ])
        #expect(ActionPlanner.steps(for: .type(text: " ")) == [.command("key space")])
    }

    @Test func chunksLongASCIIAt200BytesWithLeadingSpaceHandling() {
        let a = String(repeating: "a", count: 200)
        let b = String(repeating: "b", count: 199)
        let c = String(repeating: "c", count: 50)
        let text = a + " " + b + c
        #expect(text.utf8.count == 450)

        let steps = ActionPlanner.steps(for: .type(text: text))

        #expect(steps == [
            .command("type " + a),
            .command("key space"),
            .command("type " + b),
            .command("type " + c),
        ])
        for case let .command(line) in steps {
            #expect(line.utf8.count <= 255)
        }
    }

    @Test func turnsNewlinesIntoReturn() {
        #expect(ActionPlanner.steps(for: .type(text: "\nfirst\nsecond\n\n third\n")) == [
            .command("key return"),
            .command("type first"),
            .command("key return"),
            .command("type second"),
            .command("key return"),
            .command("key return"),
            .command("key space"),
            .command("type third"),
            .command("key return"),
        ])
    }

    @Test(arguments: ["Café au lait\nplease", "On my way 🚗", "你好", "carriage\r\nreturn"])
    func sendsNonASCIIThroughTheClipboard(text: String) {
        #expect(ActionPlanner.steps(for: .type(text: text)) == [.paste(text), .command("key cmd+v")])
    }

    @Test func expandsOpenApp() {
        #expect(ActionPlanner.steps(for: .openApp(name: "App Store")) == [
            .command("home"),
            .pause(milliseconds: 1000),
            .command("key cmd+space"),
            .pause(milliseconds: 600),
            .command("type App Store"),
            .pause(milliseconds: 400),
            .command("key return"),
        ])
    }

    @Test func opensNonASCIIAppNameThroughTheClipboard() {
        #expect(ActionPlanner.steps(for: .openApp(name: "微信")) == [
            .command("home"),
            .pause(milliseconds: 1000),
            .command("key cmd+space"),
            .pause(milliseconds: 600),
            .paste("微信"),
            .command("key cmd+v"),
            .pause(milliseconds: 400),
            .command("key return"),
        ])
    }
}
