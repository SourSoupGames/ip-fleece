import SwiftUI

/// Recent loudness as a row of lobes for the connected waveform (SPEC §3, DESIGN §7). A fixed-size
/// buffer: each lobe covers `lobeDuration` and keeps the loudest smoothed level heard in its window;
/// the newest is still filling. Fed about 20 times a second from real meter readings. Visual only; it
/// never decodes audio. Pure logic, so it's unit-tested.
struct LobeHistory: Equatable {
    struct Lobe: Equatable {
        var serial: Int
        var level: Double
    }

    static let lobeDuration: TimeInterval = 0.75
    static let capacity = 12
    /// Lobes across the panel at once.
    static let visibleLobes = 5

    /// Oldest first, at most `capacity`.
    private(set) var lobes: [Lobe] = []
    private(set) var envelope: Double = 0
    /// When the newest lobe's window began.
    private(set) var newestStart: TimeInterval = 0
    private(set) var lastSampleTime: TimeInterval = 0
    /// Kept across `reset()`, so the resting swells don't jump when a new take or track starts.
    private var lastSerial = 0

    /// Lobe height for a 0...1 meter reading (`MeterMath.normalized`): room noise stays flat, a loud
    /// voice or instrument fills the zone.
    static func height(forMeter level: Double) -> Double {
        let lifted = min(max((level - 0.3) / 0.6, 0), 1)
        return pow(lifted, 1.25)
    }

    mutating func add(_ meter: Double, at time: TimeInterval) {
        let target = Self.height(forMeter: meter.isFinite ? meter : 0)
        // Quick attack, slower release, per ~50 ms sample.
        envelope += (target - envelope) * (target > envelope ? 0.6 : 0.15)
        lastSampleTime = time
        if !lobes.isEmpty, time >= newestStart, time - newestStart < Self.lobeDuration {
            lobes[lobes.count - 1].level = max(lobes[lobes.count - 1].level, envelope)
            return
        }
        // A gap (paused, tab hidden) restarts the clock rather than scrolling through it all at once.
        let isContinuous = !lobes.isEmpty && time >= newestStart && time - newestStart < 2 * Self.lobeDuration
        newestStart = isContinuous ? newestStart + Self.lobeDuration : time
        lastSerial += 1
        lobes.append(Lobe(serial: lastSerial, level: envelope))
        if lobes.count > Self.capacity {
            lobes.removeFirst(lobes.count - Self.capacity)
        }
    }

    /// Back to the quiet resting edge.
    mutating func reset() {
        lobes = []
        envelope = 0
    }

    /// 0...1 through the newest lobe's window, which drives the smooth scroll between samples. An
    /// empty history sits at 1, so the first new lobe enters without the others jumping.
    func progress(at time: TimeInterval) -> Double {
        guard !lobes.isEmpty else { return 1 }
        return min(max((time - newestStart) / Self.lobeDuration, 0), 1)
    }

    /// The lobes across `width`: the newest emerges at the right edge and drifts left. Each lobe's width
    /// and height variation comes from its serial, so a lobe keeps its shape as it moves. `scale`
    /// (0...1) lowers everything towards the resting swells.
    func layout(width: CGFloat, progress: Double, scale: Double = 1) -> [FleecePanelShape.Lobe] {
        guard width > 0 else { return [] }
        let spacing = width / CGFloat(Self.visibleLobes - 1)
        let levels = Dictionary(lobes.map { ($0.serial, $0.level) }, uniquingKeysWith: { _, last in last })
        return (0...(Self.visibleLobes + 1)).map { back in
            let serial = lastSerial - back
            let seed = UInt64(bitPattern: Int64(serial))
            let rest = 0.1 + 0.07 * Seeded.unit(seed &+ 31)
            let variation = 0.85 + 0.25 * Seeded.unit(seed)
            let level = (levels[serial] ?? 0) * variation * min(max(scale, 0), 1)
            let x = width + spacing * 0.35 - (CGFloat(back) + CGFloat(progress)) * spacing
            return FleecePanelShape.Lobe(x: x,
                                         height: CGFloat(min(rest + (1 - rest) * level, 1)),
                                         halfWidth: spacing * (0.72 + 0.38 * Seeded.unit(seed &+ 977)))
        }
    }

    var isAtRest: Bool {
        lobes.allSatisfy { $0.level < 0.01 }
    }
}

/// A fleece panel whose top edge is the live waveform. Redraws every display frame only while `isLive`
/// (recording or playing, on screen, app active); otherwise it's a still frame at the last sample.
/// With Reduce Motion the lobes don't scroll: each slot just changes height as new readings arrive.
struct LiveFleecePanel: View {
    var history: LobeHistory
    var isLive: Bool
    var lobeHeight: CGFloat
    /// Playback pause: lobes sink back to rest from this moment, without scrolling.
    var settlingSince: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let settleTime: TimeInterval = 0.35

    var body: some View {
        TimelineView(.animation(paused: !isLive || reduceMotion)) { context in
            let now = context.date.timeIntervalSinceReferenceDate
            let settleStart = settlingSince?.timeIntervalSinceReferenceDate
            // Live: the real clock. Settling: frozen at the pause. Otherwise: the last sample.
            let clock = isLive ? min(now, settleStart ?? now) : history.lastSampleTime
            let progress = reduceMotion ? 1 : history.progress(at: clock)
            // Without per-frame redraws (Reduce Motion) a pause drops straight to rest.
            let scale = settleStart.map { reduceMotion ? 0 : exp(-max(0, now - $0) / Self.settleTime) } ?? 1
            FleecePanelFill(lobeHeight: lobeHeight) { width in
                history.layout(width: width, progress: progress, scale: scale)
            }
        }
    }
}
