import CoreMotion
import Observation
import SwiftUI

/// Device tilt for the rubbery sway and the info page's letters. One `CMMotionManager` for the app
/// (Apple recommends a single instance), running only while a visible screen holds a `start()`.
/// Raw device motion needs no permission prompt.
@Observable @MainActor
final class MotionSource {
    /// Smoothed gravity across the screen: x is left/right tilt, y is up/down, in g. Published only when
    /// it changes noticeably, so a phone lying still causes no redraws.
    private(set) var tilt: CGVector = .zero

    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var users = 0
    @ObservationIgnored private var smoothed: CGVector = .zero

    /// The latest reading, pulled by the info page's physics each frame.
    var latest: CMDeviceMotion? {
        manager.deviceMotion
    }

    func start() {
        users += 1
        guard users == 1, manager.isDeviceMotionAvailable else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            MainActor.assumeIsolated {
                self?.receive(motion.gravity)
            }
        }
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        manager.stopDeviceMotionUpdates()
        smoothed = .zero
        tilt = .zero
    }

    private func receive(_ gravity: CMAcceleration) {
        smoothed.dx += (CGFloat(gravity.x) - smoothed.dx) * 0.25
        smoothed.dy += (CGFloat(gravity.y) - smoothed.dy) * 0.25
        if abs(smoothed.dx - tilt.dx) > 0.012 || abs(smoothed.dy - tilt.dy) > 0.012 {
            tilt = smoothed
        }
    }
}

extension View {
    /// Rubbery drift with device tilt (left/right only, so holding the phone upright doesn't offset
    /// anything). Deeper elements move further. Pair with `motionSway(_:)` on a container.
    func sway(_ tilt: CGVector, depth: CGFloat) -> some View {
        offset(x: tilt.dx * depth)
            .rotationEffect(.degrees(Double(tilt.dx * depth) * 0.18))
    }

    /// Holds a `MotionSource` start while `isActive` (visible, foreground, Reduce Motion off) and animates
    /// sway changes with an underdamped spring, which gives the slight lag and overshoot.
    func motionSway(_ motion: MotionSource, isActive: Bool) -> some View {
        animation(.spring(response: 0.55, dampingFraction: 0.5), value: motion.tilt)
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
