import SwiftUI
import UIKit

/// Deterministic pseudo-randomness for organic shapes: the same seed always gives the same shape, so
/// nothing reshuffles between renders (DESIGN §4).
enum Seeded {
    /// A value in 0..<1 (SplitMix64).
    static func unit(_ seed: UInt64) -> CGFloat {
        var x = seed &+ 0x9E37_79B9_7F4A_7C15
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        return CGFloat(x >> 11) / CGFloat(UInt64(1) << 53)
    }

    /// A stable seed for a string (FNV-1a), unlike `hashValue`, which changes every launch.
    static func seed(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }
}

/// A soft irregular blob that fits its frame: a circle whose radius wobbles at seven fixed angles,
/// joined with a closed Catmull-Rom curve.
struct BlobShape: Shape {
    var seed: UInt64
    var wobble: CGFloat = 0.09

    func path(in rect: CGRect) -> Path {
        let count = 7
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radiusX = rect.width / 2 / (1 + wobble)
        let radiusY = rect.height / 2 / (1 + wobble)
        let phase = Seeded.unit(seed) * 2 * .pi
        let points = (0..<count).map { index -> CGPoint in
            let angle = phase + CGFloat(index) / CGFloat(count) * 2 * .pi
            let scale = 1 - wobble + 2 * wobble * Seeded.unit(seed &+ UInt64(index + 1))
            return CGPoint(x: center.x + cos(angle) * radiusX * scale, y: center.y + sin(angle) * radiusY * scale)
        }
        return Path.closedCatmullRom(points)
    }
}

/// A nearly straight line with a slight hand-drawn waver, for section dividers.
struct WobblyLine: Shape {
    var seed: UInt64

    func path(in rect: CGRect) -> Path {
        let step: CGFloat = 28
        let count = max(2, Int(rect.width / step) + 1)
        let points = (0...count).map { index -> CGPoint in
            let x = rect.minX + rect.width * CGFloat(index) / CGFloat(count)
            let y = rect.midY + (Seeded.unit(seed &+ UInt64(index)) - 0.5) * min(rect.height, 1.6)
            return CGPoint(x: x, y: y)
        }
        var path = Path()
        path.addSmoothCurve(through: points)
        return path
    }
}

/// The fleece panel (DESIGN §7) before it's melted: the panel body plus, for each lobe, a broad low
/// shoulder, a curving waisted neck and a bulbous head. `FleecePanelFill` blurs this and cuts it at half
/// opacity (metaballs), so shoulders, necks, heads and panel merge into one soft silhouette, like the
/// panel itself stretching into lava-lamp blobs.
///
/// A quiet lobe's head sits mostly inside the panel, a low bump; a loud one rises on its neck until the
/// head's top touches the top of the lobe zone, never above it.
struct FleecePanelShape: Shape {
    struct Lobe: Equatable {
        /// Centre, in points from the shape's left edge.
        var x: CGFloat
        /// 0...1 of the lobe zone.
        var height: CGFloat
        /// Half of the lobe's footprint, in points.
        var halfWidth: CGFloat
        /// -1...1: how far the head leans sideways off its neck as it rises.
        var lean: CGFloat = 0
        /// Head width over height: above 1 is a squat bulb.
        var aspect: CGFloat = 1
    }

    /// A lobe's head: centre `x`, `lift` above the panel's resting top edge (negative is inside the
    /// panel), its radius, and the neck's half width.
    struct Head: Equatable {
        var x: CGFloat
        var lift: CGFloat
        var radius: CGFloat
        var neck: CGFloat
    }

    var lobes: [Lobe]
    /// The zone above the panel's resting top edge that lobes can rise into.
    var lobeHeight: CGFloat
    var cornerRadius: CGFloat = 30

    /// The blur that melts the pieces together. Necks stay wider than this, so a head never comes loose.
    static let melt: CGFloat = 10

    static func head(for lobe: Lobe, lobeHeight: CGFloat) -> Head {
        let swell = min(max(lobe.height, 0), 1)
        // Heads swell a lot with the sound, so the motion reads clearly.
        let radius = max(1, min(lobe.halfWidth * (0.32 + 0.45 * swell), lobeHeight * 0.44))
        let rest = -radius * 0.8
        let lift = rest + swell * (lobeHeight - radius - rest)
        let neck = min(max(radius * 0.55, melt * 1.3), radius)
        return Head(x: lobe.x + lobe.lean * radius * 0.6 * swell, lift: lift, radius: radius, neck: neck)
    }

    func path(in rect: CGRect) -> Path {
        let top = rect.minY + lobeHeight
        let body = CGRect(x: rect.minX, y: top, width: rect.width, height: max(0, rect.maxY - top))
        var path = Path(roundedRect: body, cornerRadius: min(cornerRadius, body.height / 2), style: .continuous)
        for lobe in lobes where lobe.halfWidth > 0 {
            let head = Self.head(for: lobe, lobeHeight: lobeHeight)
            let foot = rect.minX + lobe.x
            // A broad, low shoulder under each lobe, kept inside the panel's sides; neighbours' shoulders
            // overlap and melt into one rolling edge, which is all that shows in silence.
            let reach = min(lobe.halfWidth * 1.2, foot - rect.minX, rect.maxX - foot)
            let rise = min(4 + 0.3 * max(head.lift + head.radius, 0), lobeHeight * 0.45)
            if reach > 0 {
                path.addEllipse(in: CGRect(x: foot - reach, y: top - rise, width: reach * 2, height: rise * 2))
            }
            // The head: a bulb, squat on broad lobes. It may hang a little past the panel's side (the
            // canvas overhang covers that), never further.
            let headWidth = max(head.radius * lobe.aspect, lobe.halfWidth * 0.55)
            let centre = CGPoint(x: min(max(rect.minX + head.x, rect.minX + headWidth * 0.6), rect.maxX - headWidth * 0.6),
                                 y: top - head.lift)
            path.addEllipse(in: CGRect(x: centre.x - headWidth, y: centre.y - head.radius,
                                       width: headWidth * 2, height: head.radius * 2))
            guard head.lift > 0 else { continue }
            // The neck rises straight off the shoulder, then curves over to the leaning head, a little
            // waisted in the middle (still wider than the melt there, so the head never comes loose).
            let base = top + Self.melt
            let bend = CGPoint(x: foot + (centre.x - foot) * 0.15, y: (base + centre.y) / 2)
            path.move(to: CGPoint(x: foot - head.neck * 1.4, y: base))
            path.addQuadCurve(to: CGPoint(x: centre.x - head.neck, y: centre.y),
                              control: CGPoint(x: bend.x - head.neck * 0.8, y: bend.y))
            path.addLine(to: CGPoint(x: centre.x + head.neck, y: centre.y))
            path.addQuadCurve(to: CGPoint(x: foot + head.neck * 1.4, y: base),
                              control: CGPoint(x: bend.x + head.neck * 0.8, y: bend.y))
            path.closeSubpath()
        }
        return path
    }
}

extension Path {
    /// A smooth closed curve through `points` (Catmull-Rom as cubic Béziers).
    static func closedCatmullRom(_ points: [CGPoint]) -> Path {
        var path = Path()
        let count = points.count
        guard count > 2 else { return path }
        path.move(to: points[0])
        for index in 0..<count {
            let p0 = points[(index - 1 + count) % count]
            let p1 = points[index]
            let p2 = points[(index + 1) % count]
            let p3 = points[(index + 2) % count]
            let control1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let control2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: control1, control2: control2)
        }
        path.closeSubpath()
        return path
    }

    /// Starts a new open curve at the first point and passes smoothly through the rest.
    mutating func addSmoothCurve(through points: [CGPoint]) {
        guard let first = points.first else { return }
        move(to: first)
        continueSmoothCurve(through: points)
    }

    /// Continues from `points[0]` (the current point) with quadratic curves through the midpoints, which
    /// is smooth (C1) and ends exactly on the last point.
    mutating func continueSmoothCurve(through points: [CGPoint]) {
        guard points.count > 1 else { return }
        for index in 1..<points.count - 1 {
            let current = points[index], next = points[index + 1]
            addQuadCurve(to: CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2), control: current)
        }
        if let last = points.last {
            addLine(to: last)
        }
    }
}

/// The panel's fill: a vertical gradient, warm light pooling over the top right and a soft shade low on
/// the left (the mockups' diagonal moss-to-butter wash), and the fleece nap under soft light, cut to the melted
/// silhouette of `FleecePanelShape`, so lobes and panel are one fabric with no seam (DESIGN §3, §7).
/// `lobes` gets the panel width and is called once per draw.
///
/// The canvas overhangs the panel by `overhang` on every side, so the blur never meets the canvas edge
/// (which would shave the panel's sides and the lobes' heads flat).
struct FleecePanelFill: View {
    var palette: PanelPalette
    var lobeHeight: CGFloat
    var lobes: (CGFloat) -> [FleecePanelShape.Lobe]

    /// `Resources/fleece@3x.png`: a seamless, mid-grey soft nap, neutral under soft light. At @3x one
    /// texture pixel is one screen pixel on the iPhone, so the fibres stay sharp.
    private static let fleece: Image? = UIImage(named: "fleece").map { Image(uiImage: $0) }
    private static let overhang: CGFloat = 24

    var body: some View {
        Canvas { context, size in
            let inset = Self.overhang
            let panel = CGRect(x: inset, y: inset, width: max(0, size.width - 2 * inset),
                               height: max(0, size.height - 2 * inset))
            let blobs = FleecePanelShape(lobes: lobes(panel.width), lobeHeight: lobeHeight).path(in: panel)
            let everything = Path(CGRect(origin: .zero, size: size))
            guard panel.width > 0, panel.height > 0 else { return }
            let split = min(0.9, max(0, lobeHeight / panel.height))
            // Separation from the page without a sticker-like outline. The shadow follows the same
            // melted silhouette as the fabric, including the changing crest and sidewalls.
            context.drawLayer { ambient in
                ambient.translateBy(x: -1, y: 5)
                ambient.addFilter(.blur(radius: 6))
                ambient.addFilter(.alphaThreshold(min: 0.5, color: .black.opacity(0.16)))
                ambient.addFilter(.blur(radius: FleecePanelShape.melt))
                ambient.fill(blobs, with: .color(.white))
            }
            context.drawLayer { fabric in
                fabric.fill(everything, with: .linearGradient(
                    Gradient(stops: [
                        .init(color: palette.tip, location: 0),
                        .init(color: palette.surface, location: split),
                        .init(color: palette.base, location: 1),
                    ]),
                    startPoint: CGPoint(x: panel.maxX, y: panel.minY),
                    endPoint: CGPoint(x: panel.minX + panel.width * 0.26, y: panel.maxY)))
                // A broad amber key, not a coloured spot. The inner rim below makes this light roll
                // over each crest as the silhouette moves.
                fabric.fill(everything, with: .radialGradient(
                    Gradient(stops: [.init(color: palette.glow, location: 0),
                                     .init(color: palette.glow.opacity(0.45), location: 0.5),
                                     .init(color: .clear, location: 1)]),
                    center: CGPoint(x: panel.minX + panel.width * 0.83, y: panel.minY + lobeHeight * 0.19),
                    startRadius: 0, endRadius: max(lobeHeight * 1.6, panel.width * 0.48)))
                fabric.fill(everything, with: .radialGradient(
                    Gradient(colors: [Color.black.opacity(0.13), .clear]),
                    center: CGPoint(x: panel.minX + panel.width * 0.19, y: panel.maxY),
                    startRadius: 0, endRadius: panel.width * 0.62))
                // Volume, like stuffed fleece (2.png): a soft shade inside the lower edges and a warm rim
                // inside the upper ones, each from a blurred copy of the silhouette shifted the other way.
                fabric.drawLayer { shade in
                    shade.fill(everything, with: .color(.black.opacity(0.32)))
                    shade.blendMode = .destinationOut
                    shade.addFilter(.blur(radius: 16))
                    shade.translateBy(x: 7, y: -12)
                    shade.fill(blobs, with: .color(.white))
                }
                fabric.drawLayer { rim in
                    let linen = Color(uiColor: Palette.paper)
                    rim.fill(everything, with: .linearGradient(
                        Gradient(stops: [.init(color: linen.opacity(0.72), location: 0),
                                         .init(color: linen.opacity(0.34), location: 0.43),
                                         .init(color: .clear, location: 1)]),
                        startPoint: CGPoint(x: panel.maxX, y: panel.minY),
                        endPoint: CGPoint(x: panel.midX, y: panel.minY + lobeHeight + 38)))
                    rim.blendMode = .destinationOut
                    rim.addFilter(.blur(radius: 11))
                    rim.translateBy(x: -5, y: 9)
                    rim.fill(blobs, with: .color(.white))
                }
                if let fleece = Self.fleece {
                    var nap = fabric
                    nap.blendMode = .softLight
                    nap.opacity = 0.84
                    nap.fill(everything, with: .tiledImage(fleece))
                }
                // Keep the fabric only inside the melted silhouette. Filters apply in reverse order of
                // adding: blur to melt, cut at half opacity, then a hair of blur to smooth the cut edge.
                fabric.blendMode = .destinationIn
                fabric.drawLayer { mask in
                    mask.addFilter(.blur(radius: 0.5))
                    mask.addFilter(.alphaThreshold(min: 0.5, color: .white))
                    mask.addFilter(.blur(radius: FleecePanelShape.melt))
                    mask.fill(blobs, with: .color(.white))
                }
            }
        }
        .padding(-Self.overhang)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
