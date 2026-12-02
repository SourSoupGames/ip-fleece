import SwiftUI

/// The motion of the connected waveform (SPEC §3, DESIGN §7): four broad, unequal lobes rising out of
/// the panel like lava-lamp blobs. Each is a spring whose target is the real peak level: quick and
/// smooth on the way up, slow and viscous on the way down.
///
/// - The first two lobes follow the left channel, the last the right, and the big one right of centre
///   (`middle`) gets both, so it's nearly always the tallest (waveform reference board).
/// - Each lobe has its own share of the level that wanders slowly to a new random value, so lobes rise
///   and fall separately instead of moving as one blob. Silence always means rest, whatever the shares.
///
/// Visual only: it never decodes audio. A class because it carries per-frame state; it's stepped from
/// the `Canvas` draw, once per frame. Unit-tested with an injected random source.
final class BlobSimulator {
    struct Lobe: Equatable {
        var height: Double = 0
        var velocity: Double = 0
    }

    static let lobeCount = 4
    /// How far back the delay line reaches.
    private static let memory: TimeInterval = 0.4

    private(set) var lobes = Array(repeating: Lobe(), count: BlobSimulator.lobeCount)
    private var shares = Array(repeating: 0.7, count: BlobSimulator.lobeCount)
    private var shareTargets = Array(repeating: 0.7, count: BlobSimulator.lobeCount)
    private var nextShareChange = Array(repeating: 0.0, count: BlobSimulator.lobeCount)
    private var inputs: [(time: TimeInterval, left: Double, right: Double)] = []
    private var lastTime: TimeInterval?
    /// Advances only while stepping, so the shares and the slow wander freeze with the waveform.
    private var clock: TimeInterval = 0
    private let random: () -> Double

    /// `random` returns values in 0...1; tests pass a fixed sequence.
    init(random: @escaping () -> Double = { Double.random(in: 0...1) }) {
        self.random = random
    }

    /// Lobe height for a 0...1 peak reading (`MeterMath.normalized`): room noise stays flat, a loud
    /// voice or instrument fills the zone.
    static func height(forMeter level: Double) -> Double {
        guard level.isFinite else { return 0 }
        let lifted = min(max((level - 0.3) / 0.62, 0), 1)
        return pow(lifted, 1.1)
    }

    /// Advances the springs to `time`. `input` nil means silence, so the lobes settle to rest.
    func step(to time: TimeInterval, input: (left: Double, right: Double)?, reduceMotion: Bool) {
        // Frames can stall (tab hidden, app backgrounded): never integrate a big jump in one go.
        let dt = min(max(time - (lastTime ?? time), 0), 1.0 / 20)
        lastTime = time
        let sample = input ?? (0, 0)
        inputs.append((time, sample.left, sample.right))
        if let cut = inputs.firstIndex(where: { $0.time >= time - Self.memory }), cut > 0 {
            inputs.removeFirst(cut)
        }
        guard dt > 0 else { return }
        clock += dt
        for index in lobes.indices {
            if clock >= nextShareChange[index] {
                // The middle lobe keeps a big share, so it's nearly always the tallest.
                shareTargets[index] = index == Self.lobeCount / 2 ? 0.7 + 0.3 * random() : 0.25 + 0.6 * random()
                nextShareChange[index] = clock + 0.6 + 0.8 * random()
            }
            shares[index] += (shareTargets[index] - shares[index]) * min(1, dt * 3)
            let delayed = level(at: time - Self.delay(index), forLobe: index)
            let target = Self.height(forMeter: delayed) * Self.weight(index) * shares[index]
            var lobe = lobes[index]
            // Fast, slightly springy attack; a soft, heavy release, like thick liquid sinking back.
            // Critically damped both ways under Reduce Motion.
            let rising = target > lobe.height
            let stiffness = rising ? 150.0 : 30.0
            let damping = 2 * stiffness.squareRoot() * (reduceMotion ? 1 : rising ? 0.55 : 0.85)
            lobe.velocity += (stiffness * (target - lobe.height) - damping * lobe.velocity) * dt
            lobe.height = min(max(lobe.height + lobe.velocity * dt, -0.2), 1.3)
            lobes[index] = lobe
        }
    }

    var isAtRest: Bool {
        lobes.allSatisfy { abs($0.height) < 0.005 && abs($0.velocity) < 0.01 }
    }

    /// The lobes across `width`. Shapes come from fixed seeds, so the same state always draws the same way.
    func layout(width: CGFloat, reduceMotion: Bool) -> [FleecePanelShape.Lobe] {
        guard width > 0 else { return [] }
        var result: [FleecePanelShape.Lobe] = []
        result.reserveCapacity(lobes.count)
        for index in lobes.indices {
            result.append(lobeShape(index, width: width, reduceMotion: reduceMotion))
        }
        return result
    }

    /// One lobe's place and size, in small typed steps (as one expression it was too much for the type
    /// checker). Neighbours' footprints touch, so their shoulders melt together.
    private func lobeShape(_ index: Int, width: CGFloat, reduceMotion: Bool) -> FleecePanelShape.Lobe {
        let seed: UInt64 = UInt64(index) &* 7919
        let state: Lobe = lobes[index]

        let rest: Double = 0.06 + 0.06 * Double(Seeded.unit(seed &+ 3))
        let level: Double = rest + state.height * (1 - rest)
        let height: Double = min(max(level, 0.02), 1.2)

        let swell: CGFloat = CGFloat(min(max(state.height, 0), 1))
        let speed: Double = 0.2 + 0.25 * Double(Seeded.unit(seed &+ 11))
        let phase: Double = 6 * Double(Seeded.unit(seed &+ 13))
        let wander: CGFloat = reduceMotion ? 0 : CGFloat(sin(clock * speed + phase))
        // A slow sideways slosh that grows with the sound, so the blobs deform, not only rise.
        let x: CGFloat = width * (Self.places[index] + (0.015 + 0.04 * swell) * wander)
        let halfWidth: CGFloat = width * Self.sizes[index] * (0.9 + 0.3 * swell)
        // Heads splay outwards from the big lobe, so neighbouring necks never lean into each other.
        let lean: CGFloat = Self.leans[index] + 0.15 * (Seeded.unit(seed &+ 17) - 0.5) + 0.2 * wander * swell
        return FleecePanelShape.Lobe(x: x, height: CGFloat(height), halfWidth: halfWidth, lean: lean,
                                     aspect: Self.aspects[index])
    }

    // MARK: - Helpers

    /// Each lobe's place across the panel (0...1), half its footprint (of the width), lean and head
    /// shape: authored and lopsided, so the row never reads as evenly spaced fingers.
    private static let places: [CGFloat] = [0.17, 0.4, 0.66, 0.89]
    private static let sizes: [CGFloat] = [0.13, 0.085, 0.17, 0.1]
    private static let leans: [CGFloat] = [-0.55, -0.1, 0.3, 0.65]
    private static let aspects: [CGFloat] = [1.2, 0.95, 1.25, 1.05]
    /// Peak size per lobe; the big one right of centre is the largest.
    private static let weights: [Double] = [0.72, 0.55, 1, 0.62]

    /// Lobes further from the big one hear the sound a moment later, so it spreads outwards.
    static func delay(_ index: Int) -> TimeInterval {
        Double(abs(index - lobeCount / 2)) * 0.05
    }

    static func weight(_ index: Int) -> Double {
        weights[index]
    }

    private func level(at time: TimeInterval, forLobe index: Int) -> Double {
        // Nothing that old yet (just started or resumed): the sound hasn't reached this lobe.
        guard let sample = inputs.last(where: { $0.time <= time }) else { return 0 }
        let middle = Self.lobeCount / 2
        if index < middle { return sample.left }
        if index > middle { return sample.right }
        return (sample.left + sample.right) / 2
    }
}

/// A fleece panel whose top edge is the live waveform.
///
/// - `live`: redrawn every display frame, following `input`.
/// - `frozen`: a still frame (recording paused, or the view hidden).
/// - `settling`: the lobes sink back to rest for a couple of seconds, then the redraws stop.
struct LiveFleecePanel: View {
    enum Mode: Equatable {
        case live, frozen, settling
    }

    var palette: PanelPalette
    var lobeHeight: CGFloat
    var mode: Mode
    var input: (left: Double, right: Double)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var simulator = BlobSimulator()
    @State private var isSettling = false

    private var isAnimating: Bool {
        mode == .live || (mode == .settling && isSettling)
    }

    var body: some View {
        TimelineView(.animation(paused: !isAnimating)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            FleecePanelFill(palette: palette, lobeHeight: lobeHeight) { width in
                if isAnimating {
                    simulator.step(to: time, input: mode == .live ? input : nil, reduceMotion: reduceMotion)
                }
                return simulator.layout(width: width, reduceMotion: reduceMotion)
            }
        }
        .task(id: mode) {
            guard mode == .settling else {
                isSettling = false
                return
            }
            isSettling = true
            do {
                try await Task.sleep(for: .seconds(2.5))
            } catch {
                return
            }
            isSettling = false
        }
    }
}
