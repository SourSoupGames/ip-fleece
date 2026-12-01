import CoreMotion
import Observation

/// Device motion for the info page's letters (gravity, and shake to scatter). One `CMMotionManager` for
/// the app (Apple recommends a single instance), running only while a visible screen holds a `start()`.
/// Raw device motion needs no permission prompt.
@Observable @MainActor
final class MotionSource {
    /// The latest reading, kept from the update handler (the `deviceMotion` property isn't relied on).
    /// Read each frame by the letters' physics, so it isn't observed.
    @ObservationIgnored private(set) var latest: CMDeviceMotion?
    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var users = 0

    func start() {
        users += 1
        guard users == 1, manager.isDeviceMotionAvailable else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let motion else { return }
            MainActor.assumeIsolated {
                self?.latest = motion
            }
        }
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        manager.stopDeviceMotionUpdates()
        latest = nil
    }
}
