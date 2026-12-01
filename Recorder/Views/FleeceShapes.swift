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
/// The top edge is a 1-D metaball field. Each lobe adds a raised-cosine bump (round top, zero slope at
/// its edges), and bumps combine by a soft maximum (cube root of the sum of cubes), so neighbours merge
/// into broad necks instead of stacking into spikes.
struct FleecePanelShape: Shape {
    struct Lobe: Equatable {
        /// Centre, in points from the shape's left edge.
        var x: CGFloat
        /// 0...1 of the lobe zone.
        var height: CGFloat
        /// Half of the bump's base, in points.
        var halfWidth: CGFloat
    }

    var lobes: [Lobe]
    /// The zone above the panel's resting top edge that lobes can rise into.
    var lobeHeight: CGFloat
    var cornerRadius: CGFloat = 30

    /// One bump at most this tall, so two merged at full height still fit the zone.
    static let maxLobe: CGFloat = 0.8

    func path(in rect: CGRect) -> Path {
        let top = rect.minY + lobeHeight
        let radius = max(0, min(cornerRadius, (rect.maxY - top) / 2, rect.width / 4))
        let left = rect.minX, right = rect.maxX
        let edgeStart = left + radius, edgeEnd = right - radius

        func lift(_ x: CGFloat) -> CGFloat {
            var sum: CGFloat = 0
            for lobe in lobes where lobe.halfWidth > 0 {
                let distance = abs(x - rect.minX - lobe.x) / lobe.halfWidth
                guard distance < 1 else { continue }
                let bump = min(max(lobe.height, 0), 1) * Self.maxLobe * (1 + cos(.pi * distance)) / 2
                sum += bump * bump * bump
            }
            return min(CGFloat(pow(Double(sum), 1.0 / 3.0)), 1) * lobeHeight
        }

        let samples = max(8, Int((edgeEnd - edgeStart) / 6))
        let edge = (0...samples).map { index -> CGPoint in
            let x = edgeStart + (edgeEnd - edgeStart) * CGFloat(index) / CGFloat(samples)
            return CGPoint(x: x, y: top - lift(x))
        }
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

    /// The quiet resting edge: small fixed swells, no motion.
    static func restingLobes(width: CGFloat, seed: UInt64 = 7) -> [Lobe] {
        let count = 5
        let spacing = width / CGFloat(count)
        return (0..<count).map { index in
            Lobe(x: spacing * (CGFloat(index) + 0.5),
                 height: 0.1 + 0.08 * Seeded.unit(seed &+ UInt64(index)),
                 halfWidth: spacing * (0.7 + 0.25 * Seeded.unit(seed &+ UInt64(index + 50))))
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

/// The panel's fill: one vertical gradient across the whole silhouette, lobes included, so the
/// waveform and the panel read as one surface (DESIGN §7). `lobes` gets the panel width.
struct FleecePanelFill: View {
    var lobeHeight: CGFloat
    var lobes: (CGFloat) -> [FleecePanelShape.Lobe] = { FleecePanelShape.restingLobes(width: $0) }

    /// The baked fleece nap (`Resources/fleece@2x.png`): a seamless, mid-grey tile that's neutral under
    /// soft light, so it adds texture without shifting the palette.
    private static let fleece: Image? = UIImage(named: "fleece").map { Image(uiImage: $0) }

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let split = height > 0 ? min(0.9, max(0, lobeHeight / height)) : 0
            let shape = FleecePanelShape(lobes: lobes(geometry.size.width), lobeHeight: lobeHeight)
            ZStack {
                shape.fill(LinearGradient(stops: [
                    .init(color: .fleeceSurfaceTip, location: 0),
                    .init(color: .fleeceSurface, location: split),
                    .init(color: .fleeceSurfaceBase, location: 1),
                ], startPoint: .top, endPoint: .bottom))
                if let fleece = Self.fleece {
                    shape.fill(ImagePaint(image: fleece, scale: 1))
                        .blendMode(.softLight)
                        .opacity(0.6)
                }
            }
            // Keeps the soft-light blend inside the panel instead of reaching the content behind it.
            .compositingGroup()
        }
        .accessibilityHidden(true)
    }
}
