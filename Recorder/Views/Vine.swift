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
            Self.leaf(&graphics, at: base, angle: along + side * 0.95, length: 14 * CGFloat(unfurl),
                      colour: Self.leafColours[index % Self.leafColours.count])
        }
        if let bud, local > 0.97, let tip = grown.currentPoint {
            let radius = 3.4 * CGFloat((local - 0.97) / 0.03)
            graphics.fill(Path(ellipseIn: CGRect(x: tip.x - radius, y: tip.y - radius, width: radius * 2, height: radius * 2)),
                          with: .color(Color(uiColor: bud)))
        }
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

    /// The Library's frame: vines curl in from the margins, kept clear of the header and the player.
    static let library: [Vine] = [
        Vine(points: [CGPoint(x: -0.02, y: 0.64), CGPoint(x: 0.035, y: 0.57), CGPoint(x: 0.015, y: 0.49),
                      CGPoint(x: 0.05, y: 0.41), CGPoint(x: 0.02, y: 0.33), CGPoint(x: 0.045, y: 0.26),
                      CGPoint(x: 0.085, y: 0.235), CGPoint(x: 0.09, y: 0.27), CGPoint(x: 0.065, y: 0.28)],
             leaves: [0.12, 0.25, 0.38, 0.5, 0.62, 0.74], bud: Palette.orange),
        Vine(points: [CGPoint(x: 1.02, y: 0.13), CGPoint(x: 0.965, y: 0.18), CGPoint(x: 0.985, y: 0.26),
                      CGPoint(x: 0.955, y: 0.33), CGPoint(x: 0.98, y: 0.41), CGPoint(x: 0.95, y: 0.47),
                      CGPoint(x: 0.915, y: 0.485), CGPoint(x: 0.91, y: 0.45), CGPoint(x: 0.935, y: 0.44)],
             delay: 0.08, leaves: [0.15, 0.3, 0.45, 0.6, 0.72], bud: Palette.paper),
        Vine(points: [CGPoint(x: 1.02, y: 0.66), CGPoint(x: 0.97, y: 0.61), CGPoint(x: 0.985, y: 0.56),
                      CGPoint(x: 0.955, y: 0.52), CGPoint(x: 0.93, y: 0.535), CGPoint(x: 0.94, y: 0.565)],
             delay: 0.3, leaves: [0.2, 0.45, 0.7], bud: Palette.orange, width: 1.8),
        Vine(points: [CGPoint(x: -0.02, y: 0.14), CGPoint(x: 0.03, y: 0.18), CGPoint(x: 0.015, y: 0.23),
                      CGPoint(x: 0.04, y: 0.255)],
             delay: 0.45, leaves: [0.3, 0.6, 0.85], width: 1.6),
        Vine(points: [CGPoint(x: -0.02, y: 0.55), CGPoint(x: 0.05, y: 0.53), CGPoint(x: 0.085, y: 0.555),
                      CGPoint(x: 0.07, y: 0.58)],
             delay: 0.6, leaves: [0.4, 0.8], bud: Palette.paper, width: 1.6),
    ]
}
