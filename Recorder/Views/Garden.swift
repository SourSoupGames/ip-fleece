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
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: sway == 0)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            Canvas { graphics, size in
                guard level > 0.001, size.width > 0, size.height > 0 else { return }
                Garden.draw(&graphics, size: size, level: level, sway: sway, time: time)
            }
        }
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

    // Rooted at the outside of the clearing, the two shoots bow inward at different heights.
    // The central clearing remains free for every gnome pose.
    private static let vines: [Vine] = [
        Vine(points: [CGPoint(x: 0.04, y: 0.99), CGPoint(x: 0.07, y: 0.81), CGPoint(x: 0.085, y: 0.65),
                      CGPoint(x: 0.15, y: 0.48), CGPoint(x: 0.223, y: 0.36), CGPoint(x: 0.267, y: 0.38)],
             leaves: [0.29, 0.5, 0.67, 0.83], blossoms: [0.72], bud: "flower-yellow", width: 2.1, leafSize: 19),
        Vine(points: [CGPoint(x: 0.98, y: 0.99), CGPoint(x: 0.925, y: 0.83), CGPoint(x: 0.917, y: 0.61),
                      CGPoint(x: 0.889, y: 0.42), CGPoint(x: 0.81, y: 0.25), CGPoint(x: 0.733, y: 0.26)],
             delay: 0.13, leaves: [0.22, 0.4, 0.59, 0.78, 0.91], blossoms: [0.71],
             bud: "flower-white", width: 2.1, leafSize: 20),
    ]

    static func draw(_ graphics: inout GraphicsContext, size: CGSize, level: Double, sway: Double, time: TimeInterval) {
        let light = RecordingGrowth.warmth(level)
        let floor = size.height - 2
        let moss = Color(uiColor: UIColor(rgb: 0x7A8145))
        let wash = Path(CGRect(origin: .zero, size: size))
        // Soil dissolves into paper instead of cutting a straight line across the phone.
        for edge in [CGFloat(0.16), CGFloat(0.84)] {
            let centre = CGPoint(x: size.width * edge, y: floor)
            graphics.fill(wash, with: .radialGradient(
                Gradient(colors: [moss.opacity(0.29 * light), moss.opacity(0.09 * light), .clear]),
                center: centre, startRadius: 0, endRadius: min(size.width * 0.24, size.height * 0.46)))
        }

        let reach = RecordingGrowth.canopy(level)
        for vine in vines {
            vine.draw(&graphics, size: size, growth: reach, stem: moss.opacity(0.88))
        }

        let seedlings = IdleBloom.stage(level, from: 0.025, to: 0.24)
        for (name, x) in [("grass-mid", CGFloat(0.18)), ("sprig", 0.32), ("grass-moss", 0.8)] {
            Botany.draw(name, in: &graphics, at: CGPoint(x: x * size.width, y: floor),
                        width: 21 * CGFloat(seedlings), opacity: seedlings * (1 - 0.65 * reach))
        }

        for side in banks.indices {
            let right = side == 1
            let growth = RecordingGrowth.shelter(level, right: right)
            let fraction = CGFloat(growth)
            guard let bank = banks[side], growth > 0.001 else { continue }
            let width = min(size.width * 0.4, size.height * 0.68) * (0.52 + 0.48 * fraction)
            let height = width * bank.ratio
            let x = right ? size.width - width + 12 * (1 - fraction) : -12 * (1 - fraction)
            var layer = graphics
            layer.opacity *= growth
            layer.draw(bank.art, in: CGRect(x: x, y: floor - height + 1, width: width, height: height))
        }

        let close = IdleBloom.stage(level, from: 0.44, to: 0.9)
        guard close > 0.001 else { return }
        var foreground = graphics
        foreground.addFilter(.blur(radius: 4))
        let width = min(61, size.height * 0.36) * CGFloat(close)
        let bend = sway > 0 ? CGFloat(sin(time * 0.8) * sway) * 0.055 : 0
        Botany.draw("leaf-round", in: &foreground, at: CGPoint(x: -25, y: floor + 1),
                    width: width, angle: -0.54 + bend, anchor: .leading, opacity: 0.63 * close)
        Botany.draw("leaf-sage", in: &foreground, at: CGPoint(x: size.width + 25, y: floor - 3),
                    width: width, angle: -2.59 - bend, anchor: .leading, opacity: 0.63 * close)
    }
}
