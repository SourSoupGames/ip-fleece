import CoreMotion
import Observation
import SwiftUI

/// Device motion for the rubbery UI and the info page's letters. One `CMMotionManager` for the app
/// (Apple recommends a single instance), running only while a visible screen holds a `start()`.
/// Raw device motion needs no permission prompt.
@Observable @MainActor
final class MotionSource {
    /// How far the phone has moved from where it's been resting, in g: the gravity vector minus a slow
    /// average of it. Moving the phone pushes this away from zero and it drifts back as the phone settles,
    /// so the UI lags behind like jelly and returns. Published only when it changes noticeably, so a phone
    /// lying still causes no redraws.
    private(set) var jolt: CGVector = .zero

    /// The latest reading, kept from the update handler (the `deviceMotion` property isn't relied on).
    @ObservationIgnored private(set) var latest: CMDeviceMotion?
    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var users = 0
    @ObservationIgnored private var resting: CGVector?

    func start() {
        users += 1
        guard users == 1, manager.isDeviceMotionAvailable else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            MainActor.assumeIsolated {
                self?.receive(motion)
            }
        }
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        manager.stopDeviceMotionUpdates()
        latest = nil
        resting = nil
        jolt = .zero
    }

    private func receive(_ motion: CMDeviceMotion) {
        latest = motion
        let gravity = CGVector(dx: motion.gravity.x, dy: motion.gravity.y)
        var rest = resting ?? gravity
        rest.dx += (gravity.dx - rest.dx) * 0.05
        rest.dy += (gravity.dy - rest.dy) * 0.05
        resting = rest
        let next = CGVector(dx: gravity.dx - rest.dx, dy: gravity.dy - rest.dy)
        if abs(next.dx - jolt.dx) > 0.004 || abs(next.dy - jolt.dy) > 0.004 {
            jolt = next
        }
    }
}

extension View {
    /// Rubbery lag: the view is pushed against the phone's movement and springs back. Deeper elements move
    /// further. Pair with `motionSway(_:isActive:)` on a container.
    func sway(_ jolt: CGVector, depth: CGFloat) -> some View {
        let x = max(-1, min(1, -jolt.dx * 4)) * depth
        let y = max(-1, min(1, jolt.dy * 4)) * depth * 0.6
        return offset(x: x, y: y)
            .rotationEffect(.degrees(Double(x) * 0.35))
    }

    /// Holds a `MotionSource` start while `isActive` (visible, foreground, Reduce Motion off) and animates
    /// the sway with an underdamped spring, which gives the wobble and overshoot.
    func motionSway(_ motion: MotionSource, isActive: Bool) -> some View {
        animation(.spring(response: 0.5, dampingFraction: 0.42), value: motion.jolt)
            .task(id: isActive) {
                guard isActive else { return }
                motion.start()
                do {
                    try await Task.sleep(for: .seconds(86_400))
                } catch {
                    // Cancelled: the screen was hidden or the app went to the background.
                }
                motion.stop()
            }
    }
}
