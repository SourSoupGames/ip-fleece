import XCTest
@testable import Recorder

/// The connected waveform's motion (SPEC §3, DESIGN §7). Pure logic: no drawing, no audio.
final class WaveformTests: XCTestCase {
    private let frame = 1.0 / 60

    /// Steps `seconds` of frames from `start`, with a constant input.
    private func run(_ simulator: BlobSimulator, from start: Double, seconds: Double,
                     input: (left: Double, right: Double)?, reduceMotion: Bool = false) -> Double {
        var time = start
        while time < start + seconds {
            time += frame
            simulator.step(to: time, input: input, reduceMotion: reduceMotion)
        }
        return time
    }

    private func meanHeight(_ simulator: BlobSimulator, _ range: Range<Int>) -> Double {
        let heights = simulator.lobes[range].map(\.height)
        return heights.reduce(0, +) / Double(heights.count)
    }

    func testQuietRoomStaysFlatAndLoudFillsTheZone() {
        XCTAssertEqual(BlobSimulator.height(forMeter: 0.1), 0)
        XCTAssertEqual(BlobSimulator.height(forMeter: 1), 1)
        XCTAssertEqual(BlobSimulator.height(forMeter: .nan), 0)
    }

    func testSilenceStaysAtRest() {
        let simulator = BlobSimulator()
        _ = run(simulator, from: 0, seconds: 2, input: (0.1, 0.1))
        XCTAssertTrue(simulator.isAtRest)
    }

    func testLoudSoundSwellsTheLobes() {
        let simulator = BlobSimulator()
        _ = run(simulator, from: 0, seconds: 1, input: (1, 1))
        XCTAssertGreaterThan(meanHeight(simulator, 0..<BlobSimulator.lobeCount), 0.5)
    }

    func testLobesSettleOnceTheSoundStops() {
        let simulator = BlobSimulator()
        let loud = run(simulator, from: 0, seconds: 1, input: (1, 1))
        _ = run(simulator, from: loud, seconds: 3, input: nil)
        XCTAssertTrue(simulator.isAtRest)
    }

    func testLeftChannelDrivesTheLeftLobes() {
        let simulator = BlobSimulator()
        _ = run(simulator, from: 0, seconds: 1, input: (1, 0))
        let half = BlobSimulator.lobeCount / 2
        XCTAssertGreaterThan(meanHeight(simulator, 0..<half), 0.4)
        XCTAssertLessThan(abs(meanHeight(simulator, half..<BlobSimulator.lobeCount)), 0.05)
    }

    func testSoundRipplesOutFromTheMiddle() {
        let simulator = BlobSimulator()
        _ = run(simulator, from: 0, seconds: 0.1, input: (1, 1))
        let middle = simulator.lobes[BlobSimulator.lobeCount / 2].height
        let edge = simulator.lobes[BlobSimulator.lobeCount - 1].height
        XCTAssertGreaterThan(middle, edge)
    }

    func testAStalledFrameDoesNotExplode() {
        let simulator = BlobSimulator()
        simulator.step(to: 0, input: (1, 1), reduceMotion: false)
        simulator.step(to: 600, input: (1, 1), reduceMotion: false)
        XCTAssertTrue(simulator.lobes.allSatisfy { $0.height.isFinite && $0.height <= 1.3 })
    }

    func testReduceMotionDoesNotOvershoot() {
        let simulator = BlobSimulator()
        var peak = 0.0
        var time = 0.0
        while time < 2 {
            time += frame
            simulator.step(to: time, input: (1, 1), reduceMotion: true)
            peak = max(peak, simulator.lobes.map(\.height).max() ?? 0)
        }
        let largest = (0..<BlobSimulator.lobeCount).map(BlobSimulator.weight).max() ?? 1
        XCTAssertLessThanOrEqual(peak, largest + 0.02)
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
}
