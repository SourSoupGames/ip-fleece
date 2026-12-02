import SwiftUI
import UIKit

/// A hand-drawn stem that grows along an authored curve, unfurling leaves as it passes them (DESIGN §6:
/// vines grow, not fade in). Points are in 0...1 of the canvas, so one composition fits any screen.
/// Drawn in the line style of the environment references: a quick doubled pen stroke, almond leaves
/// with a midrib, the odd bud.
struct Vine {
    var points: [CGPoint]
    /// The share of the overall growth that passes before this vine starts (later vines are branches).
    var delay: Double = 0
    /// Where leaves sit along the vine, 0...1; they alternate sides.
    var leaves: [Double] = []
    /// A small bud at the tip once fully grown: orange or cream.
    var bud: UIColor?
    var width: CGFloat = 2.2
    var colour: Color = Vine.stem

    static let stem = Color(uiColor: UIColor(rgb: 0x9DB08F))
    static let ink = Color(uiColor: UIColor(rgb: 0x1F2D28))
    static let leafColours = [UIColor(rgb: 0xADBBA4), UIColor(rgb: 0x8FA383), UIColor(rgb: 0x7C9572)].map { Color(uiColor: $0) }

    /// `growth` is 0...1 for the whole composition.
    func draw(_ graphics: inout GraphicsContext, size: CGSize, growth: Double) {
        let local = min(max((growth - delay) / max(1 - delay, 0.01), 0), 1)
        guard local > 0, points.count > 1 else { return }
        var path = Path()
        path.addSmoothCurve(through: points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
        let grown = path.trimmedPath(from: 0, to: local)
        graphics.stroke(grown, with: .color(colour.opacity(0.85)),
                        style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        // A thinner second pass a hair off the first, like a quick pen sketch.
        graphics.stroke(grown.offsetBy(dx: 0.9, dy: -0.7), with: .color(colour.opacity(0.45)),
                        style: StrokeStyle(lineWidth: width * 0.45, lineCap: .round))
        for (index, at) in leaves.enumerated() {
            let unfurl = min(max((local - at) / 0.1, 0), 1)
            guard unfurl > 0, let base = path.trimmedPath(from: 0, to: at).currentPoint else { continue }
            let behind = path.trimmedPath(from: 0, to: max(0.001, at - 0.015)).currentPoint ?? base
            let along = atan2(base.y - behind.y, base.x - behind.x)
            let side: CGFloat = index % 2 == 0 ? 1 : -1
            // Leaf sizes vary along the vine, so it doesn't look stamped.
            let size = 10 + 9 * Seeded.unit(UInt64(index) &* 97 &+ UInt64(points.count) &* 13)
            Self.leaf(&graphics, at: base, angle: along + side * 0.95, length: size * CGFloat(unfurl),
                      colour: Self.leafColours[index % Self.leafColours.count])
        }
        if let bud, local > 0.95, let tip = grown.currentPoint {
            Self.flower(&graphics, at: tip, radius: 5 * CGFloat((local - 0.95) / 0.05), petals: Color(uiColor: bud))
        }
    }

    /// A little five-petal flower with a buttercup middle.
    static func flower(_ graphics: inout GraphicsContext, at centre: CGPoint, radius: CGFloat, petals: Color) {
        guard radius > 0.5 else { return }
        for petal in 0..<5 {
            let angle = CGFloat(petal) / 5 * 2 * .pi + 0.3
            let p = CGPoint(x: centre.x + cos(angle) * radius * 0.62, y: centre.y + sin(angle) * radius * 0.62)
            let r = radius * 0.48
            let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            graphics.fill(Path(ellipseIn: rect), with: .color(petals))
            graphics.stroke(Path(ellipseIn: rect), with: .color(ink.opacity(0.25)), lineWidth: 0.6)
        }
        let middle = radius * 0.34
        graphics.fill(Path(ellipseIn: CGRect(x: centre.x - middle, y: centre.y - middle, width: middle * 2, height: middle * 2)),
                      with: .color(Color(uiColor: Palette.buttercup)))
    }

    /// An almond leaf from `base`, pointing along `angle`, with a midrib and a faint outline.
    static func leaf(_ graphics: inout GraphicsContext, at base: CGPoint, angle: CGFloat, length: CGFloat, colour: Color) {
        guard length > 0.5 else { return }
        var leaf = Path()
        leaf.move(to: .zero)
        leaf.addQuadCurve(to: CGPoint(x: length, y: 0), control: CGPoint(x: length * 0.45, y: -length * 0.46))
        leaf.addQuadCurve(to: .zero, control: CGPoint(x: length * 0.55, y: length * 0.4))
        let place = CGAffineTransform(translationX: base.x, y: base.y).rotated(by: angle)
        let placed = leaf.applying(place)
        graphics.fill(placed, with: .color(colour.opacity(0.92)))
        graphics.stroke(placed, with: .color(ink.opacity(0.3)), lineWidth: 0.7)
        var rib = Path()
        rib.move(to: CGPoint(x: length * 0.08, y: 0))
        rib.addLine(to: CGPoint(x: length * 0.78, y: 0))
        graphics.stroke(rib.applying(place), with: .color(ink.opacity(0.35)), lineWidth: 0.8)
    }

    /// The Library's overgrowth, in whole-screen coordinates (status bar to home indicator): vines climb
    /// the margins, hang from the top, cross the middle behind the rows, and rise out of the player. Later
    /// ones (bigger `delay`) are the branches that fill in as the bloom matures.
    static let library: [Vine] = {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        return [
            // The margins.
            Vine(points: [p(-0.02, 0.62), p(0.035, 0.55), p(0.015, 0.47), p(0.05, 0.39), p(0.02, 0.31),
                          p(0.045, 0.24), p(0.085, 0.215), p(0.09, 0.25), p(0.065, 0.26)],
                 leaves: [0.1, 0.22, 0.34, 0.46, 0.58, 0.7, 0.8], bud: Palette.orange),
            Vine(points: [p(1.02, 0.15), p(0.965, 0.2), p(0.985, 0.28), p(0.955, 0.35), p(0.98, 0.43),
                          p(0.95, 0.49), p(0.915, 0.505), p(0.91, 0.47), p(0.935, 0.46)],
                 delay: 0.05, leaves: [0.12, 0.26, 0.4, 0.54, 0.66, 0.78], bud: Palette.paper),
            // Rising out of the player.
            Vine(points: [p(0.13, 0.64), p(0.16, 0.58), p(0.12, 0.52), p(0.17, 0.47), p(0.21, 0.45),
                          p(0.2, 0.48)],
                 delay: 0.12, leaves: [0.15, 0.35, 0.55, 0.75], bud: Palette.buttercup, width: 1.9),
            Vine(points: [p(0.86, 0.64), p(0.82, 0.58), p(0.86, 0.52), p(0.81, 0.46), p(0.84, 0.41),
                          p(0.8, 0.39), p(0.79, 0.42)],
                 delay: 0.2, leaves: [0.14, 0.3, 0.46, 0.62, 0.78], bud: Palette.orange, width: 1.9),
            Vine(points: [p(0.47, 0.64), p(0.5, 0.59), p(0.46, 0.55), p(0.5, 0.52), p(0.53, 0.53)],
                 delay: 0.32, leaves: [0.25, 0.55, 0.8], bud: Palette.paper, width: 1.6),
            // Hanging from the top.
            Vine(points: [p(0.52, 0.06), p(0.5, 0.11), p(0.54, 0.16), p(0.51, 0.22), p(0.55, 0.27),
                          p(0.58, 0.28), p(0.57, 0.25)],
                 delay: 0.22, leaves: [0.15, 0.32, 0.5, 0.66, 0.82], bud: Palette.paper, width: 1.8),
            Vine(points: [p(0.74, 0.06), p(0.76, 0.1), p(0.72, 0.14), p(0.75, 0.19), p(0.72, 0.21)],
                 delay: 0.36, leaves: [0.2, 0.45, 0.7], bud: Palette.orange, width: 1.6),
            Vine(points: [p(0.28, 0.06), p(0.26, 0.09), p(0.3, 0.12), p(0.27, 0.15)],
                 delay: 0.5, leaves: [0.3, 0.65], width: 1.4),
            // Across the middle, behind the rows.
            Vine(points: [p(-0.02, 0.36), p(0.1, 0.33), p(0.2, 0.36), p(0.3, 0.32), p(0.4, 0.35),
                          p(0.46, 0.32), p(0.45, 0.29), p(0.42, 0.3)],
                 delay: 0.42, leaves: [0.12, 0.26, 0.4, 0.55, 0.7, 0.84], bud: Palette.buttercup, width: 1.7),
            Vine(points: [p(1.02, 0.56), p(0.9, 0.53), p(0.8, 0.56), p(0.7, 0.52), p(0.62, 0.55),
                          p(0.58, 0.52), p(0.6, 0.49)],
                 delay: 0.5, leaves: [0.12, 0.28, 0.44, 0.6, 0.76], bud: Palette.orange, width: 1.7),
            Vine(points: [p(1.02, 0.3), p(0.92, 0.27), p(0.84, 0.3), p(0.76, 0.27), p(0.72, 0.3), p(0.74, 0.33)],
                 delay: 0.62, leaves: [0.2, 0.42, 0.64, 0.84], bud: Palette.paper, width: 1.5),
            // Small curls and tendrils off the bigger vines.
            Vine(points: [p(0.05, 0.47), p(0.1, 0.45), p(0.13, 0.47), p(0.115, 0.5)],
                 delay: 0.7, leaves: [0.5], width: 1.2),
            Vine(points: [p(0.955, 0.35), p(0.9, 0.37), p(0.88, 0.4), p(0.9, 0.42)],
                 delay: 0.72, leaves: [0.45], bud: Palette.buttercup, width: 1.2),
            Vine(points: [p(0.3, 0.32), p(0.32, 0.27), p(0.36, 0.26), p(0.35, 0.29)],
                 delay: 0.78, leaves: [0.5], bud: Palette.orange, width: 1.2),
            Vine(points: [p(0.7, 0.52), p(0.68, 0.47), p(0.64, 0.46), p(0.65, 0.49)],
                 delay: 0.82, leaves: [0.5], width: 1.2),
        ]
    }()
}
