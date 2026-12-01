import AVFoundation
import Observation
import os

/// What the player needs to know about a track. Independent of `Recording`, so the phase 4 queue can
/// hold these.
struct PlaybackItem: Equatable, Sendable {
    let id: UUID
    var url: URL
    var title: String
}

/// Owns playback (SPEC §7, §9). Created once at the app root; never in a view body.
///
/// Every track starts through `start(_:)` and every natural end goes through `itemDidFinish()`. In
/// phase 3 a finished track simply stops; phase 4 plugs `PlaybackQueue` into those two points
/// (plus next/previous) without changing the rest.
@Observable @MainActor
final class PlaybackEngine {
    private(set) var current: PlaybackItem?
    private(set) var isPlaying = false
    private(set) var duration: TimeInterval = 0
    private(set) var errorMessage: String?
    /// Position when not actively playing (after pause, seek or the end of a track). Observable, so a
    /// paused scrubber updates after a seek.
    private(set) var lastKnownPosition: TimeInterval = 0

    @ObservationIgnored private let session: AudioSessionManager
    @ObservationIgnored private let delegateProxy = PlayerDelegateProxy()
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let log = Logger(subsystem: "com.lukehaney.recorder", category: "playback")

    init(session: AudioSessionManager) {
        self.session = session
        delegateProxy.engine = self
        installObservers()
    }

    /// The live position. Not observable by itself; the player bar polls it while playing.
    var position: TimeInterval {
        let anchor = lastKnownPosition
        guard let player, isPlaying else { return anchor }
        return player.currentTime
    }

    // MARK: - Controls

    /// Plays `item` from the start, or toggles if it's already the loaded track.
    func play(_ item: PlaybackItem) {
        if current?.id == item.id, player != nil {
            toggle()
            return
        }
        start(item)
    }

    func toggle() {
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func pause() {
        guard let player, isPlaying else { return }
        player.pause()
        lastKnownPosition = player.currentTime
        isPlaying = false
    }

    func resume() {
        guard let player, !isPlaying else { return }
        do {
            // The session may have been deactivated at the end of the track or by an interruption.
            try session.activateForPlayback()
        } catch {
            report(error, title: current?.title)
            return
        }
        guard player.play() else {
            errorMessage = "Couldn't resume playback."
            return
        }
        errorMessage = nil
        isPlaying = true
    }

    func seek(to time: TimeInterval) {
        guard let player else { return }
        let clamped = min(max(time, 0), player.duration)
        player.currentTime = clamped
        lastKnownPosition = clamped
    }

    /// Stops and releases the player and the session. Used when recording starts, before the playing
    /// file is deleted, and on decode errors.
    func stop() {
        releasePlayer()
        current = nil
        isPlaying = false
        duration = 0
        lastKnownPosition = 0
        session.deactivatePlayback()
    }

    /// A rename moved the file; follow it. AVAudioPlayer keeps reading the open file across a rename.
    func updateReference(id: UUID, url: URL, title: String) {
        guard current?.id == id else { return }
        current?.url = url
        current?.title = title
    }

    func releaseIfCurrent(_ id: UUID) {
        if current?.id == id {
            stop()
        }
    }

    func dismissError() {
        errorMessage = nil
    }

    // MARK: - Track lifecycle

    private func start(_ item: PlaybackItem) {
        releasePlayer()
        isPlaying = false
        do {
            try session.activateForPlayback()
            let newPlayer = try AVAudioPlayer(contentsOf: item.url)
            newPlayer.delegate = delegateProxy
            guard newPlayer.prepareToPlay(), newPlayer.play() else {
                throw PlaybackError.couldNotStart
            }
            player = newPlayer
            current = item
            duration = newPlayer.duration
            lastKnownPosition = 0
            isPlaying = true
            errorMessage = nil
            log.info("Playing \(item.url.lastPathComponent, privacy: .public)")
        } catch {
            current = nil
            duration = 0
            lastKnownPosition = 0
            session.deactivatePlayback()
            report(error, title: item.title)
        }
    }

    /// The single natural end-of-track path. Phase 3: stop at the end, keeping the track loaded at the
    /// start so it can be replayed. Phase 4 asks the queue for the next item here.
    private func itemDidFinish() {
        guard let player else { return }
        player.currentTime = 0
        lastKnownPosition = 0
        isPlaying = false
        session.deactivatePlayback()
    }

    private func releasePlayer() {
        player?.delegate = nil
        player?.stop()
        player = nil
    }

    private func report(_ error: Error, title: String?) {
        log.error("Playback failed: \(error.localizedDescription, privacy: .public)")
        if let sessionError = error as? AudioSessionError, case .recordingInProgress = sessionError {
            errorMessage = sessionError.localizedDescription
        } else if let title {
            errorMessage = "Couldn't play “\(title)”. \(error.localizedDescription)"
        } else {
            errorMessage = "Couldn't play. \(error.localizedDescription)"
        }
    }

    // MARK: - Delegate callbacks

    fileprivate func playerDidFinish(_ finished: AVAudioPlayer, successfully flag: Bool) {
        guard finished === player else { return }
        if !flag {
            log.error("Player finished unsuccessfully")
        }
        itemDidFinish()
    }

    fileprivate func playerDecodeError(_ failed: AVAudioPlayer, message: String) {
        guard failed === player else { return }
        let title = current?.title ?? "this recording"
        stop()
        errorMessage = "Playback of “\(title)” stopped: \(message)"
    }

    // MARK: - Session notifications

    /// Phase 3 keeps state truthful only; automatic resume after an interruption and pausing on
    /// headphone removal arrive with the phase 4/5 hardening.
    private func installObservers() {
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                                object: AVAudioSession.sharedInstance(),
                                                                queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            MainActor.assumeIsolated { () -> Void in
                guard let self, let player = self.player, self.isPlaying else { return }
                // The system has already paused the player.
                self.lastKnownPosition = player.currentTime
                self.isPlaying = false
            }
        })
    }
}

enum PlaybackError: LocalizedError {
    case couldNotStart

    var errorDescription: String? {
        "The audio player couldn't start."
    }
}

/// `AVAudioPlayer` needs an `NSObject` delegate; this forwards to the engine on the main actor.
private final class PlayerDelegateProxy: NSObject, AVAudioPlayerDelegate {
    weak var engine: PlaybackEngine?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let engine = self.engine
        Task { @MainActor in engine?.playerDidFinish(player, successfully: flag) }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let message = error?.localizedDescription ?? "decode error"
        let engine = self.engine
        Task { @MainActor in engine?.playerDecodeError(player, message: message) }
    }
}
