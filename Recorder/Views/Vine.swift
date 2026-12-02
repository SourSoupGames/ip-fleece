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
    func draw(_ graphics: inout GraphicsContext, size: CGSize, growth: Double, stem: Color, relief: Bool = false) {
        let local = min(max((growth - delay) / max(1 - delay, 0.01), 0), 1)
        guard local > 0, points.count > 1 else { return }
        var path = Path()
        path.addSmoothCurve(through: points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
        if relief {
            // The darker underside separates the vine from the golden wash without brightening row text.
            var shade = graphics
            shade.translateBy(x: 0.4, y: 0.9)
            shade.stroke(path.trimmedPath(from: 0, to: local),
                         with: .color(Color(uiColor: UIColor(rgb: 0x203C28)).opacity(0.63)),
                         style: StrokeStyle(lineWidth: width * 0.68, lineCap: .round, lineJoin: .round))
        }
        // Tapered: thinner passes run further out, so the root is thickest.
        for (reach, scale) in [(1.0, 0.5), (0.65, 0.78), (0.3, 1.0)] {
            let grown = path.trimmedPath(from: 0, to: local * reach)
            graphics.stroke(grown, with: .color(stem),
                            style: StrokeStyle(lineWidth: width * scale, lineCap: .round, lineJoin: .round))
        }
        if relief {
            var light = graphics
            light.translateBy(x: -0.6, y: -0.65)
            light.stroke(path.trimmedPath(from: 0, to: local),
                         with: .color(Color(uiColor: UIColor(rgb: 0xD6DEA5)).opacity(0.42)),
                         style: StrokeStyle(lineWidth: 0.95, lineCap: .round, lineJoin: .round))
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

    /// An asymmetric garden in screen coordinates. All stems start outside the canvas, so when
    /// playback first grows them, they enter the frame instead of sprouting mid-air behind a row.
    /// Use one seed per real Library visit; a playback restart or list update does not change it.
    static func library(seed: UInt64) -> [Vine] {
        var cursor = seed
        func sample(_ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
            cursor &+= 1
            return lower + (upper - lower) * Seeded.unit(cursor)
        }
        func p(_ u: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: u, y: y) }

        // u measures inward from whichever margin this stem lives on. Width and height radii differ
        // so the coils read as nearly round on a portrait phone.
        func curl(_ lead: [CGPoint], right: Bool, angle: CGFloat, turns: CGFloat,
                  radius: CGFloat, clockwise: Bool) -> [CGPoint] {
            var result = lead
            if let join = lead.last {
                let radiusY = radius * 0.47
                let x = join.x - radius * cos(angle)
                let y = join.y - radiusY * sin(angle)
                let sweep = 2 * CGFloat.pi * turns * (clockwise ? 1 : -1)
                let steps = 15
                for index in 1...steps {
                    let t = CGFloat(index) / CGFloat(steps)
                    let theta = angle + sweep * t
                    let taper = 1 - 0.84 * t
                    result.append(p(x + radius * taper * cos(theta), y + radiusY * taper * sin(theta)))
                }
            }
            return right ? result.map { p(1 - $0.x, $0.y) } : result
        }

        let tallRight = sample(0, 1) < 0.5
        var vines: [Vine] = []
        for right in [false, true] {
            let tall = right == tallRight
            let tipY = tall ? sample(0.15, 0.25) : sample(0.30, 0.44)
            let wobble = sample(0.014, 0.036)
            let join = p(sample(0.125, 0.160), tipY)
            let lead = [p(sample(0.025, 0.095), 1.04),
                        p(0.060 + wobble, 0.87),
                        p(0.028, 0.73),
                        p(0.074 + wobble, 0.61),
                        p(0.038, (0.61 + tipY) / 2),
                        p(join.x, tipY + 0.066),
                        join]
            vines.append(Vine(points: curl(lead, right: right, angle: 0, turns: sample(0.91, 1.20),
                                           radius: sample(0.043, 0.060), clockwise: false),
                              delay: tall ? 0 : 0.07,
                              leaves: [0.11, 0.19, 0.26, 0.33, 0.41, 0.51, 0.60, 0.69, 0.78, 0.86],
                              blossoms: tall ? [0.44, 0.75] : [0.54],
                              width: sample(4.4, 5.4), leafSize: sample(17, 21)))
        }

        // Smaller hooked tendrils enter from the sides, staggered between left and right. Their
        // varying pitch makes them feel more like botanical growth than a set of row rules.
        let rightFirst = sample(0, 1) < 0.5
        let count = sample(0, 1) < 0.52 ? 4 : 3
        for index in 0..<count {
            let right = index.isMultiple(of: 2) == rightFirst
            let rootY = 0.25 + CGFloat(index) * 0.145 + sample(-0.04, 0.04)
            let pitch = sample(0, 1) < 0.58 ? -CGFloat(1) : 1
            let join = p(sample(0.112, 0.213), rootY + pitch * sample(0.035, 0.071))
            let lead = [p(-0.045, rootY), p(0.036, rootY + pitch * 0.005),
                        p(join.x - 0.040, join.y), join]
            let turnDown = pitch > 0
            let angle = turnDown ? -CGFloat.pi / 2 : CGFloat.pi / 2
            vines.append(Vine(points: curl(lead, right: right, angle: angle,
                                           turns: sample(0.83, 1.20), radius: sample(0.032, 0.050),
                                           clockwise: turnDown),
                              delay: 0.22 + Double(index) * 0.08 + Double(sample(0, 0.06)),
                              leaves: [0.21, 0.40, 0.57, 0.76],
                              blossoms: index.isMultiple(of: 2) ? [0.52] : [],
                              width: sample(2.8, 3.9), leafSize: sample(13, 17)))
        }

        // A hanging curl keeps the canvas feeling attached above the header, too.
        let right = sample(0, 1) < 0.7
        let at = sample(0.115, 0.235)
        let tip = p(at + sample(0.055, 0.115), sample(0.095, 0.155))
        let lead = [p(at, -0.055), p(at - 0.024, 0.04), p(tip.x - 0.085, tip.y - 0.035), tip]
        vines.append(Vine(points: curl(lead, right: right, angle: -CGFloat.pi / 3,
                                       turns: sample(0.92, 1.17), radius: sample(0.046, 0.060), clockwise: true),
                          delay: 0.14, leaves: [0.20, 0.37, 0.51, 0.69, 0.82], blossoms: [0.47],
                          width: sample(3.1, 4.1), leafSize: 16))
        return vines
    }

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
                // Most rows grow a sprig, each at its own point in the bloom.
                guard growth > 0, Seeded.unit(seed &+ 1) < 0.85 else { return }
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
