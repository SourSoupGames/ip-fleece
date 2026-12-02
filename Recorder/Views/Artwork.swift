import SwiftUI
import UIKit

/// The supplied hand-drawn art (DESIGN §4, §8), made by `tools/import_art.py` from Fleece-design/ as white
/// ink with the drawing's opacity in alpha, so it's tinted here for light or dark backgrounds.

/// A handwritten heading ("fleece", "your sounds"). Falls back to rounded text if the image is missing.
struct HandTitle: View {
    let asset: String
    let label: String
    /// Height of the lettering, in points; scales with Dynamic Type.
    @ScaledMetric private var height: CGFloat

    init(asset: String, label: String, height: CGFloat) {
        self.asset = asset
        self.label = label
        _height = ScaledMetric(wrappedValue: height, relativeTo: .largeTitle)
    }

    var body: some View {
        Group {
            if let image = UIImage(named: asset) {
                Image(uiImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(height: height)
            } else {
                Text(label)
                    .font(.fleeceLabel(.largeTitle, weight: .bold))
            }
        }
        .foregroundStyle(Color.fleeceInk)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One of the 27 gnome drawings. All share one canvas, so any of them shown at the same size keeps the
/// same scale and ground line. Swaps are instant with a little squash-and-pop, never a fade.
struct GnomeArt: View {
    let number: Int
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let count = 27

    /// A random gnome other than `current`.
    static func random(excluding current: Int?) -> Int {
        (1...count).filter { $0 != current }.randomElement() ?? 1
    }

    var body: some View {
        Group {
            if let image = UIImage(named: String(format: "gnome-%02d", number)) {
                Image(uiImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    // The drawings' own near-black ink on paper; cream ink in the dark.
                    .foregroundStyle(colorScheme == .dark ? Color(uiColor: Palette.paper) : Color(uiColor: UIColor(rgb: 0x141311)))
            }
        }
        .transaction { $0.animation = nil }
        .keyframeAnimator(initialValue: CGFloat(1), trigger: number) { content, scale in
            content.scaleEffect(x: reduceMotion ? 1 : 2 - scale, y: reduceMotion ? 1 : scale, anchor: .bottom)
        } keyframes: { _ in
            CubicKeyframe(0.86, duration: 0.07)
            SpringKeyframe(1, duration: 0.45, spring: Spring(response: 0.3, dampingRatio: 0.45))
        }
        .accessibilityHidden(true)
    }
}
