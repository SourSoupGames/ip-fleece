import SwiftUI
import UIKit

/// The Fleece palette (Fleece-design/DESIGN.md §3) as light/dark pairs that follow the system
/// appearance. Text pairs were checked for at least 4.5:1 contrast; the decorative tips aren't text.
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

    /// The fleece panels: base (bottom), the panel's top edge, and the lobe tips.
    static let fleeceSurfaceBase = Color(light: UIColor(rgb: 0x46594C), dark: Palette.sage)
    static let fleeceSurface = Color(light: UIColor(rgb: 0x556D5D), dark: UIColor(rgb: 0xB7C4AE))
    static let fleeceSurfaceTip = Color(light: UIColor(rgb: 0x7F967F), dark: UIColor(rgb: 0xCAD4C1))
    /// Text and symbols on the panels.
    static let fleeceOnSurface = Color(light: Palette.paper, dark: Palette.forest)
    /// Smaller panel text. Paper stays opaque on the Daylight panel: any transparency drops it below 4.5:1.
    static let fleeceOnSurfaceSecondary = Color(light: Palette.paper, dark: Palette.forest.withAlphaComponent(0.85))
    /// Glyphs drawn on an `fleeceOnSurface` blob (play/pause, toggles that are on).
    static let fleeceOnSurfaceInverse = Color(light: Palette.forest, dark: Palette.paper)

    /// The tab bar pill and its selected capsule.
    static let fleeceBar = Color(light: UIColor(rgb: 0xDCE2D2), dark: UIColor(rgb: 0x34483F))
    static let fleeceBarSelected = Color(light: UIColor(rgb: 0xC3CFB7), dark: UIColor(rgb: 0x4A6055))

    static let fleeceRecord = Color(uiColor: Palette.red)
    static let fleecePlaying = Color(uiColor: Palette.orange)
    static let fleeceSage = Color(uiColor: Palette.sage)
    static let fleeceInkFixed = Color(uiColor: Palette.ink)
    static let fleeceWarning = Color(light: UIColor(rgb: 0xA2531F), dark: Palette.orange)
    /// Heart red is too light for text on paper (2.9:1) and too dark on forest, so error text shifts.
    static let fleeceErrorText = Color(light: UIColor(rgb: 0xB8322A), dark: UIColor(rgb: 0xFF7A6E))
}

extension Font {
    /// The wordmark and screen titles: New York italic, until a hand-lettered asset exists.
    static func fleeceTitle(_ style: Font.TextStyle = .largeTitle) -> Font {
        .system(style, design: .serif).italic()
    }

    /// Functional labels and buttons.
    static func fleeceLabel(_ style: Font.TextStyle = .body, weight: Font.Weight = .regular) -> Font {
        .system(style, design: .rounded, weight: weight)
    }
}

/// Light compression with a rubbery spring on release. Reduce Motion keeps only a dimming.
struct FleecePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.45), value: configuration.isPressed)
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
