import SwiftUI
import UIKit

/// The Fleece palette (Fleece-design/DESIGN.md §3). Screen colours are light/dark pairs (Daylight and
/// Nightfall); the panels keep fixed colours in both. Text pairs were checked for at least 4.5:1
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
    static let fleeceSage = Color(uiColor: Palette.sage)
    static let fleeceInkFixed = Color(uiColor: Palette.ink)
    static let fleeceWarning = Color(light: UIColor(rgb: 0xA2531F), dark: Palette.orange)
    /// Heart red is too light for text on paper (2.9:1) and too dark on forest, so error text shifts.
    static let fleeceErrorText = Color(light: UIColor(rgb: 0xB8322A), dark: UIColor(rgb: 0xFF7A6E))
}

/// A fleece panel's fixed colours (DESIGN §3): the recorder surface is moss and the player is sage, in
/// both appearances, as in mockups 01 and 02.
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

    static let recorder = PanelPalette(tip: Color(uiColor: UIColor(rgb: 0x93A796)),
                                       surface: Color(uiColor: UIColor(rgb: 0x556D5D)),
                                       base: Color(uiColor: UIColor(rgb: 0x46594C)),
                                       text: Color(uiColor: Palette.paper),
                                       controlFill: Color(uiColor: UIColor(rgb: 0xDCE2D2)),
                                       controlGlyph: Color(uiColor: Palette.forest))
    static let player = PanelPalette(tip: Color(uiColor: UIColor(rgb: 0xCAD4C1)),
                                     surface: Color(uiColor: UIColor(rgb: 0xB7C4AE)),
                                     base: Color(uiColor: Palette.sage),
                                     text: Color(uiColor: Palette.forest),
                                     controlFill: Color(uiColor: Palette.forest),
                                     controlGlyph: Color(uiColor: Palette.paper))
}

/// Daylight, Nightfall, or whatever the system uses. Persisted as `appearance`.
enum AppearancePreference: String, CaseIterable, Identifiable {
    case system, daylight, nightfall

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "Match System"
        case .daylight: return "Daylight"
        case .nightfall: return "Nightfall"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .daylight: return .light
        case .nightfall: return .dark
        }
    }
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
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.86 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.38), value: configuration.isPressed)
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
