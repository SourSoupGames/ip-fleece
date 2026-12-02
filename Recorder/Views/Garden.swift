import SwiftUI
import UIKit

/// Grows from active recording time. Pausing holds the exact scene and finishing resets it.
enum RecordingGrowth {
    static func level(elapsed: TimeInterval) -> Double {
        IdleBloom.stage((elapsed - 8) / 112, from: 0, to: 1)
    }

    static func warmth(_ level: Double) -> Double {
        IdleBloom.stage(level, from: 0.02, to: 0.5)
    }

    static func shelter(_ level: Double, right: Bool) -> Double {
        IdleBloom.stage(level, from: right ? 0.22 : 0.13, to: right ? 0.78 : 0.66)
    }

    static func canopy(_ level: Double) -> Double {
        IdleBloom.stage(level, from: 0.14, to: 0.82)
    }
}

/// A clearing under the gnome, framed by two independently growing banks rather than a flat bed of grass.
struct GardenView: View, Animatable {
    var level: Double
    /// A hint of motion in the closest leaves, only while actively recording on screen.
    var swaying: Bool

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    var body: some View {
        let sway = swaying ? IdleBloom.stage(level, from: 0.66, to: 1) : 0
        ZStack {
            Canvas { graphics, size in
                guard level > 0.001, size.width > 0, size.height > 0 else { return }
                Garden.draw(&graphics, size: size, level: level)
            }
            // Only the foreground leaves animate per frame, not the garden's trimmed stems.
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: sway == 0)) { context in
                Canvas { graphics, size in
                    Garden.drawForeground(&graphics, size: size, level: level, sway: sway,
                                          time: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        // Give the soil and foreground a little space below the gnome's feet so no blur ends
        // at the view boundary. Negative padding doesn't move the gnome or the controls.
        .padding(.bottom, -20)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Warm paper with a wide, pale clearing. The botanical details live in GardenView, away from
/// the recorder's controls and status bar.
struct RecorderVignette: View, Animatable {
    var level: Double

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    var body: some View {
        Canvas { graphics, size in
            let light = RecordingGrowth.warmth(level)
            guard light > 0.001 else { return }
            let area = Path(CGRect(origin: .zero, size: size))
            let centre = CGPoint(x: size.width * 0.51, y: size.height * 0.48)
            let span = max(size.width, size.height)
            let honey = Color(uiColor: UIColor(rgb: 0xDFC27C))
            graphics.fill(area, with: .radialGradient(
                Gradient(stops: [.init(color: .clear, location: 0.42),
                                 .init(color: honey.opacity(0.24 * light), location: 1)]),
                center: centre, startRadius: 0, endRadius: span * 0.7))
            graphics.fill(area, with: .radialGradient(
                Gradient(colors: [Color(uiColor: UIColor(rgb: 0xFFF1BD)).opacity(0.55 * light), .clear]),
                center: centre, startRadius: 0, endRadius: size.width * 0.58))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private enum Garden {
    private static let banks: [(art: Image, ratio: CGFloat)?] = ["recorder-bank-left", "recorder-bank-right"].map {
        UIImage(named: $0).map { sprite in
            (Image(uiImage: sprite), sprite.size.height / max(1, sprite.size.width))
        }
    }

    private static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    // Main stems start within the painted foliage, not at the edges of the canvas. Each has
    // a hooked tail and a second outward sweep, arranged off-centre around the character.
    private static let shoots = [
        Vine(points: [p(0.13, 0.94), p(0.09, 0.78), p(0.13, 0.62), p(0.19, 0.55),
                      p(0.21, 0.44), p(0.18, 0.36), p(0.20, 0.28), p(0.26, 0.27),
                      p(0.30, 0.32), p(0.28, 0.39), p(0.24, 0.37), p(0.25, 0.32)],
             leaves: [0.19, 0.32, 0.44, 0.55, 0.64, 0.71], blossoms: [0.43, 0.69],
             width: 2.45, leafSize: 18),
        Vine(points: [p(0.88, 0.95), p(0.91, 0.81), p(0.83, 0.68), p(0.81, 0.55),
                      p(0.87, 0.48), p(0.88, 0.37), p(0.84, 0.27), p(0.77, 0.21),
                      p(0.72, 0.23), p(0.71, 0.31), p(0.75, 0.35), p(0.78, 0.31), p(0.76, 0.28)],
             delay: 0.10, leaves: [0.17, 0.29, 0.39, 0.49, 0.61, 0.73],
             blossoms: [0.44, 0.7], width: 2.5, leafSize: 19),
        Vine(points: [p(0.15, 0.91), p(0.16, 0.8), p(0.24, 0.77), p(0.29, 0.69),
                      p(0.27, 0.59), p(0.22, 0.59), p(0.2, 0.67), p(0.24, 0.7)],
             delay: 0.24, leaves: [0.21, 0.37, 0.49, 0.62], blossoms: [0.52],
             width: 1.9, leafSize: 14),
        Vine(points: [p(0.85, 0.91), p(0.80, 0.81), p(0.74, 0.8), p(0.69, 0.73),
                      p(0.7, 0.64), p(0.75, 0.63), p(0.78, 0.69), p(0.75, 0.74)],
             delay: 0.34, leaves: [0.24, 0.4, 0.54, 0.67], blossoms: [0.55],
             width: 1.8, leafSize: 14),
        Vine(points: [p(0.13, 0.92), p(0.052, 0.81), p(0.042, 0.65), p(0.075, 0.53), p(0.113, 0.5)],
             delay: 0.31, leaves: [0.3, 0.51, 0.69], bud: "flower-yellow", width: 1.6, leafSize: 15),
        Vine(points: [p(0.9, 0.94), p(0.96, 0.78), p(0.955, 0.61), p(0.92, 0.56), p(0.888, 0.59)],
             delay: 0.38, leaves: [0.25, 0.46, 0.67], bud: "flower-white", width: 1.6, leafSize: 15),
    ]

    private struct Plant {
        let name: String
        let x: CGFloat
        let lift: CGFloat
        let width: CGFloat
        let starts: Double
        let angle: CGFloat

        init(_ name: String, _ x: CGFloat, _ lift: CGFloat, _ width: CGFloat, _ starts: Double, _ angle: CGFloat = 0) {
            self.name = name
            self.x = x
            self.lift = lift
            self.width = width
            self.starts = starts
            self.angle = angle
        }
    }

    private static let undergrowth: [Plant] = [
        Plant("grass-moss", 0.045, 0, 41, 0.04),
        Plant("grass-tall", 0.127, 0.09, 29, 0.12, -0.23),
        Plant("moss-big", 0.26, 0, 46, 0.11),
        Plant("grass-wide", 0.34, 0, 30, 0.18, 0.2),
        Plant("sprig", 0.68, 0.02, 25, 0.15, -0.17),
        Plant("moss-big", 0.74, 0, 43, 0.13),
        Plant("grass-tall", 0.872, 0.12, 31, 0.22, 0.18),
        Plant("grass-moss", 0.958, 0.01, 44, 0.08),
    ]

    private static let groundCover: [Plant] = [
        Plant("mushroom-yellow", 0.05, -0.012, 19, 0.46, -0.15),
        Plant("leaf-round", 0.115, 0.09, 21, 0.37, 0.38),
        Plant("grass-small", 0.19, -0.007, 16, 0.28, -0.16),
        Plant("mushroom-pair", 0.266, -0.013, 34, 0.32),
        Plant("flower-white", 0.318, 0.075, 13, 0.52),
        Plant("sprig", 0.359, -0.008, 22, 0.41, -0.22),
        Plant("grass-small", 0.413, 0.001, 16, 0.57),
        Plant("grass-small", 0.584, 0.002, 17, 0.53, 0.13),
        Plant("mushroom-tan", 0.647, -0.012, 24, 0.47, -0.13),
        Plant("sprout", 0.702, 0.02, 24, 0.30, -0.15),
        Plant("mushroom-orange", 0.763, -0.01, 23, 0.54, 0.1),
        Plant("grass-mid", 0.814, -0.009, 24, 0.42, 0.16),
        Plant("mushroom-yellow", 0.881, -0.015, 25, 0.63),
        Plant("mushroom-red", 0.928, 0.008, 20, 0.56, 0.12),
        Plant("berries-yellow", 0.958, 0.085, 21, 0.49, 0.17),
    ]

    static func draw(_ graphics: inout GraphicsContext, size: CGSize, level: Double) {
        let floor = max(0, size.height - 21)
        guard floor > 0 else { return }
        let mature = RecordingGrowth.warmth(level)
        let moss = Color(uiColor: UIColor(rgb: 0x78854A))
        let designArea = CGSize(width: size.width, height: floor)
        drawGround(&graphics, width: size.width, floor: floor, amount: mature, moss: moss)
        drawPlants(undergrowth, in: &graphics, size: designArea, level: level)

        for side in banks.indices {
            let right = side == 1
            let growth = RecordingGrowth.shelter(level, right: right)
            guard let bank = banks[side], growth > 0.001 else { continue }
            // A bank expands proportionally about its fixed root, not in from the screen edge.
            let fullWidth = min(size.width * 0.43, floor * 0.73)
            let anchor: CGFloat = right ? 0.69 : 0.31
            let root = (right ? size.width - fullWidth : 0) + fullWidth * anchor
            let width = fullWidth * CGFloat(0.26 + 0.74 * growth)
            let height = width * bank.ratio
            let x = root - width * anchor
            var layer = graphics
            layer.opacity *= IdleBloom.stage(growth, from: 0, to: 0.35)
            layer.draw(bank.art, in: CGRect(x: x, y: floor - height + 5, width: width, height: height))
        }

        let reach = RecordingGrowth.canopy(level)
        for vine in shoots {
            vine.draw(&graphics, size: designArea, growth: reach, stem: moss.opacity(0.9))
        }
        // Plants in front cover the beginnings of the stems so they emerge from the bed.
        drawPlants(groundCover, in: &graphics, size: designArea, level: level)
    }

    static func drawForeground(_ graphics: inout GraphicsContext, size: CGSize, level: Double,
                               sway: Double, time: TimeInterval) {
        let floor = max(0, size.height - 21)
        guard floor > 0, size.width > 0 else { return }
        let close = IdleBloom.stage(level, from: 0.46, to: 0.91)
        guard close > 0.001 else { return }
        var foreground = graphics
        foreground.addFilter(.blur(radius: 4))
        let width = min(62, floor * 0.34) * CGFloat(close)
        let bend = sway > 0 ? CGFloat(sin(time * 0.8) * sway) * 0.055 : 0
        Botany.draw("leaf-round", in: &foreground, at: CGPoint(x: -16, y: floor + 5),
                    width: width, angle: -0.57 + bend, anchor: .leading, opacity: 0.58 * close)
        Botany.draw("leaf-sage", in: &foreground, at: CGPoint(x: size.width + 16, y: floor + 6),
                    width: width, angle: -2.55 - bend, anchor: .leading, opacity: 0.62 * close)
    }

    private static func drawPlants(_ plants: [Plant], in graphics: inout GraphicsContext,
                                   size: CGSize, level: Double) {
        let fitting = min(1, size.width / 390, size.height / 155)
        for plant in plants {
            let amount = IdleBloom.stage(level, from: plant.starts, to: plant.starts + 0.24)
            guard amount > 0.001 else { continue }
            let root = CGPoint(x: plant.x * size.width, y: size.height * (1 - plant.lift))
            Botany.draw(plant.name, in: &graphics, at: root, width: plant.width * fitting * CGFloat(amount),
                        angle: plant.angle, opacity: amount)
        }
    }

    private static func drawGround(_ graphics: inout GraphicsContext, width: CGFloat, floor: CGFloat,
                                   amount: Double, moss: Color) {
        // Flatten the gradients into pools of soft ground shadow. They also fade below the roots.
        for (edge, reach, opacity) in [(0.19, 0.27, 0.36), (0.81, 0.27, 0.38), (0.5, 0.37, 0.13)] {
            let radius = width * CGFloat(reach)
            guard radius > 0 else { continue }
            var soil = graphics
            soil.translateBy(x: width * CGFloat(edge), y: floor + 1)
            soil.scaleBy(x: 1, y: min(0.12, 16 / radius))
            let circle = Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
            soil.fill(circle, with: .radialGradient(
                Gradient(colors: [moss.opacity(opacity * amount), moss.opacity(0.12 * amount), .clear]),
                center: .zero, startRadius: 0, endRadius: radius))
        }
    }
}
