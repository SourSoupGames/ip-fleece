import XCTest
@testable import Recorder

/// Idle Bloom's timing (DESIGN §6). Pure functions only.
final class IdleBloomTests: XCTestCase {
    func testNothingForTenSecondsThenGrowsAndHolds() {
        XCTAssertEqual(IdleBloom.level(elapsed: 0), 0)
        XCTAssertEqual(IdleBloom.level(elapsed: 10), 0)
        XCTAssertEqual(IdleBloom.level(elapsed: 120), 1, accuracy: 1e-9)
        XCTAssertEqual(IdleBloom.level(elapsed: 3600), 1, "holds once grown; never keeps growing")
        var previous = 0.0
        for second in stride(from: 0.0, through: 130, by: 1) {
            let level = IdleBloom.level(elapsed: second)
            XCTAssertGreaterThanOrEqual(level, previous)
            previous = level
        }
    }

    /// Floating things roam further as the bloom matures, and the leash only pulls once they pass it.
    func testLeashHoldsThingsNearHome() {
        XCTAssertLessThan(IdleBloom.reach(drift: 0), IdleBloom.reach(drift: 1))
        XCTAssertLessThanOrEqual(IdleBloom.reach(drift: 5), 10, "a few points at most, so rows never cross")
        XCTAssertEqual(IdleBloom.leash(CGVector(dx: 10, dy: 0), reach: 20), .zero)
        let pull = IdleBloom.leash(CGVector(dx: 0, dy: 50), reach: 20)
        XCTAssertEqual(pull.dx, 0)
        XCTAssertLessThan(pull.dy, 0, "pulls back towards home")
    }

    func testStagesArriveInTurn() {
        XCTAssertEqual(IdleBloom.stage(0.2, from: 0.3, to: 1), 0)
        XCTAssertEqual(IdleBloom.stage(1, from: 0.3, to: 1), 1)
        XCTAssertEqual(IdleBloom.stage(0.65, from: 0.3, to: 1), 0.5, accuracy: 1e-9)
    }
}

/// Recording growth's timing (DESIGN §5).
final class RecordingGrowthTests: XCTestCase {
    func testQuietStartThenGrowsWithActiveTimeAndHolds() {
        XCTAssertEqual(RecordingGrowth.level(elapsed: 0), 0)
        XCTAssertEqual(RecordingGrowth.level(elapsed: 8), 0)
        XCTAssertGreaterThan(RecordingGrowth.level(elapsed: 30), 0)
        XCTAssertLessThan(RecordingGrowth.level(elapsed: 30), RecordingGrowth.level(elapsed: 90))
        XCTAssertEqual(RecordingGrowth.level(elapsed: 120), 1, accuracy: 1e-9)
        XCTAssertEqual(RecordingGrowth.level(elapsed: 7200), 1)
    }
}
