import SwiftUI
import UIKit

/// The botanical sprites cut from the user's asset sheet (`tools/cut_botany.py`, new-mockups/assets.png).
/// Leaves are stored with the stem on the left and the tip pointing right.
enum Botany {
    static let leaves = ["leaf-sage", "leaf-round", "leaf-sage", "leaf-round", "leaf-gold"]
    static let flowers = ["flower-white", "flower-red", "flower-yellow"]

    private static let names = [
        "leaf-sage", "leaf-round", "leaf-gold", "leaf-rust", "leaf-oak", "sprout",
        "flower-white", "flower-yellow", "flower-red", "flower-tulip", "berries-yellow", "berries-red",
        "mushroom-big", "mushroom-orange", "mushroom-pair", "mushroom-yellow", "mushroom-red", "mushroom-tan",
        "grass-small", "grass-mid", "grass-wide", "grass-tall", "sprig", "grass-moss",
        "moss-big", "moss-small", "pebbles",
    ]

    /// Each sprite with its size in points, loaded once. A missing file just isn't drawn.
    private static let sprites: [String: (image: Image, size: CGSize)] = {
        var result: [String: (Image, CGSize)] = [:]
        for name in names {
            if let image = UIImage(named: "botany-\(name)") {
                result[name] = (Image(uiImage: image), image.size)
            }
        }
        return result
    }()

    /// Draws sprite `name` `width` points wide, with `anchor` (a point of the sprite, 0...1) placed at
    /// `point` and the sprite turned `angle` radians about it.
    static func draw(_ name: String, in graphics: inout GraphicsContext, at point: CGPoint, width: CGFloat,
                     angle: CGFloat = 0, anchor: UnitPoint = .bottom, opacity: Double = 1) {
        guard width > 0.5, opacity > 0.01, let sprite = sprites[name], sprite.size.width > 0 else { return }
        let height = width * sprite.size.height / sprite.size.width
        var context = graphics
        context.translateBy(x: point.x, y: point.y)
        if angle != 0 { context.rotate(by: .radians(Double(angle))) }
        context.opacity *= opacity
        context.draw(sprite.image, in: CGRect(x: -anchor.x * width, y: -anchor.y * height, width: width, height: height))
    }
}

/// A hand-drawn stem that grows along an authored curve, unfurling sprite leaves and opening flowers as
/// it passes them (DESIGN §6: vines grow, not fade in). Points are in 0...1 of the canvas, so one
/// composition fits any screen. The stem tapers from its root like the sheet's ink vines.
struct Vine {
    var points: [CGPoint]
    /// The share of the overall growth that passes before this vine starts (later vines are branches).
    var delay: Double = 0
    /// Where leaves sit along the vine, 0...1; they alternate sides.
    var leaves: [Double] = []
    /// Where small flowers open along the vine, 0...1.
    var blossoms: [Double] = []
    /// A flower sprite at the tip once fully grown.
    var bud: String?
    var width: CGFloat = 2.2
    /// Leaf length in points (they vary a little around it).
    var leafSize: CGFloat = 15

    /// `growth` is 0...1 for the whole composition.
    func draw(_ graphics: inout GraphicsContext, size: CGSize, growth: Double, stem: Color) {
        let local = min(max((growth - delay) / max(1 - delay, 0.01), 0), 1)
        guard local > 0, points.count > 1 else { return }
        var path = Path()
        path.addSmoothCurve(through: points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
        // Tapered: thinner passes run further out, so the root is thickest.
        for (reach, scale) in [(1.0, 0.5), (0.65, 0.78), (0.3, 1.0)] {
            let grown = path.trimmedPath(from: 0, to: local * reach)
            graphics.stroke(grown, with: .color(stem),
                            style: StrokeStyle(lineWidth: width * scale, lineCap: .round, lineJoin: .round))
        }
        // Points may start a little off screen (negative), so shift before converting.
        let seed = UInt64(points.count) &* 13 &+ UInt64(max(0, (points[0].x + 1) * 1000)) &* 7
        for (index, at) in leaves.enumerated() {
            let unfurl = min(max((local - at) / 0.1, 0), 1)
            guard unfurl > 0, let hit = Self.point(on: path, at: at) else { continue }
            let (base, along) = hit
            let side: CGFloat = index % 2 == 0 ? 1 : -1
            // Sizes and kinds vary along the vine, so it doesn't look stamped.
            let length = leafSize * (0.75 + 0.5 * Seeded.unit(seed &+ UInt64(index) &* 97))
            Botany.draw(Botany.leaves[(index + Int(seed % 3)) % Botany.leaves.count], in: &graphics, at: base,
                        width: length * CGFloat(unfurl), angle: along + side * 0.85, anchor: UnitPoint(x: 0.02, y: 0.5))
        }
        for (index, at) in blossoms.enumerated() {
            let open = min(max((local - at - 0.04) / 0.08, 0), 1)
            guard open > 0, let centre = Self.point(on: path, at: at)?.0 else { continue }
            Botany.draw(Botany.flowers[(index + Int(seed % 2)) % Botany.flowers.count], in: &graphics, at: centre,
                        width: leafSize * 0.75 * CGFloat(open), anchor: .center)
        }
        if let bud, local > 0.95, let tip = path.trimmedPath(from: 0, to: local).currentPoint {
            Botany.draw(bud, in: &graphics, at: tip, width: leafSize * CGFloat((local - 0.95) / 0.05), anchor: .center)
        }
    }

    /// The point `at` (0...1) along `path` and the direction of travel there.
    private static func point(on path: Path, at: Double) -> (CGPoint, CGFloat)? {
        guard let point = path.trimmedPath(from: 0, to: at).currentPoint else { return nil }
        let behind = path.trimmedPath(from: 0, to: max(0.001, at - 0.015)).currentPoint ?? point
        return (point, atan2(point.y - behind.y, point.x - behind.x))
    }

    /// The Library's overgrowth (new-mockups/4.png), in whole-screen coordinates (status bar to home
    /// indicator): vines climb both margins, hang from the top, run along under the header, and rise
    /// behind the player. Later ones (bigger `delay`) are the branches that fill in as the bloom matures.
    static let library: [Vine] = {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        return [
            // The left margin, climbing from behind the player to the top.
            Vine(points: [p(0.02, 0.86), p(0.05, 0.78), p(0.025, 0.7), p(0.06, 0.61), p(0.03, 0.52),
                          p(0.065, 0.43), p(0.035, 0.34), p(0.06, 0.25), p(0.03, 0.16), p(0.06, 0.08), p(0.04, 0.02)],
                 leaves: [0.06, 0.13, 0.2, 0.28, 0.36, 0.44, 0.52, 0.6, 0.68, 0.77, 0.86, 0.94],
                 blossoms: [0.33, 0.72], width: 2.4),
            // The right margin, hanging from the top corner down to the player.
            Vine(points: [p(0.99, -0.01), p(0.955, 0.08), p(0.975, 0.17), p(0.945, 0.27), p(0.97, 0.37),
                          p(0.94, 0.47), p(0.965, 0.57), p(0.94, 0.67), p(0.96, 0.76), p(0.945, 0.84)],
                 delay: 0.04, leaves: [0.07, 0.15, 0.24, 0.33, 0.42, 0.5, 0.59, 0.68, 0.77, 0.86, 0.95],
                 blossoms: [0.28, 0.62], bud: "flower-red", width: 2.4),
            // Under the header, from the right edge towards the gnome.
            Vine(points: [p(1.02, 0.15), p(0.9, 0.175), p(0.78, 0.165), p(0.66, 0.18), p(0.56, 0.172)],
                 delay: 0.18, leaves: [0.15, 0.35, 0.55, 0.78], bud: "flower-red", width: 1.8, leafSize: 13),
            // Hanging from the top, beside the title.
            Vine(points: [p(0.4, -0.01), p(0.42, 0.04), p(0.39, 0.08), p(0.43, 0.115), p(0.41, 0.13)],
                 delay: 0.25, leaves: [0.25, 0.5, 0.75], width: 1.6, leafSize: 12),
            // Rising behind the player at both ends.
            Vine(points: [p(0.06, 1.0), p(0.12, 0.93), p(0.1, 0.87), p(0.16, 0.83), p(0.22, 0.84)],
                 delay: 0.2, leaves: [0.2, 0.45, 0.7, 0.9], blossoms: [0.6], width: 2, leafSize: 14),
            Vine(points: [p(0.95, 1.0), p(0.88, 0.94), p(0.9, 0.88), p(0.84, 0.85), p(0.79, 0.86)],
                 delay: 0.3, leaves: [0.2, 0.45, 0.7, 0.9], bud: "flower-white", width: 2, leafSize: 14),
            // Curls off the margins, reaching into the gaps between rows.
            Vine(points: [p(0.05, 0.43), p(0.11, 0.41), p(0.16, 0.43), p(0.15, 0.46)],
                 delay: 0.5, leaves: [0.35, 0.7], bud: "flower-white", width: 1.3, leafSize: 11),
            Vine(points: [p(0.95, 0.27), p(0.89, 0.25), p(0.85, 0.27), p(0.86, 0.3)],
                 delay: 0.55, leaves: [0.4, 0.75], bud: "flower-yellow", width: 1.3, leafSize: 11),
            Vine(points: [p(0.045, 0.66), p(0.1, 0.64), p(0.13, 0.67), p(0.11, 0.69)],
                 delay: 0.65, leaves: [0.5], bud: "flower-red", width: 1.2, leafSize: 10),
            Vine(points: [p(0.955, 0.57), p(0.9, 0.55), p(0.87, 0.58), p(0.89, 0.6)],
                 delay: 0.7, leaves: [0.5], bud: "flower-white", width: 1.2, leafSize: 10),
        ]
    }()
}

/// The hand-drawn line under a Library row (new-mockups/4.png): a little askew, and as the Idle Bloom
/// matures some of them sprout a short sprig with leaves and maybe a flower, so the vines seem to
/// follow the gaps between recordings. Decoration only.
struct VineDivider: View {
    let seed: UInt64
    @Environment(IdleBloom.self) private var bloom: IdleBloom?

    var body: some View {
        let grown = bloom?.grown ?? 0
        Sprouting(seed: seed, growth: grown)
            .animation(.easeInOut(duration: 1.6), value: grown)
            .allowsHitTesting(false)
    }

    private struct Sprouting: View, Animatable {
        let seed: UInt64
        var growth: Double

        var animatableData: Double {
            get { growth }
            set { growth = newValue }
        }

        var body: some View {
            Canvas { graphics, size in
                let mid = size.height / 2
                let tilt = (Seeded.unit(seed) - 0.5) * 5
                let count = max(2, Int(size.width / 26))
                let line = (0...count).map { index -> CGPoint in
                    let t = CGFloat(index) / CGFloat(count)
                    return CGPoint(x: size.width * t, y: mid + tilt * (t - 0.5) + (Seeded.unit(seed &+ UInt64(index) &+ 5) - 0.5) * 1.4)
                }
                var path = Path()
                path.addSmoothCurve(through: line)
                graphics.stroke(path, with: .color(Color.fleeceDivider), lineWidth: 1)
                // About two rows in three grow a sprig, each at its own point in the bloom.
                guard growth > 0, Seeded.unit(seed &+ 1) < 0.66 else { return }
                let start = 0.3 + 0.35 * Double(Seeded.unit(seed &+ 2))
                let local = IdleBloom.stage(growth, from: start, to: start + 0.3)
                guard local > 0 else { return }
                let at = 0.2 + 0.6 * Seeded.unit(seed &+ 3)
                let root = CGPoint(x: size.width * at, y: mid + tilt * (at - 0.5))
                let reach = (Seeded.unit(seed &+ 4) < 0.5 ? -1 : 1) * 34 * CGFloat(local)
                var sprig = Path()
                sprig.move(to: root)
                sprig.addQuadCurve(to: CGPoint(x: root.x + reach, y: root.y - 6 * CGFloat(local)),
                                   control: CGPoint(x: root.x + reach * 0.5, y: root.y + 3))
                graphics.stroke(sprig, with: .color(Color(uiColor: UIColor(rgb: 0x8FAA7E))),
                                style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                let tip = sprig.currentPoint ?? root
                let away: CGFloat = reach < 0 ? .pi : 0
                Botany.draw("leaf-sage", in: &graphics, at: CGPoint(x: root.x + reach * 0.45, y: root.y + 1),
                            width: 12 * CGFloat(local), angle: away - 0.9 * (reach < 0 ? -1 : 1), anchor: UnitPoint(x: 0.02, y: 0.5))
                Botany.draw("leaf-round", in: &graphics, at: CGPoint(x: root.x + reach * 0.75, y: root.y - 2),
                            width: 10 * CGFloat(local), angle: away + 0.7 * (reach < 0 ? -1 : 1), anchor: UnitPoint(x: 0.02, y: 0.5))
                if Seeded.unit(seed &+ 6) < 0.6 {
                    let flower = Botany.flowers[Int(Seeded.unit(seed &+ 7) * 3) % 3]
                    Botany.draw(flower, in: &graphics, at: tip, width: 11 * CGFloat(IdleBloom.stage(local, from: 0.6, to: 1)),
                                anchor: .center)
                }
            }
        }
    }
}
