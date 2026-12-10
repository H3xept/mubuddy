import Foundation
import Testing

@testable import AgentKit

struct VisionScreenReaderTests {
    /// Vision's first read of a program took 26 s on the Mac: `open_app` and `find` must not wait for it.
    @Test func aReadThatIsNotDoneAfterTheLimitThrows() async {
        await #expect(throws: PhoneError.self) {
            try await VisionScreenReader.offPool(limit: .milliseconds(50)) {
                Thread.sleep(forTimeInterval: 0.5)
                return 1
            }
        }
    }

    @Test func aReadWithinTheLimitGivesItsResult() async throws {
        #expect(try await VisionScreenReader.offPool(limit: .seconds(5)) { 1 } == 1)
    }

    /// The warm-up builds the whole model only when its picture holds text that Vision reads.
    @Test func theWarmUpPictureHoldsAWordThatVisionReads() throws {
        let word = try #require(VisionScreenReader.drawnWord())
        #expect(try VisionScreenReader.read(word).map(\.text) == ["Settings"])
    }
}
