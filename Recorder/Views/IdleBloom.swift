import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Idle Bloom (DESIGN §6, new-mockups/4.png): while music plays on the visible Library and nobody touches
/// the screen, the page slowly turns into a sunlit dream. Forest green warms through moss and olive to
/// butter yellow, sun rays fall from the top corner, pollen drifts and glints, vines grow over the page
/// and along the gaps between rows, the rows waver like heat haze, a gnome turns up, and each row and
/// heading bobs a few points and tilts a couple of degrees as if underwater (4.png keeps the layout:
/// nothing wanders off), leaning lazily as the phone tilts. The player and tab bar stay put. Any touch springs them home and lets the growth settle, while the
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
    private(set) var libraryVines: [Vine] = []
    @ObservationIgnored private var libraryVisible = false

    /// Reroll on tab entry, not when touching the page, pausing, or changing tracks.
    func setLibraryVisible(_ visible: Bool) {
        guard libraryVisible != visible else { return }
        libraryVisible = visible
        if visible { libraryVines = Vine.library(seed: UInt64.random(in: .min ... .max)) }
    }
    private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// Where each floating thing is right now. Only displaced ones are listed.
    private(set) var placements: [UInt64: Placement] = [:]
    /// The bloom level, updated about once a second, for things that grow by SwiftUI animation instead
    /// of redrawing every frame (the sprigs on row dividers).
    private(set) var grown = 0.0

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
    /// The phone's gravity, heavily smoothed so a jolt never reaches the floating things or the pollen.
    @ObservationIgnored private var smoothGravity: CGVector?
    /// The phone's resting gravity, followed slowly, so only a change of tilt pushes things around.
    @ObservationIgnored private var restingGravity: CGVector?
    @ObservationIgnored private var lastTiltTime: TimeInterval?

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
            // Tilt drives both the floating and the pollen's parallax, so it runs for the whole bloom.
            if let motion, !usingMotion {
                motion.start()
                usingMotion = true
            }
        } else {
            guard start != nil else { return }
            settle()
            start = nil
            ticker?.cancel()
            ticker = nil
            if usingMotion {
                motion?.stop()
                usingMotion = false
            }
            smoothGravity = nil
            restingGravity = nil
            lastTiltTime = nil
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
        grown = 0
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
                let level = self.freshLevel(at: now)
                if (level >= Self.gnomeLevel) != self.gnomeShown { self.gnomeShown = level >= Self.gnomeLevel }
                let step = (level * 50).rounded() / 50
                if step != self.grown { self.grown = step }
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
    }

    private func stopPhysics() {
        frames?.stop()
        frames = nil
    }

    /// How far (points) a floating thing may wander before a soft leash draws it back: it grows with the
    /// drift, so the page loosens gradually, but stays small enough that rows never cross (4.png).
    nonisolated static func reach(drift: Double) -> Double {
        3 + 7 * min(max(drift, 0), 1)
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
        let lean = tilt(at: Date.now.timeIntervalSinceReferenceDate)
        // Tilting the phone away from how it's being held leans things gently that way (points per s²).
        let push = CGVector(dx: lean.dx * 70, dy: lean.dy * 70)

        // Starting values, to tune on the phone: about a quarter of the first version's forces, far more damping.
        let stiffness = recalling ? 150 : 36 * pow(1 - drift, 2) + 0.3
        let damping = recalling ? 2 * stiffness.squareRoot() * 0.6 : 1.4
        let reach = Self.reach(drift: drift)
        let ids = Array(bodies.keys)
        for id in ids {
            guard var body = bodies[id] else { continue }
            let seed = id &* 0x2545_F491
            let p = (0..<5).map { Double(Seeded.unit(seed &+ UInt64($0))) * 6.28 }
            let current = CGVector(dx: 4 * (sin(time * 0.17 + p[0]) + 0.6 * sin(time * 0.41 + p[1])),
                                   dy: 4 * (cos(time * 0.15 + p[2]) + 0.6 * cos(time * 0.37 + p[3])))
            var ax = -stiffness * body.offset.dx - damping * body.velocity.dx
            var ay = -stiffness * body.offset.dy - damping * body.velocity.dy
            if body.solid && !recalling {
                let leash = Self.leash(body.offset, reach: reach)
                ax += (current.dx + push.dx) * drift + leash.dx
                ay += (current.dy + push.dy) * drift + leash.dy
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
            // A slow whole-piece tilt of a couple of degrees (4.png's askew rows); comes upright smoothly
            // on recall.
            let twist = recalling ? 150.0 : 3.0
            let spinDamping = recalling ? 2 * twist.squareRoot() * 0.7 : 3.0
            // Mostly anticlockwise, as in the mockup, each piece breathing between about 1° and 3°.
            let slant = (p[4] < 4.4 ? -1.0 : 1.0) * (1.2 + 0.8 * sin(time * 0.13 + p[4]))
            body.spin += (-twist * (body.angle - slant * 1.6 * drift) - spinDamping * body.spin) * dt
            body.angle = min(max(body.angle + body.spin * dt, -3.5), 3.5)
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

    /// How far the phone is tilted from how it's being held (roughly -1...1 per axis, screen
    /// directions), smoothed over about a second so reactions are late and soft. Shared by the floating
    /// things and the pollen; whichever asks first in a frame advances it.
    func tilt(at time: TimeInterval) -> CGVector {
        guard !reduceMotion, let gravity = motion?.latest?.gravity else { return .zero }
        let dt = min(max(time - (lastTiltTime ?? time), 0), 0.1)
        lastTiltTime = max(lastTiltTime ?? time, time)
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
        return CGVector(dx: now.dx - rest.dx, dy: now.dy - rest.dy)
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

/// The sunlit dream behind the whole Library, player area included: the golden wash, sun rays, vines and
/// pollen. Draws only while the bloom shows: up to 30 frames a second, 2 in Low Power Mode. Never
/// hit-testable.
struct BloomBackdrop: View {
    @Environment(IdleBloom.self) private var bloom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: bloom.lowPower ? 0.5 : 1.0 / 30, paused: !bloom.showing)) { context in
            let level = bloom.level(at: context.date)
            let time = context.date.timeIntervalSinceReferenceDate
            let still = reduceMotion || bloom.lowPower
            let pollen = still ? 0 : IdleBloom.stage(level, from: 0.05, to: 0.35)
            let tilt = still ? .zero : bloom.tilt(at: time)
            let vines = bloom.libraryVines
            Canvas { graphics, size in
                guard level > 0.001 else { return }
                Self.drawWash(&graphics, size: size, level: level)
                Self.drawSun(&graphics, size: size, amount: IdleBloom.stage(level, from: 0.15, to: 0.85),
                             time: still ? 0 : time)
                let growth = IdleBloom.stage(level, from: 0.15, to: 0.95)
                // Keep the vines behind the rows and shade them like the leaf sprites.
                let stem = Color(uiColor: UIColor(rgb: 0x809D68)).opacity(0.94)
                for vine in vines {
                    vine.draw(&graphics, size: size, growth: growth, stem: stem, relief: true)
                }
                if pollen > 0 {
                    Self.drawPollen(&graphics, size: size, amount: pollen, time: time, tilt: tilt)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The colour journey of a long listen: deep forest, warm moss, olive sage, golden green, butter.
    static let sunlightStops: [UIColor] = [0x293B35, 0x627B69, 0x9CA66F, 0xC8C17C, 0xE7D58D].map { UIColor(rgb: $0) }

    /// The journey at `t` (0...1), blended continuously between its stops.
    static func sunlight(at t: Double) -> UIColor {
        let stops = sunlightStops
        let position = min(max(t, 0), 1) * Double(stops.count - 1)
        let index = min(Int(position), stops.count - 2)
        return UIColor.mix(stops[index], stops[index + 1], CGFloat(position - Double(index)))
    }

    /// The page stays a deep forest (4.png): its middle warms a little way towards moss and the edges
    /// sink darker, so the cream text keeps reading. The gold lives in the light (`drawSun`). At level 0
    /// it's exactly the page's forest.
    private static func drawWash(_ graphics: inout GraphicsContext, size: CGSize, level: Double) {
        let everything = Path(CGRect(origin: .zero, size: size))
        let middle = Color(uiColor: sunlight(at: 0.23 * level))
        let forest = Color(uiColor: sunlight(at: 0))
        graphics.fill(everything, with: .radialGradient(
            Gradient(colors: [middle, forest]),
            center: CGPoint(x: size.width * 0.6, y: size.height * 0.42), startRadius: 0, endRadius: size.height * 0.6))
        graphics.fill(everything, with: .radialGradient(
            Gradient(stops: [.init(color: .clear, location: 0.55),
                             .init(color: Color.black.opacity(0.3 * level), location: 1)]),
            center: CGPoint(x: size.width / 2, y: size.height * 0.45), startRadius: 0, endRadius: size.height * 0.62))
    }

    /// Golden light (4.png): a bright, soft glow in the top right corner with a hazy beam or two falling
    /// from it, and warm light pooling just above the player. Blurred, so there are no hard edges.
    private static func drawSun(_ graphics: inout GraphicsContext, size: CGSize, amount: Double, time: TimeInterval) {
        guard amount > 0.001 else { return }
        let everything = Path(CGRect(origin: .zero, size: size))
        let sun = CGPoint(x: size.width * 0.97, y: size.height * 0.03)
        let warm = Color(uiColor: UIColor(rgb: 0xFFE89A))
        var light = graphics
        light.blendMode = .plusLighter
        light.fill(everything, with: .radialGradient(
            Gradient(colors: [warm.opacity(0.5 * amount), warm.opacity(0.14 * amount), .clear]),
            center: sun, startRadius: 0, endRadius: size.width * 0.62))
        // Long, low-contrast reflected light through the centre gives the two brighter pools a
        // shared atmosphere. Leave the edges green and the cream lettering readable.
        let reflected = Color(uiColor: UIColor(rgb: 0xC3B95A))
        light.fill(everything, with: .radialGradient(
            Gradient(colors: [reflected.opacity(0.16 * amount), .clear]),
            center: CGPoint(x: size.width * 0.55, y: size.height * 0.47), startRadius: 0, endRadius: size.width * 0.66))
        light.fill(everything, with: .radialGradient(
            Gradient(colors: [warm.opacity(0.46 * amount), reflected.opacity(0.16 * amount), .clear]),
            center: CGPoint(x: size.width * 0.76, y: size.height * 0.72), startRadius: 0, endRadius: size.width * 0.45))
        light.drawLayer { beams in
            beams.addFilter(.blur(radius: 22))
            let length = size.height * 0.75
            for index in 0..<4 {
                let seed = UInt64(index) &* 613 &+ 7
                let angle = 2.0 + 0.45 * (Double(index) / 3 - 0.5) + 0.04 * sin(time * 0.06 + Double(index) * 1.9)
                let spread = 0.03 + 0.035 * Double(Seeded.unit(seed))
                let breath = 0.6 + 0.4 * sin(time * (0.1 + 0.05 * Double(Seeded.unit(seed &+ 1))) + Double(index) * 2.3)
                var ray = Path()
                ray.move(to: sun)
                ray.addLine(to: CGPoint(x: sun.x + CGFloat(cos(angle - spread)) * length, y: sun.y + CGFloat(sin(angle - spread)) * length))
                ray.addLine(to: CGPoint(x: sun.x + CGFloat(cos(angle + spread)) * length, y: sun.y + CGFloat(sin(angle + spread)) * length))
                ray.closeSubpath()
                beams.fill(ray, with: .radialGradient(
                    Gradient(colors: [warm.opacity(0.12 * amount * breath), .clear]),
                    center: sun, startRadius: 0, endRadius: length))
            }
        }
    }

    /// Glowing motes rising with a lazy sway, in three depths: nearer ones are bigger, brighter and
    /// quicker, and shift further when the phone tilts (parallax). Now and then one flares into a soft
    /// golden glow. Each fades in low and out high, so none pops in. Positions follow from the time.
    private static func drawPollen(_ graphics: inout GraphicsContext, size: CGSize, amount: Double,
                                   time: TimeInterval, tilt: CGVector) {
        let span = size.height + 60
        let colours = [Palette.buttercup, UIColor(rgb: 0xFFE08A), UIColor(rgb: 0xF7D774)]
        for index in 0..<44 {
            let seed = UInt64(index) &* 977 &+ 31
            let depth = 0.3 + 0.7 * Double(Seeded.unit(seed))
            let speed = 4 + 10 * depth
            let travelled = Double(Seeded.unit(seed &+ 2)) * span + time * speed
            let cycle = travelled.truncatingRemainder(dividingBy: span) / span
            let sway = sin(time * (0.2 + 0.25 * Double(Seeded.unit(seed &+ 3))) + Double(index) * 1.7)
            let x = Seeded.unit(seed &+ 1) * size.width + CGFloat(sway * 22 * depth) + tilt.dx * CGFloat(40 * depth)
            let y = size.height + 30 - CGFloat(cycle) * span + tilt.dy * CGFloat(40 * depth)
            let radius = CGFloat(0.7 + 1.6 * depth)
            let life = sin(Double.pi * cycle)
            let twinkle = 0.75 + 0.25 * sin(time * (1 + depth) + Double(index) * 2.1)
            // A rare, slow flare: sharp peaks of a slow wave, a few seconds each.
            let flare = pow(max(0, sin(time * (0.05 + 0.04 * Double(Seeded.unit(seed &+ 4))) + Double(index) * 2.9)), 12)
            let alpha = amount * life * twinkle * (0.45 + 0.5 * depth)
            let colour = Color(uiColor: colours[index % colours.count])
            let halo = radius * CGFloat(4.5 + 6 * flare)
            graphics.fill(Path(ellipseIn: CGRect(x: x - halo, y: y - halo, width: halo * 2, height: halo * 2)),
                          with: .radialGradient(Gradient(colors: [colour.opacity(alpha * (0.45 + 0.4 * flare)), .clear]),
                                                center: CGPoint(x: x, y: y), startRadius: 0, endRadius: halo))
            graphics.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                          with: .color(colour.opacity(alpha)))
        }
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

// MARK: - Dream distortion and foreground foliage

extension View {
    /// Lets this view waver like heat haze as the Idle Bloom matures, if there is one (4.png's
    /// "distortion"). Rendering only: layout and touches are untouched. Off under Reduce Motion and in
    /// Low Power Mode. Use on plain SwiftUI content, never on UIKit-backed views such as a List itself.
    func dreamWarp() -> some View {
        modifier(DreamWarp())
    }
}

private struct DreamWarp: ViewModifier {
    @Environment(IdleBloom.self) private var bloom: IdleBloom?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    func body(content: Content) -> some View {
        if let bloom {
            let still = reduceMotion || bloom.lowPower
            // Always the same structure, so the content keeps its identity and state; paused, it never redraws.
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !bloom.showing || still)) { context in
                let amount = still ? 0 : 2 * IdleBloom.stage(bloom.level(at: context.date), from: 0.3, to: 1)
                // Seconds into this bloom, small enough to stay precise as a Float.
                let time = Float(context.date.timeIntervalSince(bloom.start ?? context.date))
                content.distortionEffect(ShaderLibrary.dreamWave(.float(time), .float(amount)),
                                         maxSampleOffset: CGSize(width: 6, height: 6), isEnabled: amount > 0.05)
            }
        } else {
            content
        }
    }
}

/// Large, soft, out-of-focus leaves that creep in over the bottom corners late in the bloom, in front of
/// everything (4.png), for depth. Kept to the very corners, away from the controls. Never hit-testable.
struct BloomForeground: View {
    @Environment(IdleBloom.self) private var bloom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: bloom.lowPower ? 0.5 : 1.0 / 20, paused: !bloom.showing)) { context in
            let level = bloom.level(at: context.date)
            let leaves = IdleBloom.stage(level, from: 0.4, to: 0.95)
            let still = reduceMotion || bloom.lowPower
            let time = still ? 0 : context.date.timeIntervalSinceReferenceDate
            Canvas { graphics, size in
                guard leaves > 0.001 else { return }
                drawLeaves(&graphics, size: size, amount: leaves, time: time)
                if !still {
                    drawEdgeMotes(&graphics, size: size, amount: leaves, time: time)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawLeaves(_ graphics: inout GraphicsContext, size: CGSize, amount: Double, time: TimeInterval) {
        // A softly lit midground frames the player; much larger, softer leaves in the extreme
        // corners suggest something right in front of the lens. Neither reaches the tap targets.
        let leaves: [(String, CGPoint, CGFloat, CGFloat)] = [
            ("leaf-sage", CGPoint(x: -6, y: size.height * 0.86), 51, -0.98),
            ("leaf-round", CGPoint(x: size.width + 4, y: size.height * 0.89), 58, -2.3),
            ("leaf-gold", CGPoint(x: size.width + 3, y: size.height * 0.85), 31, -1.94),
            ("leaf-round", CGPoint(x: -14, y: size.height + 5), 97, -0.77),
            ("leaf-sage", CGPoint(x: -19, y: size.height - 43), 77, -0.4),
            ("leaf-round", CGPoint(x: size.width + 14, y: size.height + 7), 104, -2.36),
            ("leaf-sage", CGPoint(x: size.width + 16, y: size.height - 48), 68, -2.66),
        ]
        let reach = CGFloat(amount)
        for (index, leaf) in leaves.enumerated() {
            let (name, root, width, angle) = leaf
            let near = index >= 3
            var layer = graphics
            layer.addFilter(.brightness(near ? 0.03 : 0.09))
            layer.addFilter(.blur(radius: near ? 7 : 1))
            let sway = time == 0 ? 0 : CGFloat(sin(time * 0.32 + Double(index) * 1.8)) * 0.045 * reach
            Botany.draw(name, in: &layer, at: root, width: width * reach, angle: angle + sway,
                        anchor: UnitPoint(x: 0.02, y: 0.5), opacity: near ? 0.67 * amount : 0.9 * amount)
        }
    }

    private func drawEdgeMotes(_ graphics: inout GraphicsContext, size: CGSize, amount: Double, time: TimeInterval) {
        let honey = Color(uiColor: UIColor(rgb: 0xFFE18A))
        for index in 0..<6 {
            let seed = UInt64(index) &* 97 &+ 53
            let phase = (time * 0.03 + Double(Seeded.unit(seed))).truncatingRemainder(dividingBy: 1)
            let across = CGFloat(12 + 12 * sin(time * 0.22 + Double(index)))
            let x = index.isMultiple(of: 2) ? across : size.width - across
            let y = size.height * (0.99 - 0.28 * CGFloat(phase))
            let centre = CGPoint(x: x, y: y)
            let radius = 10 + Seeded.unit(seed &+ 3) * 8
            let shape = Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
            let opacity = 0.35 * amount * sin(Double.pi * phase)
            graphics.fill(shape, with: .radialGradient(
                Gradient(colors: [honey.opacity(opacity), honey.opacity(opacity * 0.28), .clear]),
                center: centre, startRadius: 0, endRadius: radius))
        }
    }
}
