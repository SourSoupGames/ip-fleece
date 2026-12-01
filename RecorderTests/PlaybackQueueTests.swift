import XCTest
@testable import Recorder

/// Deterministic generator so shuffles are reproducible.
private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

final class PlaybackQueueTests: XCTestCase {
    private let items = (0..<6).map {
        PlaybackItem(id: UUID(), url: URL(fileURLWithPath: "/tmp/\($0).m4a"), title: "\($0)")
    }

    private func modes(continuous: Bool = true, shuffle: Bool = false, repeatMode: RepeatMode = .off) -> PlaybackModes {
        var modes = PlaybackModes()
        modes.setContinuous(continuous)
        modes.setRepeat(repeatMode)
        modes.setShuffle(shuffle)
        return modes
    }

    private func queue(start: Int = 0, _ modes: PlaybackModes, seed: UInt64 = 1) -> PlaybackQueue<SplitMix64> {
        PlaybackQueue(items: items, startingAt: items[start], modes: modes, generator: SplitMix64(state: seed))
    }

    /// Titles of the current track then every track `next()` reaches, up to `limit`.
    private func titles(_ queue: inout PlaybackQueue<SplitMix64>, limit: Int) -> [String] {
        var result = [queue.current?.title ?? "nil"]
        while result.count < limit, let item = queue.next() {
            result.append(item.title)
        }
        return result
    }

    // MARK: - Order

    func testSortOrderStartsAtTheSelectedItemAndStopsAtTheEnd() {
        var q = queue(start: 3, modes())
        XCTAssertEqual(titles(&q, limit: 10), ["3", "4", "5"])
        XCTAssertNil(q.next())
        XCTAssertNil(q.advanceAfterCompletion())
    }

    func testShuffleHasNoRepeatsWithinACycleAndStartsWithTheSelectedItem() {
        for seed in 1...50 as ClosedRange<UInt64> {
            var q = queue(start: 2, modes(shuffle: true), seed: seed)
            let cycle = titles(&q, limit: 20)
            XCTAssertEqual(cycle.first, "2")
            XCTAssertEqual(cycle.count, 6)
            XCTAssertEqual(Set(cycle).count, 6)
            XCTAssertNil(q.next(), "repeat off: the queue ends after one cycle")
        }
    }

    func testRepeatAllReshufflesAndTheLastTrackIsNotFirst() {
        for seed in 1...50 as ClosedRange<UInt64> {
            var q = queue(modes(shuffle: true, repeatMode: .all), seed: seed)
            let first = titles(&q, limit: 6)
            var second: [String] = []
            for _ in 0..<6 {
                guard let item = q.advanceAfterCompletion() else { return XCTFail("repeat-all never ends") }
                second.append(item.title)
            }
            XCTAssertNotEqual(second.first, first.last)
            XCTAssertEqual(Set(second).count, 6)
        }
    }

    func testRepeatAllWrapsInSortOrder() {
        var q = queue(start: 4, modes(repeatMode: .all))
        XCTAssertEqual(q.next()?.title, "5")
        XCTAssertEqual(q.next()?.title, "0")
    }

    // MARK: - Continuous and repeat

    func testContinuousOffStopsAtTheEndOfTheTrackButNextStillWorks() {
        var q = queue(start: 1, modes(continuous: false))
        XCTAssertNil(q.advanceAfterCompletion())
        XCTAssertEqual(q.current?.title, "1")
        XCTAssertEqual(q.next()?.title, "2")
    }

    func testContinuousOnAdvancesOnCompletion() {
        var q = queue(modes())
        XCTAssertEqual(q.advanceAfterCompletion()?.title, "1")
    }

    func testRepeatOneReplaysOnCompletionButNextAndPreviousMove() {
        var q = queue(start: 2, modes(continuous: false, repeatMode: .one))
        XCTAssertEqual(q.advanceAfterCompletion()?.title, "2")
        XCTAssertEqual(q.advanceAfterCompletion()?.title, "2")
        XCTAssertEqual(q.next()?.title, "3")
        XCTAssertEqual(q.previous(elapsed: 0)?.title, "2")
    }

    func testModeLinks() {
        var m = PlaybackModes()
        m.setContinuous(false)
        m.setShuffle(true)
        XCTAssertTrue(m.continuous, "shuffle on turns continuous on")

        m.setRepeat(.all)
        m.setContinuous(false)
        XCTAssertFalse(m.shuffle, "continuous off turns shuffle off")
        XCTAssertEqual(m.repeatMode, .off, "continuous off clears repeat-all")

        m.setRepeat(.one)
        m.setContinuous(false)
        XCTAssertEqual(m.repeatMode, .one, "continuous off leaves repeat-one")

        m.setRepeat(.all)
        XCTAssertTrue(m.continuous, "repeat-all turns continuous on")
    }

    func testTogglingShuffleKeepsTheCurrentTrack() {
        var q = queue(start: 3, modes())
        var shuffled = q.modes
        shuffled.setShuffle(true)
        q.apply(shuffled)
        XCTAssertEqual(q.current?.title, "3")
        XCTAssertEqual(Set(q.order).count, 6)

        var plain = q.modes
        plain.setShuffle(false)
        q.apply(plain)
        XCTAssertEqual(q.current?.title, "3")
        XCTAssertEqual(q.next()?.title, "4", "shuffle off returns to sort order after the current track")
    }

    // MARK: - Previous

    func testPreviousRestartsAfterThreeSecondsOtherwiseGoesBack() {
        var q = queue(start: 3, modes())
        XCTAssertEqual(q.previous(elapsed: 3.5)?.title, "3")
        XCTAssertEqual(q.previous(elapsed: 3.0)?.title, "2")
        XCTAssertEqual(q.previous(elapsed: 0.5)?.title, "1")
    }

    func testPreviousDoesNotWrapWithoutRepeat() {
        var q = queue(start: 0, modes())
        XCTAssertEqual(q.previous(elapsed: 0)?.title, "0")
    }

    func testPreviousWrapsWithRepeatAll() {
        var q = queue(start: 0, modes(repeatMode: .all))
        XCTAssertEqual(q.previous(elapsed: 0)?.title, "5")
    }

    // MARK: - Unplayable items and library changes

    func testDropCurrentSkipsToTheNextItem() {
        var q = queue(start: 1, modes())
        XCTAssertEqual(q.dropCurrent()?.title, "2")
        XCTAssertEqual(q.items.count, 5)
    }

    func testDroppingEveryItemEndsEvenWithRepeat() {
        for mode in [RepeatMode.all, .one] {
            var q = queue(modes(shuffle: true, repeatMode: mode))
            var drops = 0
            while q.dropCurrent() != nil {
                drops += 1
                XCTAssertLessThan(drops, 10, "must not loop over failing items")
            }
            XCTAssertTrue(q.items.isEmpty)
            XCTAssertEqual(drops, 5)
        }
    }

    func testRemoveKeepsTheCurrentTrackAndRenameUpdatesInPlace() {
        var q = queue(start: 3, modes())
        q.remove(id: items[1].id)
        XCTAssertEqual(q.current?.title, "3")
        var renamed = items[4]
        renamed.title = "Honeycombs"
        q.rename(renamed)
        XCTAssertEqual(q.next()?.title, "Honeycombs")
    }
}
