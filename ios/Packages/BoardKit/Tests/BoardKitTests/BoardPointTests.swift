import Testing
import BoardKit

@Suite struct BoardPointTests {
    /// A point off the diagonal, so that a swapped axis shows.
    @Test func fractionsKeepTheirAxes() {
        #expect(BoardPoint(fractionX: 0.25, fractionY: 0.1) == BoardPoint(x: 8192, y: 3277))
    }

    @Test func centreMatchesTheProtocolExample() {
        #expect(BoardPoint(fractionX: 0.5, fractionY: 0.5) == BoardPoint(x: 16384, y: 16384))
    }

    @Test func fractionsOutsideThePictureAreClamped() {
        #expect(BoardPoint(fractionX: -0.01, fractionY: 1.01) == BoardPoint(x: 0, y: 32767))
    }
}
