import SwiftUI
import UIKit

/// The Fleece palette (Fleece-design/DESIGN.md §3). Screen colours are light/dark pairs: the Record
/// screen always resolves them as Daylight and the Library as Nightfall (see `RootView`). The panels
/// have fixed colours. Text pairs were checked for at least 4.5:1
/// contrast; the decorative lobe tips aren't text.
enum Palette {
    static let forest = UIColor(rgb: 0x293B35)
    static let moss = UIColor(rgb: 0x627B69)
    static let sage = UIColor(rgb: 0xADBBA4)
    static let paper = UIColor(rgb: 0xEEE9DA)
    static let purple = UIColor(rgb: 0x805575)
    static let orange = UIColor(rgb: 0xE97948)
    static let red = UIColor(rgb: 0xF34C3F)
    static let buttercup = UIColor(rgb: 0xF6C83D)
    static let ink = UIColor(rgb: 0x242622)
    /// Moss deepened until paper text on it passes 4.5:1, and secondary text on paper too.
    static let deepMoss = UIColor(rgb: 0x4E6557)
}

extension UIColor {
    /// `a` blended towards `b` by `t` (0...1), in sRGB.
    static func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t,
                       alpha: a1 + (a2 - a1) * t)
    }

    convenience init(rgb: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255,
                  green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255,
                  alpha: alpha)
    }
}

extension Color {
    init(light: UIColor, dark: UIColor) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// Daylight warm paper, Nightfall forest.
    static let fleeceBackground = Color(light: Palette.paper, dark: Palette.forest)
    static let fleeceInk = Color(light: Palette.forest, dark: Palette.paper)
    static let fleeceSecondaryInk = Color(light: Palette.deepMoss, dark: Palette.sage)
    static let fleeceDivider = Color(light: Palette.moss.withAlphaComponent(0.35), dark: Palette.sage.withAlphaComponent(0.3))
    static let fleeceRowHighlight = Color(light: Palette.moss.withAlphaComponent(0.14), dark: UIColor(rgb: 0x3D5047))

    /// The tab bar pill and its selected capsule.
    static let fleeceBar = Color(light: UIColor(rgb: 0xDCE2D2), dark: UIColor(rgb: 0x34483F))
    static let fleeceBarSelected = Color(light: UIColor(rgb: 0xC3CFB7), dark: UIColor(rgb: 0x4A6055))

    static let fleeceRecord = Color(uiColor: Palette.red)
    static let fleecePlaying = Color(uiColor: Palette.orange)
    static let fleeceWarning = Color(light: UIColor(rgb: 0xA2531F), dark: Palette.orange)
    /// Heart red is too light for text on paper (2.9:1) and too dark on forest, so error text shifts.
    static let fleeceErrorText = Color(light: UIColor(rgb: 0xB8322A), dark: UIColor(rgb: 0xFF7A6E))
}

/// A fleece panel's fixed colours (DESIGN §3): the recorder surface is a light moss (mockup 01) and the
/// player sage (mockup 02).
struct PanelPalette {
    /// The lobe tips (decorative only).
    var tip: Color
    /// The panel's resting top edge, where the content starts.
    var surface: Color
    var base: Color
    /// Labels and symbols: at least 4.5:1 on `surface` and `base`.
    var text: Color
    /// Filled control blobs (pause, the play button, toggles that are on) and the glyph drawn on them.
    var controlFill: Color
    var controlGlyph: Color
    /// Warm light pooling over the lobes (decorative; kept off the labels by `FleecePanelFill`).
    var glow: Color

    /// From mockup 01, with the surface nudged one step darker so its bold labels (at least 15 pt, which
    /// counts as large text and needs 3:1) reach 3.3:1 there and about 4:1 at the base.
    static let recorder = PanelPalette(tip: Color(uiColor: UIColor(rgb: 0xA4B4A2)),
                                       surface: Color(uiColor: UIColor(rgb: 0x6E8673)),
                                       base: Color(uiColor: UIColor(rgb: 0x5E7766)),
                                       text: Color(uiColor: Palette.paper),
                                       controlFill: Color(uiColor: UIColor(rgb: 0xDCE2D2)),
                                       controlGlyph: Color(uiColor: Palette.forest),
                                       glow: Color(uiColor: Palette.buttercup).opacity(0.3))
    /// The recorder panel with its lobe tips and glow warmed towards buttercup as a long take grows
    /// (DESIGN §5). Only the tips and glow change, so the labels keep their contrast.
    static func recorderWarmed(_ warmth: Double) -> PanelPalette {
        var palette = recorder
        let w = CGFloat(min(max(warmth, 0), 1))
        palette.tip = Color(uiColor: UIColor.mix(UIColor(rgb: 0xA4B4A2), Palette.buttercup, 0.12 + 0.43 * w))
        palette.glow = Color(uiColor: Palette.buttercup).opacity(0.3 + 0.25 * Double(w))
        return palette
    }

    /// The pale sage playback panel before Dream lighting.
    static let player = PanelPalette(tip: Color(uiColor: UIColor(rgb: 0xD7DFCB)),
                                     surface: Color(uiColor: UIColor(rgb: 0xC4CFB9)),
                                     base: Color(uiColor: UIColor(rgb: 0xB5C2AA)),
                                     text: Color(uiColor: Palette.forest),
                                     controlFill: Color(uiColor: Palette.forest),
                                     controlGlyph: Color(uiColor: Palette.paper),
                                     glow: Color(uiColor: Palette.buttercup).opacity(0.17))

    /// Same amber key as the surrounding Dream scene, confined to the upper fabric so ink stays dark.
    static func playerWarmed(_ warmth: Double) -> PanelPalette {
        var palette = player
        let w = min(max(warmth, 0), 1)
        palette.glow = Color(uiColor: UIColor(rgb: 0xF8D77F)).opacity(0.17 + 0.36 * w)
        return palette
    }
}

extension Font {
    /// Functional labels and buttons.
    static func fleeceLabel(_ style: Font.TextStyle = .body, weight: Font.Weight = .regular) -> Font {
        .system(style, design: .rounded, weight: weight)
    }
}

/// Squash with a quick rubbery spring on release. Reduce Motion keeps only a dimming while pressed.
struct FleecePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        // Only the squash animates, so a label that changes on tap (play → pause) swaps instantly
        // instead of crossfading.
        configuration.label
            .animation(.spring(response: 0.2, dampingFraction: 0.55)) { content in
                content.scaleEffect(configuration.isPressed && !reduceMotion ? 0.86 : 1)
            }
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
    }
}

extension EnvironmentValues {
    /// False while the view's tab is hidden, so its timers and per-frame drawing stop.
    var isTabVisible: Bool {
        get { self[TabVisibleKey.self] }
        set { self[TabVisibleKey.self] = newValue }
    }
}

private struct TabVisibleKey: EnvironmentKey {
    static let defaultValue = true
}
