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

/// The authored composition, in the line style of the environment references: ink grass, stems with
/// leaves and buds, and little mushrooms. Positions are fixed, so it's the same garden every take.
private enum Garden {
    static let ink = Color(uiColor: Palette.ink)
    static let stem = Color(uiColor: Palette.deepMoss)

    /// Tufts of grass: where (0...1 across), how big, and when they sprout.
    static let tufts: [(x: CGFloat, scale: CGFloat, start: Double)] = [
        (0.36, 1.0, 0.02), (0.64, 0.9, 0.06), (0.27, 0.8, 0.1), (0.73, 1.1, 0.14), (0.18, 0.9, 0.2),
        (0.82, 0.8, 0.24), (0.1, 0.7, 0.34), (0.9, 0.9, 0.4), (0.45, 0.6, 0.55), (0.56, 0.7, 0.6),
        (0.04, 0.8, 0.7), (0.96, 0.7, 0.75),
    ]

    static let mushrooms: [(x: CGFloat, size: CGFloat, start: Double, cap: UIColor)] = [
        (0.15, 24, 0.32, Palette.orange), (0.86, 30, 0.45, UIColor(rgb: 0xF3EBD6)),
        (0.22, 15, 0.58, Palette.purple), (0.93, 18, 0.72, Palette.orange), (0.07, 17, 0.86, UIColor(rgb: 0xF3EBD6)),
    ]

    static let stems: [Vine] = [
        Vine(points: [CGPoint(x: 0.2, y: 1), CGPoint(x: 0.19, y: 0.86), CGPoint(x: 0.22, y: 0.72),
                      CGPoint(x: 0.2, y: 0.6), CGPoint(x: 0.23, y: 0.52)],
             leaves: [0.25, 0.45, 0.65, 0.8], bud: Palette.buttercup, width: 1.6, colour: stem),
        Vine(points: [CGPoint(x: 0.8, y: 1), CGPoint(x: 0.81, y: 0.85), CGPoint(x: 0.78, y: 0.73),
                      CGPoint(x: 0.8, y: 0.62), CGPoint(x: 0.77, y: 0.54), CGPoint(x: 0.79, y: 0.49)],
             delay: 0.15, leaves: [0.2, 0.4, 0.6, 0.78], bud: Palette.orange, width: 1.6, colour: stem),
        Vine(points: [CGPoint(x: 0.12, y: 1), CGPoint(x: 0.11, y: 0.9), CGPoint(x: 0.14, y: 0.8),
                      CGPoint(x: 0.12, y: 0.74)],
             delay: 0.5, leaves: [0.4, 0.75], bud: Palette.paper, width: 1.3, colour: stem),
        Vine(points: [CGPoint(x: 0.89, y: 1), CGPoint(x: 0.9, y: 0.89), CGPoint(x: 0.87, y: 0.8),
                      CGPoint(x: 0.89, y: 0.75)],
             delay: 0.6, leaves: [0.35, 0.7], bud: Palette.buttercup, width: 1.3, colour: stem),
    ]

    static func draw(_ graphics: inout GraphicsContext, size: CGSize, level: Double, sway: Double, time: TimeInterval) {
        let ground = size.height - 2
        drawGround(&graphics, size: size, ground: ground, amount: IdleBloom.stage(level, from: 0, to: 0.3))
        let stemGrowth = IdleBloom.stage(level, from: 0.22, to: 0.8)
        for vine in stems {
            vine.draw(&graphics, size: size, growth: stemGrowth)
        }
        for (index, tuft) in tufts.enumerated() {
            let grown = IdleBloom.stage(level, from: tuft.start, to: tuft.start + 0.12)
            guard grown > 0 else { continue }
            drawTuft(&graphics, x: tuft.x * size.width, ground: ground, height: 24 * tuft.scale * CGFloat(grown),
                     seed: UInt64(index) &* 131, bend: CGFloat(sway * sin(time * 1.1 + Double(index))) * 3)
        }
        for mushroom in mushrooms {
            let t = min(max((level - mushroom.start) / 0.08, 0), 1)
            guard t > 0 else { continue }
            // A little overshoot as it pops up (ease-out-back).
            let pop = 1 + 2.2 * pow(t - 1, 3) + 1.2 * pow(t - 1, 2)
            drawMushroom(&graphics, x: mushroom.x * size.width, ground: ground, size: mushroom.size * CGFloat(pop),
                         cap: mushroom.cap)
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

    /// Four or five blades curving up from one spot.
    static func drawTuft(_ graphics: inout GraphicsContext, x: CGFloat, ground: CGFloat, height: CGFloat,
                         seed: UInt64, bend: CGFloat) {
        let blades = 4 + Int(Seeded.unit(seed) * 2)
        var path = Path()
        for blade in 0..<blades {
            let s = seed &+ UInt64(blade) &* 17
            let foot = CGPoint(x: x + (CGFloat(blade) - CGFloat(blades - 1) / 2) * 2.6, y: ground)
            let lean = (Seeded.unit(s &+ 1) - 0.5) * 1.1 + (CGFloat(blade) - CGFloat(blades - 1) / 2) * 0.18
            let tall = height * (0.6 + 0.4 * Seeded.unit(s &+ 2))
            let tip = CGPoint(x: foot.x + sin(lean) * tall + bend, y: ground - cos(lean) * tall)
            path.move(to: foot)
            path.addQuadCurve(to: tip, control: CGPoint(x: foot.x + sin(lean) * tall * 0.2, y: ground - tall * 0.6))
        }
        graphics.stroke(path, with: .color(ink.opacity(0.72)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
    }

    /// A stout stem and a domed cap, ink-outlined; orange caps get pale spots.
    static func drawMushroom(_ graphics: inout GraphicsContext, x: CGFloat, ground: CGFloat, size: CGFloat, cap: UIColor) {
        guard size > 1 else { return }
        let stemWidth = size * 0.32, stemHeight = size * 0.55
        let stemRect = CGRect(x: x - stemWidth / 2, y: ground - stemHeight, width: stemWidth, height: stemHeight + 1)
        let stemPath = Path(roundedRect: stemRect, cornerRadius: stemWidth * 0.4, style: .continuous)
        graphics.fill(stemPath, with: .color(Color(uiColor: UIColor(rgb: 0xF6F1E4))))
        graphics.stroke(stemPath, with: .color(ink.opacity(0.75)), lineWidth: 1.2)
        let capTop = ground - stemHeight - size * 0.5
        var dome = Path()
        dome.move(to: CGPoint(x: x - size / 2, y: ground - stemHeight + 2))
        dome.addCurve(to: CGPoint(x: x + size / 2, y: ground - stemHeight + 2),
                      control1: CGPoint(x: x - size / 2, y: capTop - size * 0.1),
                      control2: CGPoint(x: x + size / 2, y: capTop - size * 0.1))
        dome.addQuadCurve(to: CGPoint(x: x - size / 2, y: ground - stemHeight + 2),
                          control: CGPoint(x: x, y: ground - stemHeight + size * 0.1))
        dome.closeSubpath()
        graphics.fill(dome, with: .color(Color(uiColor: cap)))
        graphics.stroke(dome, with: .color(ink.opacity(0.8)), style: StrokeStyle(lineWidth: 1.3, lineJoin: .round))
        guard cap == Palette.orange else { return }
        for (dx, dy, r) in [(-0.22, 0.62, 0.07), (0.08, 0.78, 0.06), (0.24, 0.6, 0.05)] as [(CGFloat, CGFloat, CGFloat)] {
            let centre = CGPoint(x: x + dx * size, y: capTop + dy * size * 0.5)
            graphics.fill(Path(ellipseIn: CGRect(x: centre.x - r * size, y: centre.y - r * size,
                                                 width: r * size * 2, height: r * size * 2)),
                          with: .color(Color(uiColor: Palette.paper)))
        }
    }
}
