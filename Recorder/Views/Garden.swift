import SwiftUI
import UIKit

/// Recording growth (DESIGN §5): the longer a take runs, the more a little woodland fills in around the
/// gnome, like a sketch being drawn. Driven only by active recording time (pauses freeze it), never by
/// loudness, and never by a clock of its own.
enum RecordingGrowth {
    /// 0...1 after `elapsed` seconds of active recording: nothing for the first 8 seconds, grass by about
    /// 30, stems and mushrooms by 90, a full patch at two minutes, then it holds.
    static func level(elapsed: TimeInterval) -> Double {
        IdleBloom.stage((elapsed - 8) / 112, from: 0, to: 1)
    }

    /// The background's slight warmth, arriving early (10–30 seconds).
    static func warmth(_ level: Double) -> Double {
        IdleBloom.stage(level, from: 0.02, to: 0.5)
    }
}

/// The garden around the gnome's feet. The bottom of the view is the ground. `level` is animatable, so
/// the patch can shrink away smoothly when a take ends. Never hit-testable.
struct GardenView: View, Animatable {
    var level: Double
    /// Grass sways gently late in a take; off while paused, hidden, Reduce Motion or Low Power Mode.
    var swaying: Bool

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    var body: some View {
        let sway = swaying ? IdleBloom.stage(level, from: 0.75, to: 1) : 0
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: sway == 0)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            Canvas { graphics, size in
                guard level > 0.001 else { return }
                Garden.draw(&graphics, size: size, level: level, sway: sway, time: time)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The botanical frame around the whole Record screen (iteration 3, step 6): as a take grows, a soft green
/// vignette and vines from the asset sheet creep in from the sides, the top corner and the bottom, with
/// leaves, small flowers and a couple of mushrooms, and a soft golden light gathers behind the gnome. It
/// only grows with recording time, never moves on its own, and stays in the margins, behind everything.
/// `level` is animatable, so it shrinks away smoothly when a take ends. Never hit-testable.
struct RecorderVignette: View, Animatable {
    var level: Double

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    var body: some View {
        Canvas { graphics, size in
            guard level > 0.001 else { return }
            let frame = IdleBloom.stage(level, from: 0.05, to: 0.6)
            let longest = max(size.width, size.height)
            graphics.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                Gradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 0.5),
                                 .init(color: Color(uiColor: Palette.moss).opacity(0.3 * frame), location: 1)]),
                center: CGPoint(x: size.width / 2, y: size.height * 0.45), startRadius: 0, endRadius: longest * 0.62))
            let light = IdleBloom.stage(level, from: 0.35, to: 1)
            graphics.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                Gradient(colors: [Color(uiColor: Palette.buttercup).opacity(0.2 * light), .clear]),
                center: CGPoint(x: size.width / 2, y: size.height * 0.42), startRadius: 0, endRadius: size.width * 0.6))
            let growth = IdleBloom.stage(level, from: 0.1, to: 1)
            let stem = Color(uiColor: Palette.deepMoss)
            for vine in Self.vines {
                vine.draw(&graphics, size: size, growth: growth, stem: stem)
            }
            for (name, x, width, start) in Self.corners {
                let t = min(max((level - start) / 0.08, 0), 1)
                guard t > 0 else { continue }
                Botany.draw(name, in: &graphics, at: CGPoint(x: x * size.width, y: size.height - 4),
                            width: width * CGFloat(Garden.pop(t)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Whole-screen composition, kept to the margins: up both sides, along the top right under the status
    /// bar and down the top left corner, and along the very bottom under the tab bar.
    private static let vines: [Vine] = {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        return [
            Vine(points: [p(-0.01, 0.8), p(0.03, 0.72), p(0.012, 0.63), p(0.035, 0.54), p(0.015, 0.45),
                          p(0.04, 0.37), p(0.07, 0.35), p(0.065, 0.38)],
                 leaves: [0.08, 0.18, 0.28, 0.38, 0.48, 0.58, 0.68, 0.8], blossoms: [0.44], bud: "flower-white",
                 width: 2.2, leafSize: 14),
            Vine(points: [p(1.01, 0.78), p(0.97, 0.7), p(0.99, 0.61), p(0.965, 0.52), p(0.985, 0.43),
                          p(0.96, 0.35), p(0.93, 0.33), p(0.935, 0.36)],
                 delay: 0.08, leaves: [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.82], blossoms: [0.55], bud: "flower-red",
                 width: 2.2, leafSize: 14),
            Vine(points: [p(1.01, 0.062), p(0.93, 0.072), p(0.86, 0.064), p(0.78, 0.074), p(0.72, 0.068)],
                 delay: 0.2, leaves: [0.15, 0.35, 0.55, 0.75], blossoms: [0.5], bud: "flower-yellow",
                 width: 1.7, leafSize: 11),
            Vine(points: [p(-0.01, 0.05), p(0.02, 0.1), p(0.01, 0.16), p(0.025, 0.22), p(0.012, 0.27)],
                 delay: 0.25, leaves: [0.2, 0.4, 0.6, 0.8], bud: "flower-white", width: 1.7, leafSize: 11),
            Vine(points: [p(-0.01, 0.99), p(0.1, 0.982), p(0.2, 0.99), p(0.3, 0.98)],
                 delay: 0.35, leaves: [0.2, 0.45, 0.7], blossoms: [0.55], width: 1.6, leafSize: 11),
            Vine(points: [p(1.01, 0.985), p(0.9, 0.978), p(0.8, 0.988), p(0.7, 0.98)],
                 delay: 0.4, leaves: [0.2, 0.45, 0.7], bud: "flower-red", width: 1.6, leafSize: 11),
        ]
    }()

    /// Little things standing on the bottom edge, below the tab bar: (sprite, x, width, when).
    private static let corners: [(String, CGFloat, CGFloat, Double)] = [
        ("mushroom-red", 0.05, 22, 0.55), ("grass-small", 0.14, 16, 0.5),
        ("mushroom-pair", 0.95, 22, 0.65), ("grass-mid", 0.86, 22, 0.6),
    ]
}

/// The authored garden at the gnome's feet, from the botanical asset sheet: a scribbled ground line, moss,
/// grass, flowering stems, little flowers and mushrooms. Positions are fixed, so it's the same garden
/// every take.
private enum Garden {
    static let ink = Color(uiColor: Palette.ink)
    static let stem = Color(uiColor: Palette.deepMoss)

    /// A little overshoot as something pops up (ease-out-back), for `t` 0...1.
    static func pop(_ t: Double) -> Double {
        1 + 2.2 * pow(t - 1, 3) + 1.2 * pow(t - 1, 2)
    }

    /// (sprite, x across 0...1, width in points, when it appears). Grass first, then flowers, then
    /// mushrooms, with moss mounds early behind them.
    static let ground: [(name: String, x: CGFloat, width: CGFloat, start: Double)] = [
        ("moss-small", 0.6, 34, 0.04), ("grass-mid", 0.36, 30, 0.05), ("grass-small", 0.64, 20, 0.08),
        ("grass-wide", 0.74, 34, 0.12), ("grass-tall", 0.27, 26, 0.16), ("sprig", 0.45, 24, 0.22),
        ("moss-big", 0.92, 44, 0.26), ("grass-moss", 0.08, 46, 0.3), ("grass-small", 0.83, 18, 0.34),
        ("flower-tulip", 0.31, 17, 0.4), ("berries-yellow", 0.69, 17, 0.46), ("pebbles", 0.53, 26, 0.5),
        ("berries-red", 0.12, 17, 0.62), ("grass-tall", 0.96, 22, 0.68), ("sprout", 0.56, 18, 0.74),
        ("mushroom-big", 0.17, 30, 0.34), ("mushroom-pair", 0.85, 30, 0.48), ("mushroom-orange", 0.23, 20, 0.6),
        ("mushroom-tan", 0.93, 22, 0.76), ("mushroom-red", 0.05, 20, 0.88),
    ]

    static let stems: [Vine] = [
        Vine(points: [CGPoint(x: 0.2, y: 1), CGPoint(x: 0.19, y: 0.86), CGPoint(x: 0.22, y: 0.72),
                      CGPoint(x: 0.2, y: 0.6), CGPoint(x: 0.23, y: 0.52)],
             leaves: [0.25, 0.45, 0.65, 0.8], bud: "flower-yellow", width: 1.6, leafSize: 13),
        Vine(points: [CGPoint(x: 0.8, y: 1), CGPoint(x: 0.81, y: 0.85), CGPoint(x: 0.78, y: 0.73),
                      CGPoint(x: 0.8, y: 0.62), CGPoint(x: 0.77, y: 0.54), CGPoint(x: 0.79, y: 0.49)],
             delay: 0.15, leaves: [0.2, 0.4, 0.6, 0.78], bud: "flower-red", width: 1.6, leafSize: 13),
        Vine(points: [CGPoint(x: 0.12, y: 1), CGPoint(x: 0.11, y: 0.9), CGPoint(x: 0.14, y: 0.8),
                      CGPoint(x: 0.12, y: 0.74)],
             delay: 0.5, leaves: [0.4, 0.75], bud: "flower-white", width: 1.3, leafSize: 11),
        Vine(points: [CGPoint(x: 0.89, y: 1), CGPoint(x: 0.9, y: 0.89), CGPoint(x: 0.87, y: 0.8),
                      CGPoint(x: 0.89, y: 0.75)],
             delay: 0.6, leaves: [0.35, 0.7], bud: "flower-yellow", width: 1.3, leafSize: 11),
    ]

    static func draw(_ graphics: inout GraphicsContext, size: CGSize, level: Double, sway: Double, time: TimeInterval) {
        let ground = size.height - 2
        drawGround(&graphics, size: size, ground: ground, amount: IdleBloom.stage(level, from: 0, to: 0.3))
        let stemGrowth = IdleBloom.stage(level, from: 0.22, to: 0.8)
        for vine in stems {
            vine.draw(&graphics, size: size, growth: stemGrowth, stem: stem)
        }
        for (index, item) in self.ground.enumerated() {
            let t = min(max((level - item.start) / 0.08, 0), 1)
            guard t > 0 else { continue }
            // Grass leans in the breeze late in a take, pivoting at its foot.
            let bend = item.name.hasPrefix("grass") || item.name == "sprig"
                ? CGFloat(sway * sin(time * 1.1 + Double(index))) * 0.08 : 0
            Botany.draw(item.name, in: &graphics, at: CGPoint(x: item.x * size.width, y: ground + 1),
                        width: item.width * CGFloat(pop(t)), angle: bend)
        }
    }

    /// A scribbled ground line that spreads out from under the gnome.
    static func drawGround(_ graphics: inout GraphicsContext, size: CGSize, ground: CGFloat, amount: Double) {
        guard amount > 0 else { return }
        let half = size.width * 0.46 * CGFloat(amount)
        let count = max(2, Int(half * 2 / 16))
        var path = Path()
        path.addSmoothCurve(through: (0...count).map { index in
            let x = size.width / 2 - half + half * 2 * CGFloat(index) / CGFloat(count)
            return CGPoint(x: x, y: ground + (Seeded.unit(UInt64(index) &+ 900) - 0.5) * 2.4)
        })
        graphics.stroke(path, with: .color(ink.opacity(0.55)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
    }
}
