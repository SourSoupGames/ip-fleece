import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Idle Bloom (DESIGN §6): while music plays on the visible Library and nobody touches the screen, the page
/// slowly wakes up. It brightens, pollen drifts, vines grow over the page, a gnome turns up, and every
/// icon, label and title drifts a little way from home as if underwater, nudging each other aside and
/// leaning lazily as the phone tilts. Any touch springs them home and lets the growth settle, while the
/// touch still does its job.
///
/// One clock drives the growth: the level comes from how long the current undisturbed listen has lasted,
/// with no per-vine or per-leaf timers. Floating is a small physics world stepped by one display link,
/// and it only runs while something is adrift. Automatic track changes don't touch it; pausing, leaving
/// the page, opening a sheet or renaming does (`setRunning`). Visual only: it never talks to the player.
@Observable @MainActor
final class IdleBloom {
    /// When the current undisturbed listen began; nil while not blooming.
    private(set) var start: Date?
    /// Drawing continues a moment after the bloom stops, while it settles.
    private(set) var showing = false
    private(set) var gnomeShown = false
    /// A new gnome for each bloom.
    private(set) var gnome = GnomeArt.random(excluding: nil)
    private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// Where each floating thing is right now. Only displaced ones are listed.
    private(set) var placements: [UInt64: Placement] = [:]

    /// Set by the Library: the screen in global coordinates (the walls), Reduce Motion, and the motion
    /// source for tilt.
    @ObservationIgnored var bounds: CGRect = .zero
    @ObservationIgnored var reduceMotion = false
    @ObservationIgnored weak var motion: MotionSource?

    /// The level when the last settle began, fading out over `settleDuration`.
    @ObservationIgnored private var carry: (level: Double, at: Date) = (0, .distantPast)
    @ObservationIgnored private var recallUntil: Date = .distantPast
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var hider: Task<Void, Never>?
    @ObservationIgnored private var bodies: [UInt64: Body] = [:]
    @ObservationIgnored private var frames: FrameTicker?
    @ObservationIgnored private var usingMotion = false
    /// The phone's gravity, heavily smoothed so a jolt never reaches the floating things.
    @ObservationIgnored private var smoothGravity: CGVector?
    /// The phone's resting gravity, followed slowly, so only a change of tilt pushes things around.
    @ObservationIgnored private var restingGravity: CGVector?

    static let settleDuration: TimeInterval = 1.2

    struct Placement: Equatable {
        var offset: CGSize
        var angle: Double
    }

    // MARK: - Timing (tune here)

    /// How far the page has bloomed after `elapsed` seconds of undisturbed listening: nothing for the
    /// first 10 seconds, then a slow ease to fully grown at two minutes, where it holds.
    nonisolated static func level(elapsed: TimeInterval) -> Double {
        smooth((elapsed - 10) / 110)
    }

    /// Eases `level` in over the slice `lower...upper`, so effects arrive in turn: tint and pollen
    /// first, then vines, then floating and the gnome.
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

    /// How free the floating things are, 0 (held at home) ... 1 (adrift).
    private func drift(at date: Date) -> Double {
        guard !lowPower, !reduceMotion, date >= recallUntil else { return 0 }
        return Self.stage(freshLevel(at: date), from: 0.22, to: 0.85)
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

    /// A touch anywhere: springs everything home, lets the growth settle, and starts a fresh idle period.
    func touched() {
        guard start != nil else { return }
        settle()
        start = .now
    }

    private func settle() {
        let now = Date()
        carry = (level(at: now), now)
        recallUntil = now.addingTimeInterval(Self.settleDuration)
        gnomeShown = false
    }

    /// Once a second: Low Power Mode, the gnome, and whether the physics needs to run.
    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
                guard let self else { return }
                self.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                let now = Date()
                let grown = self.freshLevel(at: now) >= Self.gnomeLevel
                if grown != self.gnomeShown { self.gnomeShown = grown }
                if self.drift(at: now) > 0 { self.startPhysics() }
            }
        }
    }

    // MARK: - Floating bodies

    /// A floating thing: where it sits in the layout (global coordinates) and how far it has drifted.
    private struct Body {
        var home: CGRect
        var solid: Bool
        var offset = CGVector.zero
        var velocity = CGVector.zero
        var angle = 0.0
        var spin = 0.0
    }

    func setHome(_ id: UInt64, _ frame: CGRect, solid: Bool) {
        if bodies[id] == nil {
            bodies[id] = Body(home: frame, solid: solid)
        } else {
            bodies[id]?.home = frame
        }
    }

    func remove(_ id: UInt64) {
        bodies[id] = nil
        if placements[id] != nil { placements[id] = nil }
    }

    private func startPhysics() {
        guard frames == nil else { return }
        let ticker = FrameTicker { [weak self] dt in self?.step(dt: dt) }
        frames = ticker
        ticker.start()
        if let motion, !usingMotion {
            motion.start()
            usingMotion = true
        }
    }

    private func stopPhysics() {
        frames?.stop()
        frames = nil
        smoothGravity = nil
        restingGravity = nil
        if usingMotion {
            motion?.stop()
            usingMotion = false
        }
    }

    /// How far (points) a floating thing may wander before a soft leash draws it back: it grows with the
    /// drift, so the page loosens gradually.
    nonisolated static func reach(drift: Double) -> Double {
        12 + 58 * min(max(drift, 0), 1)
    }

    /// The leash's extra pull (points per second²) at `offset` from home: none within `reach`, then a
    /// spring on the excess, so a thing slows and turns back rather than hitting a wall.
    nonisolated static func leash(_ offset: CGVector, reach: Double) -> CGVector {
        let distance = (offset.dx * offset.dx + offset.dy * offset.dy).squareRoot()
        guard distance > reach, distance > 0 else { return .zero }
        let pull = -3 * (distance - reach) / distance
        return CGVector(dx: offset.dx * pull, dy: offset.dy * pull)
    }

    /// One frame of underwater drift. Each body is tethered home by a weak spring that slackens as the
    /// bloom matures, wanders on a slow private current, leans with the phone's tilt, is held within a
    /// growing reach of home and kept on screen, and is eased apart from the others (axis-aligned boxes:
    /// cheap, and good enough for drifting). Heavy damping makes it all slow and viscous. During a recall
    /// the tether is stiff and nothing collides, so everything springs smoothly home.
    private func step(dt rawDt: Double) {
        let dt = min(max(rawDt, 0), 1.0 / 30)
        guard dt > 0 else { return }
        let now = Date()
        let drift = drift(at: now)
        let recalling = drift == 0
        let time = CACurrentMediaTime()
        let tilt = tiltForce(dt: dt)

        // Starting values, to tune on the phone: about a quarter of the first version's forces, far more damping.
        let stiffness = recalling ? 150 : 36 * pow(1 - drift, 2) + 0.3
        let damping = recalling ? 2 * stiffness.squareRoot() * 0.6 : 1.4
        let reach = Self.reach(drift: drift)
        let ids = Array(bodies.keys)
        for id in ids {
            guard var body = bodies[id] else { continue }
            let seed = id &* 0x2545_F491
            let p = (0..<5).map { Double(Seeded.unit(seed &+ UInt64($0))) * 6.28 }
            let current = CGVector(dx: 9 * (sin(time * 0.17 + p[0]) + 0.6 * sin(time * 0.41 + p[1])),
                                   dy: 9 * (cos(time * 0.15 + p[2]) + 0.6 * cos(time * 0.37 + p[3])))
            var ax = -stiffness * body.offset.dx - damping * body.velocity.dx
            var ay = -stiffness * body.offset.dy - damping * body.velocity.dy
            if body.solid && !recalling {
                let leash = Self.leash(body.offset, reach: reach)
                ax += (current.dx + tilt.dx) * drift + leash.dx
                ay += (current.dy + tilt.dy) * drift + leash.dy
            }
            body.velocity.dx += ax * dt
            body.velocity.dy += ay * dt
            // Drifting is slow; a recall isn't capped, so it stays quick.
            let speed = (body.velocity.dx * body.velocity.dx + body.velocity.dy * body.velocity.dy).squareRoot()
            if !recalling, speed > 40 {
                body.velocity.dx *= 40 / speed
                body.velocity.dy *= 40 / speed
            }
            body.offset.dx += body.velocity.dx * dt
            body.offset.dy += body.velocity.dy * dt
            // A slight, slow lean, capped at a few degrees; comes upright smoothly on recall.
            let twist = recalling ? 150.0 : 3.0
            let spinDamping = recalling ? 2 * twist.squareRoot() * 0.7 : 3.0
            body.spin += (-twist * body.angle - spinDamping * body.spin + 1.5 * drift * sin(time * 0.25 + p[4])) * dt
            body.angle = min(max(body.angle + body.spin * dt, -5), 5)
            bodies[id] = body
        }
        if !recalling {
            collide(ids, drift: drift)
        }

        var next: [UInt64: Placement] = [:]
        var resting = true
        for (id, body) in bodies {
            let moving = abs(body.offset.dx) > 0.2 || abs(body.offset.dy) > 0.2 || abs(body.angle) > 0.1
                || abs(body.velocity.dx) > 1 || abs(body.velocity.dy) > 1
            guard moving else { continue }
            resting = false
            next[id] = Placement(offset: CGSize(width: body.offset.dx, height: body.offset.dy), angle: body.angle)
        }
        if next != placements { placements = next }
        if resting && recalling {
            for id in ids { bodies[id]?.offset = .zero; bodies[id]?.velocity = .zero; bodies[id]?.angle = 0; bodies[id]?.spin = 0 }
            stopPhysics()
        }
    }

    /// Eases overlapping bodies apart along the shallower axis (part of the overlap each frame, with
    /// almost no rebound, so they nudge rather than bounce), and keeps every body on screen, clear of the
    /// status bar and home indicator.
    private func collide(_ ids: [UInt64], drift: Double) {
        let solid = ids.filter { bodies[$0]?.solid == true }
        var rects = solid.map { id -> CGRect in
            guard let body = bodies[id] else { return .null }
            return body.home.offsetBy(dx: body.offset.dx, dy: body.offset.dy).insetBy(dx: 3, dy: 3)
        }
        let restitution = 0.1
        let give: CGFloat = 0.3
        for i in solid.indices {
            for j in solid.indices where j > i {
                let overlap = rects[i].intersection(rects[j])
                guard !overlap.isNull, overlap.width > 0, overlap.height > 0,
                      var a = bodies[solid[i]], var b = bodies[solid[j]] else { continue }
                // Heavier (bigger) things move less.
                let massA = max(rects[i].width * rects[i].height, 1).squareRoot()
                let massB = max(rects[j].width * rects[j].height, 1).squareRoot()
                let shareA = massB / (massA + massB), shareB = massA / (massA + massB)
                if overlap.width < overlap.height {
                    let direction: CGFloat = rects[i].midX < rects[j].midX ? -1 : 1
                    a.offset.dx += direction * overlap.width * shareA * give
                    b.offset.dx -= direction * overlap.width * shareB * give
                    let closing = (a.velocity.dx - b.velocity.dx) * direction
                    if closing < 0 {
                        let impulse = -(1 + restitution) * closing
                        a.velocity.dx += direction * impulse * shareA
                        b.velocity.dx -= direction * impulse * shareB
                    }
                } else {
                    let direction: CGFloat = rects[i].midY < rects[j].midY ? -1 : 1
                    a.offset.dy += direction * overlap.height * shareA * give
                    b.offset.dy -= direction * overlap.height * shareB * give
                    let closing = (a.velocity.dy - b.velocity.dy) * direction
                    if closing < 0 {
                        let impulse = -(1 + restitution) * closing
                        a.velocity.dy += direction * impulse * shareA
                        b.velocity.dy -= direction * impulse * shareB
                    }
                }
                bodies[solid[i]] = a
                bodies[solid[j]] = b
                rects[i] = a.home.offsetBy(dx: a.offset.dx, dy: a.offset.dy).insetBy(dx: 3, dy: 3)
                rects[j] = b.home.offsetBy(dx: b.offset.dx, dy: b.offset.dy).insetBy(dx: 3, dy: 3)
            }
        }
        // The walls: the screen, inset past the status bar and home indicator.
        guard !bounds.isEmpty else { return }
        let walls = CGRect(x: bounds.minX + 8, y: bounds.minY + 54,
                           width: max(0, bounds.width - 16), height: max(0, bounds.height - 88))
        for id in solid {
            guard var body = bodies[id] else { continue }
            let rect = body.home.offsetBy(dx: body.offset.dx, dy: body.offset.dy)
            if rect.minX < walls.minX {
                body.offset.dx += walls.minX - rect.minX
                body.velocity.dx = abs(body.velocity.dx) * restitution
            } else if rect.maxX > walls.maxX, rect.width < walls.width {
                body.offset.dx -= rect.maxX - walls.maxX
                body.velocity.dx = -abs(body.velocity.dx) * restitution
            }
            if rect.minY < walls.minY {
                body.offset.dy += walls.minY - rect.minY
                body.velocity.dy = abs(body.velocity.dy) * restitution
            } else if rect.maxY > walls.maxY {
                body.offset.dy -= rect.maxY - walls.maxY
                body.velocity.dy = -abs(body.velocity.dy) * restitution
            }
            bodies[id] = body
        }
    }

    /// Tilting the phone away from how it's being held leans things gently that way (screen points per
    /// second²). The reading is smoothed over about a second first, so the reaction is late and soft.
    private func tiltForce(dt: Double) -> CGVector {
        guard let gravity = motion?.latest?.gravity else { return .zero }
        let raw = CGVector(dx: gravity.x, dy: -gravity.y)
        var now = smoothGravity ?? raw
        let smoothing = min(1, dt / 0.9)
        now.dx += (raw.dx - now.dx) * smoothing
        now.dy += (raw.dy - now.dy) * smoothing
        smoothGravity = now
        var rest = restingGravity ?? now
        let follow = min(1, dt / 6)
        rest.dx += (now.dx - rest.dx) * follow
        rest.dy += (now.dy - rest.dy) * follow
        restingGravity = rest
        return CGVector(dx: (now.dx - rest.dx) * 70, dy: (now.dy - rest.dy) * 70)
    }
}

/// Calls back once per display frame with the time since the last one. Retains its target until
/// stopped, as CADisplayLink does.
@MainActor
private final class FrameTicker: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private let onFrame: @MainActor (Double) -> Void

    init(onFrame: @escaping @MainActor (Double) -> Void) {
        self.onFrame = onFrame
    }

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        last = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let dt = last.map { link.timestamp - $0 } ?? 1.0 / 60
        last = link.timestamp
        onFrame(dt)
    }
}

// MARK: - Floating things

extension View {
    /// Lets this view float in the Idle Bloom's low gravity, if there is one. It really moves, so its hit
    /// area moves with it. `solid` things drift and collide; others only bob along (a backdrop).
    func dreamFloat(_ id: UInt64, solid: Bool = true) -> some View {
        modifier(DreamFloat(id: id, solid: solid))
    }
}

private struct DreamFloat: ViewModifier {
    let id: UInt64
    let solid: Bool
    @Environment(IdleBloom.self) private var bloom: IdleBloom?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let bloom {
            let place = bloom.placements[id]
            content
                .rotationEffect(.degrees(place?.angle ?? 0))
                .offset(place?.offset ?? .zero)
                // Measured outside the offset, so this is where the view lives in the layout: its home.
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { bloom.setHome(id, proxy.frame(in: .global), solid: solid) }
                            .onChange(of: proxy.frame(in: .global)) { _, frame in
                                bloom.setHome(id, frame, solid: solid)
                            }
                            .onDisappear { bloom.remove(id) }
                    }
                }
        } else {
            content
        }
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

/// The brightening, vines and pollen behind the whole Library, player area included. Draws only while
/// the bloom shows: up to 30 frames a second, 2 in Low Power Mode. Never hit-testable.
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
                BloomTint.drawWash(&graphics, size: size, level: level)
                Self.drawGlow(&graphics, size: size, level: level)
                let growth = IdleBloom.stage(level, from: 0.15, to: 0.95)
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

    /// Soft pools of light: sage on the left, warm buttercup lower right. Kept below the status bar strip.
    private static func drawGlow(_ graphics: inout GraphicsContext, size: CGSize, level: Double) {
        let pools: [(UIColor, CGPoint, CGFloat, Double)] = [
            (Palette.sage, CGPoint(x: 0.18, y: 0.4), 0.62, 0.2),
            (Palette.buttercup, CGPoint(x: 0.8, y: 0.55), 0.6, 0.17),
            (Palette.sage, CGPoint(x: 0.62, y: 0.3), 0.45, 0.1),
        ]
        for (colour, centre, radius, strength) in pools {
            graphics.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                Gradient(colors: [Color(uiColor: colour).opacity(strength * level), .clear]),
                center: CGPoint(x: centre.x * size.width, y: centre.y * size.height),
                startRadius: 0, endRadius: radius * size.width))
        }
    }

    /// Glowing motes rising with a lazy sway, in three depths: nearer ones are bigger, brighter and
    /// quicker. Each fades in low and out high, so none pops in. Positions follow from the time alone.
    private static func drawPollen(_ graphics: inout GraphicsContext, size: CGSize, amount: Double, time: TimeInterval) {
        let span = size.height + 60
        let colours = [Palette.buttercup, Palette.paper, UIColor(rgb: 0xF2A65A)]
        for index in 0..<34 {
            let seed = UInt64(index) &* 977 &+ 31
            let depth = 0.35 + 0.65 * Double(Seeded.unit(seed))
            let speed = 5 + 13 * depth
            let travelled = Double(Seeded.unit(seed &+ 2)) * span + time * speed
            let cycle = travelled.truncatingRemainder(dividingBy: span) / span
            let y = size.height + 30 - CGFloat(cycle) * span
            let sway = sin(time * (0.25 + 0.3 * Double(Seeded.unit(seed &+ 3))) + Double(index) * 1.7)
            let x = Seeded.unit(seed &+ 1) * size.width + CGFloat(sway * 22 * depth)
            let radius = CGFloat(1 + 2.6 * depth)
            let life = sin(Double.pi * cycle)
            let twinkle = 0.75 + 0.25 * sin(time * (1 + depth) + Double(index) * 2.1)
            let alpha = amount * life * twinkle * (0.3 + 0.55 * depth)
            let colour = Color(uiColor: colours[index % colours.count])
            let halo = radius * 3.4
            graphics.fill(Path(ellipseIn: CGRect(x: x - halo, y: y - halo, width: halo * 2, height: halo * 2)),
                          with: .radialGradient(Gradient(colors: [colour.opacity(alpha * 0.45), .clear]),
                                                center: CGPoint(x: x, y: y), startRadius: 0, endRadius: halo))
            graphics.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                          with: .color(colour.opacity(alpha)))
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
                Self.drawWash(&graphics, size: size, level: level)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Nightfall forest lifts towards a lighter moss, within comfortable low-light limits: paper text
    /// stays above 4.5:1 at full bloom.
    static func drawWash(_ graphics: inout GraphicsContext, size: CGSize, level: Double) {
        guard level > 0.001 else { return }
        graphics.fill(Path(CGRect(origin: .zero, size: size)),
                      with: .color(Color(uiColor: UIColor(rgb: 0x6E8A73)).opacity(0.55 * level)))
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
