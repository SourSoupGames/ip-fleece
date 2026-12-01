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

/// The fleece panel (DESIGN §7): a rounded panel whose top edge swells into soft lobes, drawn as one
/// closed path so lobes and panel are a single silhouette with no seam.
///
/// The top edge is a 1-D metaball field. Each lobe is an elliptical dome (round top, steep sides, like the
/// mockups); domes combine by a soft maximum (cube root of the sum of cubes), so overlapping neighbours
/// merge into broad necks, and a light smoothing pass turns each foot and neck into a liquid fillet
/// instead of a sharp V.
struct FleecePanelShape: Shape {
    struct Lobe: Equatable {
        /// Centre, in points from the shape's left edge.
        var x: CGFloat
        /// 0...1 of the lobe zone.
        var height: CGFloat
        /// Half of the dome's base, in points.
        var halfWidth: CGFloat
    }

    var lobes: [Lobe]
    /// The zone above the panel's resting top edge that lobes can rise into.
    var lobeHeight: CGFloat
    var cornerRadius: CGFloat = 30

    /// One dome at most this tall, so two merged at full height still fit the zone.
    static let maxLobe: CGFloat = 0.82
    private static let sampleSpacing: CGFloat = 4
    /// Smoothing radius, in samples: about 6 points of fillet at feet and necks, small enough to keep
    /// the necks between lobes distinct.
    private static let smoothing = 2

    func path(in rect: CGRect) -> Path {
        let top = rect.minY + lobeHeight
        let radius = max(0, min(cornerRadius, (rect.maxY - top) / 2, rect.width / 4))
        let left = rect.minX, right = rect.maxX
        let edgeStart = left + radius, edgeEnd = right - radius
        let samples = max(8, Int((edgeEnd - edgeStart) / Self.sampleSpacing))
        let xs = (0...samples).map { edgeStart + (edgeEnd - edgeStart) * CGFloat($0) / CGFloat(samples) }

        let raw = xs.map { x -> CGFloat in
            var sum: CGFloat = 0
            for lobe in lobes where lobe.halfWidth > 0 && lobe.height > 0 {
                let u = (x - rect.minX - lobe.x) / lobe.halfWidth
                guard abs(u) < 1 else { continue }
                let dome = min(lobe.height, 1) * Self.maxLobe * lobeHeight * (1 - u * u).squareRoot()
                sum += dome * dome * dome
            }
            return CGFloat(pow(Double(sum), 1.0 / 3.0))
        }
        let lift = Self.smoothed(raw).map { min($0, lobeHeight) }
        let edge = zip(xs, lift).map { CGPoint(x: $0, y: top - $1) }
        guard let first = edge.first, let last = edge.last else { return Path(rect) }

        var path = Path()
        path.move(to: CGPoint(x: left, y: rect.maxY - radius))
        path.addLine(to: CGPoint(x: left, y: top + radius))
        // Top corners curve up into the edge, so a lobe near a corner rises straight out of the side.
        path.addQuadCurve(to: first, control: CGPoint(x: left, y: first.y))
        path.continueSmoothCurve(through: edge)
        path.addQuadCurve(to: CGPoint(x: right, y: top + radius), control: CGPoint(x: right, y: last.y))
        path.addLine(to: CGPoint(x: right, y: rect.maxY - radius))
        path.addArc(tangent1End: CGPoint(x: right, y: rect.maxY), tangent2End: CGPoint(x: right - radius, y: rect.maxY),
                    radius: radius)
        path.addLine(to: CGPoint(x: left + radius, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: left, y: rect.maxY), tangent2End: CGPoint(x: left, y: rect.maxY - radius),
                    radius: radius)
        path.closeSubpath()
        return path
    }

    /// A small triangular blur; the ends repeat their edge value.
    private static func smoothed(_ values: [CGFloat]) -> [CGFloat] {
        let count = values.count
        guard count > 2 else { return values }
        return (0..<count).map { index in
            var total: CGFloat = 0, weights: CGFloat = 0
            for offset in -smoothing...smoothing {
                let weight = CGFloat(smoothing + 1 - abs(offset))
                total += values[min(max(index + offset, 0), count - 1)] * weight
                weights += weight
            }
            return total / weights
        }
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

/// The panel's fill, drawn in one `Canvas` pass: a vertical gradient across the whole silhouette,
/// lobes included, then the fleece nap under soft light, so waveform and panel read as one fabric
/// (DESIGN §3, §7). `lobes` gets the panel width and is called once per draw.
struct FleecePanelFill: View {
    var palette: PanelPalette
    var lobeHeight: CGFloat
    var lobes: (CGFloat) -> [FleecePanelShape.Lobe]

    /// `Resources/fleece@3x.png`: a seamless, mid-grey heathered nap, neutral under soft light. At @3x one
    /// texture pixel is one screen pixel on the iPhone, so the fibres stay sharp.
    private static let fleece: Image? = UIImage(named: "fleece").map { Image(uiImage: $0) }

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let path = FleecePanelShape(lobes: lobes(size.width), lobeHeight: lobeHeight).path(in: rect)
            let split = size.height > 0 ? min(0.9, max(0, lobeHeight / size.height)) : 0
            context.fill(path, with: .linearGradient(
                Gradient(stops: [
                    .init(color: palette.tip, location: 0),
                    .init(color: palette.surface, location: split),
                    .init(color: palette.base, location: 1),
                ]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            if let fleece = Self.fleece {
                var nap = context
                nap.blendMode = .softLight
                nap.opacity = 0.95
                nap.fill(path, with: .tiledImage(fleece))
            }
        }
        .accessibilityHidden(true)
    }
}
