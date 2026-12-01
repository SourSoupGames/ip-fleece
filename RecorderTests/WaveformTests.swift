import XCTest
@testable import Recorder

/// The connected waveform's history (SPEC §3, DESIGN §7). Pure logic: no drawing, no audio.
final class WaveformTests: XCTestCase {
    private let step = 0.05

    func testQuietRoomStaysFlatAndLoudFillsTheZone() {
        XCTAssertEqual(LobeHistory.height(forMeter: 0.1), 0)
        XCTAssertEqual(LobeHistory.height(forMeter: 1), 1)
        XCTAssertEqual(LobeHistory.height(forMeter: .nan), 0)
    }

    func testAttackIsQuickAndReleaseIsSlow() {
        var history = LobeHistory()
        history.add(1, at: 0)
        let afterAttack = history.envelope
        XCTAssertGreaterThan(afterAttack, 0.5)
        history.add(0, at: step)
        XCTAssertGreaterThan(history.envelope, afterAttack * 0.8, "one quiet sample shouldn't collapse the lobe")
    }

    func testSamplesWithinAWindowShareOneLobeAndKeepItsPeak() {
        var history = LobeHistory()
        var time = 0.0
        history.add(1, at: time)
        let peak = history.lobes[0].level
        while time + step < LobeHistory.lobeDuration {
            time += step
            history.add(0, at: time)
        }
        XCTAssertEqual(history.lobes.count, 1)
        XCTAssertEqual(history.lobes[0].level, peak)

        history.add(0, at: LobeHistory.lobeDuration)
        XCTAssertEqual(history.lobes.count, 2)
    }

    func testBufferIsBounded() {
        var history = LobeHistory()
        for index in 0..<2000 {
            history.add(0.8, at: Double(index) * step)
        }
        XCTAssertEqual(history.lobes.count, LobeHistory.capacity)
    }

    func testAGapRestartsTheClockInsteadOfFastForwarding() {
        var history = LobeHistory()
        history.add(0.8, at: 0)
        history.add(0.8, at: 60)
        XCTAssertEqual(history.lobes.count, 2)
        XCTAssertEqual(history.newestStart, 60)
        XCTAssertEqual(history.progress(at: 60), 0)
    }

    func testEmptyHistoryIsAStillRestingEdge() {
        let history = LobeHistory()
        XCTAssertEqual(history.progress(at: 123), 1)
        let lobes = history.layout(width: 300, progress: 1)
        XCTAssertEqual(lobes.count, LobeHistory.visibleLobes + 2)
        XCTAssertTrue(lobes.allSatisfy { $0.height >= 0.1 && $0.height < 0.2 })
        XCTAssertEqual(lobes, history.layout(width: 300, progress: 1), "the same input always gives the same shape")
    }

    func testALobeKeepsItsShapeAsItScrolls() {
        var history = LobeHistory()
        history.add(0.9, at: 0)
        let start = history.layout(width: 300, progress: 0)
        let later = history.layout(width: 300, progress: 0.5)
        XCTAssertEqual(start[0].halfWidth, later[0].halfWidth)
        XCTAssertEqual(start[0].height, later[0].height)
        XCTAssertLessThan(later[0].x, start[0].x, "lobes drift left")
    }

    func testSettlingScaleLowersLobesToRest() {
        var history = LobeHistory()
        history.add(1, at: 0)
        let full = history.layout(width: 300, progress: 0)[0].height
        let settled = history.layout(width: 300, progress: 0, scale: 0)[0].height
        XCTAssertGreaterThan(full, 0.5)
        XCTAssertLessThan(settled, 0.2)
    }

    func testResetReturnsToRestWithoutShiftingTheSwells() {
        var history = LobeHistory()
        history.add(1, at: 0)
        history.reset()
        XCTAssertTrue(history.lobes.isEmpty)
        XCTAssertTrue(history.isAtRest)
        XCTAssertEqual(history.progress(at: 5), 1)
    }
}
