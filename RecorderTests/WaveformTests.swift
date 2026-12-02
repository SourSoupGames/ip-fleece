import XCTest
@testable import Recorder

/// The connected waveform's motion (SPEC §3, DESIGN §7). Pure logic: no drawing, no audio.
final class WaveformTests: XCTestCase {
    private let frame = 1.0 / 60

    /// Every share at its maximum, so tests see the plain centre-weighted response.
    private func fullShares() -> BlobSimulator {
        BlobSimulator(random: { 1 })
    }

    /// Steps `seconds` of frames from `start`, with a constant input.
    @discardableResult
    private func run(_ simulator: BlobSimulator, from start: Double, seconds: Double,
                     input: (left: Double, right: Double)?, reduceMotion: Bool = false) -> Double {
        var time = start
        while time < start + seconds {
            time += frame
            simulator.step(to: time, input: input, reduceMotion: reduceMotion)
        }
        return time
    }

    private var middle: Int { BlobSimulator.lobeCount / 2 }

    func testQuietRoomStaysFlatAndLoudFillsTheZone() {
        XCTAssertEqual(BlobSimulator.height(forMeter: 0.3), 0)
        XCTAssertEqual(BlobSimulator.height(forMeter: 1), 1)
        XCTAssertEqual(BlobSimulator.height(forMeter: .nan), 0)
    }

    func testSilenceStaysAtRest() {
        let simulator = BlobSimulator()
        run(simulator, from: 0, seconds: 2, input: (0.2, 0.2))
        XCTAssertTrue(simulator.isAtRest)
    }

    func testLoudSoundSwellsTheMiddleMost() {
        let simulator = fullShares()
        run(simulator, from: 0, seconds: 1, input: (1, 1))
        let heights = simulator.lobes.map(\.height)
        XCTAssertGreaterThan(heights[middle], 0.8)
        XCTAssertGreaterThan(heights[middle], heights[0])
        XCTAssertGreaterThan(heights[middle], heights[BlobSimulator.lobeCount - 1])
    }

    func testLobesSettleOnceTheSoundStops() {
        let simulator = BlobSimulator()
        let loud = run(simulator, from: 0, seconds: 1, input: (1, 1))
        run(simulator, from: loud, seconds: 3, input: nil)
        XCTAssertTrue(simulator.isAtRest)
    }

    func testLeftChannelDrivesTheLeftLobes() {
        let simulator = fullShares()
        run(simulator, from: 0, seconds: 1, input: (1, 0))
        XCTAssertGreaterThan(simulator.lobes[0].height, 0.3)
        XCTAssertGreaterThan(simulator.lobes[1].height, 0.3)
        XCTAssertLessThan(abs(simulator.lobes[BlobSimulator.lobeCount - 1].height), 0.05)
    }

    func testSoundSpreadsOutFromTheMiddle() {
        let simulator = fullShares()
        run(simulator, from: 0, seconds: 0.08, input: (1, 1))
        XCTAssertGreaterThan(simulator.lobes[middle].height, simulator.lobes[0].height)
    }

    /// Lobes with the same centre weight still end up at different heights on a steady sound.
    func testLobesMoveSeparately() {
        let values: [Double] = [0.0, 1.0, 0.4, 0.9, 0.1, 0.7, 0.3, 0.8, 0.6, 0.2]
        var cursor = 0
        let simulator = BlobSimulator(random: {
            defer { cursor = (cursor + 1) % values.count }
            return values[cursor]
        })
        run(simulator, from: 0, seconds: 2, input: (1, 1))
        let pairs = [(1, 3), (0, BlobSimulator.lobeCount - 1)]
        XCTAssertTrue(pairs.contains { abs(simulator.lobes[$0.0].height - simulator.lobes[$0.1].height) > 0.05 })
    }

    func testAStalledFrameDoesNotExplode() {
        let simulator = BlobSimulator()
        simulator.step(to: 0, input: (1, 1), reduceMotion: false)
        simulator.step(to: 600, input: (1, 1), reduceMotion: false)
        XCTAssertTrue(simulator.lobes.allSatisfy { $0.height.isFinite && $0.height <= 1.3 })
    }

    func testReduceMotionDoesNotOvershoot() {
        let simulator = fullShares()
        var peak = 0.0
        var time = 0.0
        while time < 2 {
            time += frame
            simulator.step(to: time, input: (1, 1), reduceMotion: true)
            peak = max(peak, simulator.lobes.map(\.height).max() ?? 0)
        }
        XCTAssertLessThanOrEqual(peak, BlobSimulator.weight(middle) + 0.02)
    }

    func testLayoutIsStableAndSpansTheWidth() {
        let simulator = BlobSimulator()
        let lobes = simulator.layout(width: 360, reduceMotion: true)
        XCTAssertEqual(lobes.count, BlobSimulator.lobeCount)
        XCTAssertEqual(lobes, simulator.layout(width: 360, reduceMotion: true), "same state, same shape")
        XCTAssertTrue(lobes.allSatisfy { $0.x > 0 && $0.x < 360 && $0.height > 0 && $0.halfWidth > 0 })
    }

    func testPanelPathIsClosedAndInsideItsFrame() {
        let lobes = [FleecePanelShape.Lobe(x: 100, height: 1, halfWidth: 60),
                     FleecePanelShape.Lobe(x: 160, height: 1, halfWidth: 60)]
        let rect = CGRect(x: 0, y: 0, width: 360, height: 240)
        let bounds = FleecePanelShape(lobes: lobes, lobeHeight: 90).path(in: rect).boundingRect
        XCTAssertGreaterThanOrEqual(bounds.minY, -0.5, "merged lobes never rise above the lobe zone")
        XCTAssertLessThanOrEqual(bounds.maxY, 240.5)
    }

    /// Heads never rise above the zone, sit inside the panel when quiet, and keep a neck wide enough to
    /// survive the melt (no detached circles).
    func testHeadsStayAttachedAndInsideTheZone() {
        for lobeHeight: CGFloat in [44, 92] {
            var previous: CGFloat = -.infinity
            for height in stride(from: CGFloat(0), through: 1.2, by: 0.1) {
                let lobe = FleecePanelShape.Lobe(x: 100, height: height, halfWidth: 40, lean: 0.7)
                let head = FleecePanelShape.head(for: lobe, lobeHeight: lobeHeight)
                XCTAssertLessThanOrEqual(head.lift + head.radius, lobeHeight + 0.001, "never above the zone")
                XCTAssertGreaterThan(head.neck, FleecePanelShape.melt, "the neck survives the melt")
                XCTAssertGreaterThanOrEqual(head.lift, previous, "louder never sits lower")
                previous = head.lift
            }
            let quiet = FleecePanelShape.head(for: .init(x: 100, height: 0, halfWidth: 40), lobeHeight: lobeHeight)
            XCTAssertLessThan(quiet.lift, 0, "silence is a low bump inside the panel")
        }
    }
}
