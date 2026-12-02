import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Idle Bloom (DESIGN §6): while music plays on the visible Library and nobody touches the screen, the page
/// slowly wakes up. It brightens, pollen drifts, vines grow in from the edges, a gnome turns up, and the
/// controls float off in low gravity. Any touch springs them home and lets the growth settle, while the
/// touch still does its normal job.
///
/// One clock for everything: the bloom's level is derived from how long the current undisturbed listen
/// has lasted, so there are no per-vine or per-leaf timers. Automatic track changes don't touch it;
/// pausing, leaving the page, opening a sheet or renaming does (`setRunning`). Visual only: it never
/// talks to the player.
@Observable @MainActor
final class IdleBloom {
    /// When the current undisturbed listen began; nil while not blooming.
    private(set) var start: Date?
    /// Drawing continues a moment after the bloom stops, while it settles.
    private(set) var showing = false
    /// True while the controls are adrift; false springs them home.
    private(set) var floating = false
    /// Bumped every few seconds while floating, so the controls drift somewhere new.
    private(set) var wander = 0
    private(set) var gnomeShown = false
    /// A new gnome for each bloom.
    private(set) var gnome = GnomeArt.random(excluding: nil)
    private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// The level when the last settle began, fading out over `settleDuration`.
    @ObservationIgnored private var carry: (level: Double, at: Date) = (0, .distantPast)
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var hider: Task<Void, Never>?

    static let wanderInterval: TimeInterval = 3.2
    static let settleDuration: TimeInterval = 1.2

    // MARK: - Timing (tune here)

    /// How far the page has bloomed after `elapsed` seconds of undisturbed listening: nothing for the
    /// first 10 seconds, then a slow ease to fully grown at two minutes, where it holds.
    nonisolated static func level(elapsed: TimeInterval) -> Double {
        smooth((elapsed - 10) / 110)
    }

    /// Eases `level` in over the slice `lower...upper`, so effects arrive in turn: tint and pollen
    /// first, then vines, then floating controls and the gnome.
    nonisolated static func stage(_ level: Double, from lower: Double, to upper: Double) -> Double {
        smooth((level - lower) / (upper - lower))
    }

    nonisolated private static func smooth(_ value: Double) -> Double {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t)
    }

    static let gnomeLevel = 0.45

    // MARK: - State

    /// The level to draw at `date`, including the fade after a settle.
    func level(at date: Date) -> Double {
        let fading = carry.level * max(0, 1 - date.timeIntervalSince(carry.at) / Self.settleDuration)
        return max(freshLevel(at: date), fading)
    }

    private func freshLevel(at date: Date) -> Double {
        start.map { Self.level(elapsed: date.timeIntervalSince($0)) } ?? 0
    }

    /// How far the controls may float, 0...1. Low Power Mode keeps them still.
    func drift(at date: Date) -> Double {
        lowPower ? 0 : Self.stage(freshLevel(at: date), from: 0.3, to: 1)
    }

    func setRunning(_ running: Bool) {
        if running {
            guard start == nil else { return }
            hider?.cancel()
            gnome = GnomeArt.random(excluding: gnome)
            start = .now
            showing = true
            startTicker()
        } else {
            guard start != nil else { return }
            settle()
            start = nil
            ticker?.cancel()
            ticker = nil
            hider = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(Self.settleDuration))
                } catch {
                    return
                }
                if self?.start == nil { self?.showing = false }
            }
        }
    }

    /// A touch anywhere: springs the controls home, lets the growth settle, and starts a fresh idle period.
    func touched() {
        guard start != nil else { return }
        settle()
        start = .now
    }

    private func settle() {
        let now = Date()
        carry = (level(at: now), now)
        floating = false
        gnomeShown = false
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(Self.wanderInterval))
                } catch {
                    return
                }
                guard let self else { return }
                self.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                let now = Date()
                if self.drift(at: now) > 0.01 {
                    self.floating = true
                    self.wander += 1
                }
                let grown = self.freshLevel(at: now) >= Self.gnomeLevel
                if grown != self.gnomeShown { self.gnomeShown = grown }
            }
        }
    }
}

// MARK: - Floating controls

extension View {
    /// Lets this control float in the Idle Bloom's low gravity, if there is one. `reach` scales how far.
    /// The control really moves, so its hit area moves with it.
    func dreamFloat(_ id: UInt64, reach: CGFloat = 1) -> some View {
        modifier(DreamFloat(id: id, reach: reach))
    }
}

private struct DreamFloat: ViewModifier {
    let id: UInt64
    let reach: CGFloat
    @Environment(IdleBloom.self) private var bloom: IdleBloom?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let place = placement
        let floating = bloom?.floating ?? false
        // Drifting is slow and floaty; going home is a quick bounce. Only the float animates.
        content.animation(floating ? .easeInOut(duration: IdleBloom.wanderInterval * 1.15)
                                   : .spring(response: 0.5, dampingFraction: 0.5)) { view in
            view
                .rotationEffect(.degrees(place.angle))
                .offset(x: place.x, y: place.y)
        }
    }

    private var placement: (x: CGFloat, y: CGFloat, angle: Double) {
        guard let bloom, bloom.floating, !reduceMotion else { return (0, 0, 0) }
        let amount = CGFloat(bloom.drift(at: .now)) * reach
        let seed = id &* 0x9E37_79B9 &+ UInt64(bloom.wander) &* 7919
        // Mostly upwards, like things lifting off in low gravity.
        let x = (Seeded.unit(seed) - 0.5) * 2 * 48 * amount
        let y = (12 - 100 * Seeded.unit(seed &+ 1)) * amount
        let angle = Double((Seeded.unit(seed &+ 2) - 0.5) * 18 * amount)
        return (x, y, angle)
    }
}

// MARK: - Touches

/// Calls `onTouch` whenever a touch begins anywhere in the window, without taking part in it.
struct TouchObserver: UIViewRepresentable {
    let onTouch: () -> Void

    func makeUIView(context: Context) -> Host {
        Host()
    }

    func updateUIView(_ view: Host, context: Context) {
        view.spy.onTouch = onTouch
    }

    static func dismantleUIView(_ view: Host, coordinator: ()) {
        view.spy.view?.removeGestureRecognizer(view.spy)
    }

    final class Host: UIView, UIGestureRecognizerDelegate {
        let spy = TouchSpy()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            spy.cancelsTouchesInView = false
            spy.delaysTouchesBegan = false
            spy.delaysTouchesEnded = false
            spy.delegate = self
            spy.view?.removeGestureRecognizer(spy)
            window?.addGestureRecognizer(spy)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

/// Notices a touch beginning, then fails at once: it never recognises, cancels or delays anything, so
/// buttons, scrolling and swipes behave exactly as without it.
final class TouchSpy: UIGestureRecognizer {
    var onTouch: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouch?()
        state = .failed
    }
}

// MARK: - The bloom itself

/// The brightening, vines and pollen behind the Library's list. Draws only while the bloom shows: up to
/// 30 frames a second, 2 in Low Power Mode. Never hit-testable.
struct BloomBackdrop: View {
    @Environment(IdleBloom.self) private var bloom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: bloom.lowPower ? 0.5 : 1.0 / 30, paused: !bloom.showing)) { context in
            let level = bloom.level(at: context.date)
            let time = context.date.timeIntervalSinceReferenceDate
            let pollen = reduceMotion || bloom.lowPower ? 0 : IdleBloom.stage(level, from: 0.05, to: 0.35)
            Canvas { graphics, size in
                guard level > 0.001 else { return }
                BloomTint.draw(&graphics, size: size, level: level)
                let growth = IdleBloom.stage(level, from: 0.18, to: 0.92)
                for vine in Vine.library {
                    vine.draw(&graphics, size: size, growth: growth)
                }
                if pollen > 0 {
                    Self.drawPollen(&graphics, size: size, amount: pollen, time: time)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Soft dots rising slowly with a sideways sway; positions follow from the time, no stored state.
    private static func drawPollen(_ graphics: inout GraphicsContext, size: CGSize, amount: Double, time: TimeInterval) {
        let span = size.height + 40
        for index in 0..<22 {
            let seed = UInt64(index) &* 977 &+ 31
            let speed = 7 + 9 * Double(Seeded.unit(seed))
            let rise = (Double(Seeded.unit(seed &+ 2)) * span - time * speed).truncatingRemainder(dividingBy: span)
            let y = CGFloat(rise < 0 ? rise + span : rise) - 20
            let sway = sin(time * (0.4 + 0.3 * Double(Seeded.unit(seed &+ 3))) + Double(index))
            let x = Seeded.unit(seed &+ 1) * size.width + CGFloat(sway) * 14
            let radius = 1.4 + 2 * Seeded.unit(seed &+ 4)
            let twinkle = 0.65 + 0.35 * sin(time * 1.3 + Double(index) * 2.1)
            let colour = index % 3 == 0 ? Palette.paper : Palette.buttercup
            graphics.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                          with: .color(Color(uiColor: colour).opacity(amount * twinkle * (0.35 + 0.4 * Double(Seeded.unit(seed &+ 5))))))
        }
    }
}

/// The Library's brightening alone, for the strip under the status bar, so it matches the backdrop.
struct BloomTint: View {
    @Environment(IdleBloom.self) private var bloom

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !bloom.showing)) { context in
            let level = bloom.level(at: context.date)
            Canvas { graphics, size in
                Self.draw(&graphics, size: size, level: level)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Nightfall forest eases towards moss, within comfortable low-light limits (paper text stays above
    /// 4.5:1), with a faint warm glow low on the page (never near the top, so the status bar strip
    /// matches).
    static func draw(_ graphics: inout GraphicsContext, size: CGSize, level: Double) {
        guard level > 0.001 else { return }
        let rect = CGRect(origin: .zero, size: size)
        graphics.fill(Path(rect), with: .color(Color(uiColor: Palette.moss).opacity(0.4 * level)))
        graphics.fill(Path(rect), with: .radialGradient(
            Gradient(colors: [Color(uiColor: Palette.buttercup).opacity(0.13 * level), .clear]),
            center: CGPoint(x: size.width * 0.7, y: size.height * 0.62), startRadius: 0, endRadius: size.width * 0.6))
    }
}

/// The gnome who turns up once the bloom is well grown. A fixed slot, so the header never changes size.
struct BloomGnome: View {
    @Environment(IdleBloom.self) private var bloom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = bloom.gnomeShown
        GnomeArt(number: bloom.gnome)
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.55)) { view in
                view.scaleEffect(shown ? 1 : 0.001, anchor: .bottom)
            }
            .allowsHitTesting(false)
    }
}
