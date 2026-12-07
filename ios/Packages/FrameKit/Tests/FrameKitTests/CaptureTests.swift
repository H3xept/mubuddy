import Testing
@testable import FrameKit

@Suite struct CaptureThrottleTests {
    /// Feeds frames that arrive every `interval` for `duration` and returns how many the throttle keeps.
    private func kept(every interval: Duration, for duration: Duration, fpsCap: Double) -> Int {
        var throttle = CaptureThrottle()
        let start = ContinuousClock.now
        var count = 0
        var offset = Duration.zero
        while offset < duration {
            if throttle.keep(at: start + offset, fpsCap: fpsCap) { count += 1 }
            offset += interval
        }
        return count
    }

    @Test func a60HzScreenIsCutToTheCap() {
        let frame = Duration.nanoseconds(16_666_667)
        #expect(kept(every: frame, for: .seconds(2), fpsCap: 5) == 10)
        #expect(kept(every: frame, for: .seconds(2), fpsCap: 30) == 60)
        #expect(kept(every: frame, for: .seconds(2), fpsCap: 1) == 2)
    }

    @Test func framesSlowerThanTheCapAreAllKept() {
        #expect(kept(every: .milliseconds(500), for: .seconds(3), fpsCap: 5) == 6)
    }

    /// Found on the iPhone: its 30 frames per second arrive a little early or late, and a throttle that
    /// measures from the last kept frame then drops every early frame.
    @Test func aSourceAtTheCapLosesAtMostOneFrameWhenItsFramesArriveEarlyOrLate() {
        var throttle = CaptureThrottle()
        let start = ContinuousClock.now
        let kept = (0..<60).count { frame in
            let jitter = Duration.milliseconds(frame.isMultiple(of: 2) ? 1 : -1)
            return throttle.keep(at: start + .nanoseconds(33_333_334) * frame + jitter, fpsCap: 30)
        }
        #expect(kept >= 59)
    }

    @Test func aCapThatIsNoFractionOfTheSourceRateIsReachedOnAverage() {
        // 30 frames per second for 3 s at a cap of 20: gaps of two frames and one frame alternate.
        #expect(kept(every: .nanoseconds(33_333_334), for: .seconds(3), fpsCap: 20) == 60)
    }

    @Test func aPauseSavesUpNoMoreThanOneFrame() {
        var throttle = CaptureThrottle()
        let start = ContinuousClock.now
        _ = throttle.keep(at: start, fpsCap: 5)
        // The screen is still for 10 s, then delivers 30 frames per second for 1 s.
        let kept = (0..<30).count { throttle.keep(at: start + .seconds(10) + .nanoseconds(33_333_334) * $0, fpsCap: 5) }
        #expect(kept == 6)
    }

    @Test func aFrameJustInsideTheIntervalIsDroppedAndOneAtTheIntervalIsKept() {
        var throttle = CaptureThrottle()
        let start = ContinuousClock.now
        let kept = [0, 199, 200].map { throttle.keep(at: start + .milliseconds($0), fpsCap: 5) }
        #expect(kept == [true, false, true])
    }

    @Test func aNewCapAppliesToTheNextFrame() {
        var throttle = CaptureThrottle()
        let start = ContinuousClock.now
        let kept = [(0, 5.0), (50, 30.0), (150, 5.0)].map { throttle.keep(at: start + .milliseconds($0.0), fpsCap: $0.1) }
        #expect(kept == [true, true, false])
    }
}

@Suite struct CaptureSizeTests {
    @Test func theLongSideIsScaledToMaxEdge() {
        // iPhone 16: 1179×2556.
        #expect(CaptureSize(width: 1179, height: 2556).scaled(maxEdge: 1280) == CaptureSize(width: 590, height: 1280))
        #expect(CaptureSize(width: 2556, height: 1179).scaled(maxEdge: 1280) == CaptureSize(width: 1280, height: 590))
        #expect(CaptureSize(width: 1179, height: 2556).scaled(maxEdge: 320) == CaptureSize(width: 148, height: 320))
    }

    @Test func aSmallFrameIsNotEnlarged() {
        #expect(CaptureSize(width: 640, height: 1136).scaled(maxEdge: 1280) == CaptureSize(width: 640, height: 1136))
    }

    @Test func oddSidesBecomeEvenWithoutGrowing() {
        #expect(CaptureSize(width: 1179, height: 2556).scaled(maxEdge: 2560) == CaptureSize(width: 1178, height: 2556))
        #expect(CaptureSize(width: 887, height: 1921).scaled(maxEdge: 1281) == CaptureSize(width: 590, height: 1280))
    }

    @Test func aQuarterTurnSwapsTheSides() {
        let size = CaptureSize(width: 590, height: 1280)
        #expect(size.rotated(quarterTurns: 1) == CaptureSize(width: 1280, height: 590))
        #expect(size.rotated(quarterTurns: 3) == CaptureSize(width: 1280, height: 590))
        #expect(size.rotated(quarterTurns: 0) == size)
        #expect(size.rotated(quarterTurns: 2) == size)
    }
}

@Suite struct CaptureOrientationTests {
    @Test func replayKitValuesMapToTheFourOrientations() {
        // CGImagePropertyOrientation: 1 up, 3 down, 6 right, 8 left; 2, 4, 5, 7 are their mirrored forms.
        let mapped = (1...8).map { FrameOrientation(replayKitValue: $0) }
        #expect(mapped == [.up, .up, .down, .down, .left, .right, .right, .left])
        #expect(FrameOrientation(replayKitValue: 0) == .up)
        #expect(FrameOrientation(replayKitValue: 99) == .up)
    }

    /// The landscape values come from frames of a real iPhone, not from the EXIF meaning of the names:
    /// with the top of the phone to the left, ReplayKit reported `right`, and one clockwise turn gave an upside-down picture.
    @Test func eachOrientationTurnsUprightAsObservedOnTheIPhone() {
        #expect(FrameOrientation.up.clockwiseQuarterTurnsToUpright == 0)
        #expect(FrameOrientation.left.clockwiseQuarterTurnsToUpright == 1)
        #expect(FrameOrientation.down.clockwiseQuarterTurnsToUpright == 2)
        #expect(FrameOrientation.right.clockwiseQuarterTurnsToUpright == 3)
    }
}
