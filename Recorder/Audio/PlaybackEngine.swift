import AVFoundation
import MediaPlayer
import Observation
import os

/// Owns playback (SPEC §7, §9). Created once at the app root; never in a view body.
///
/// Every track starts through `play(from:)` and every natural end goes through `itemDidFinish()`, which
/// asks the queue what's next. Advancing is driven by the player delegate, never a UI timer, so it keeps
/// going with the screen locked. The lock screen and Control Centre call the same methods as the UI.
@Observable @MainActor
final class PlaybackEngine {
    private(set) var current: PlaybackItem?
    private(set) var isPlaying = false
    private(set) var duration: TimeInterval = 0
    private(set) var errorMessage: String?
    /// Position when not actively playing (after pause, seek or the end of a track). Observable, so a
    /// paused scrubber updates after a seek.
    private(set) var lastKnownPosition: TimeInterval = 0
    /// Persisted preferences (SPEC §1).
    private(set) var modes: PlaybackModes

    @ObservationIgnored private let session: AudioSessionManager
    @ObservationIgnored private let delegateProxy = PlayerDelegateProxy()
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var queue: PlaybackQueue<SystemRandomNumberGenerator>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let log = Logger(subsystem: "com.lukehaney.recorder", category: "playback")

    init(session: AudioSessionManager) {
        self.session = session
        modes = Self.loadModes()
        delegateProxy.engine = self
        installObservers()
        installRemoteCommands()
    }

    /// The live position. Not observable by itself; the player bar polls it while playing.
    var position: TimeInterval {
        let anchor = lastKnownPosition
        guard let player, isPlaying else { return anchor }
        return player.currentTime
    }

    // MARK: - Controls

    /// Plays `item` from the start, with a new queue built from `items` (the library in its current
    /// sort order).
    func play(_ item: PlaybackItem, in items: [PlaybackItem]) {
        queue = PlaybackQueue(items: items, startingAt: item, modes: modes,
                              generator: SystemRandomNumberGenerator())
        play(from: queue?.current ?? item)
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
        updateNowPlaying()
    }

    func resume() {
        guard !isPlaying else { return }
        guard let player else {
            // A media-services reset dropped the player: rebuild it and continue where it was.
            if let current { reload(current, at: lastKnownPosition) }
            return
        }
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
        updateNowPlaying()
    }

    func seek(to time: TimeInterval) {
        guard let player else { return }
        let clamped = min(max(time, 0), player.duration)
        player.currentTime = clamped
        lastKnownPosition = clamped
        updateNowPlaying()
    }

    /// Next always moves on, even with continuous off. At the end of a non-repeating queue it stops.
    func next() {
        guard queue != nil else { return }
        if let item = queue?.next() {
            play(from: item)
        } else {
            endOfQueue()
        }
    }

    func previous() {
        guard let item = queue?.previous(elapsed: position) else { return }
        play(from: item)
    }

    func setContinuous(_ on: Bool) {
        modes.setContinuous(on)
        modesChanged()
    }

    func setShuffle(_ on: Bool) {
        modes.setShuffle(on)
        modesChanged()
    }

    func setRepeat(_ mode: RepeatMode) {
        modes.setRepeat(mode)
        modesChanged()
    }

    /// Stops and releases the player, the queue and the session. Used when recording starts, before the
    /// playing file is deleted, and when nothing playable is left.
    func stop() {
        releasePlayer()
        queue = nil
        current = nil
        isPlaying = false
        duration = 0
        lastKnownPosition = 0
        session.deactivatePlayback()
        updateNowPlaying()
    }

    /// A rename moved the file; follow it. AVAudioPlayer keeps reading the open file across a rename.
    func updateReference(id: UUID, url: URL, title: String) {
        queue?.rename(PlaybackItem(id: id, url: url, title: title))
        guard current?.id == id else { return }
        current?.url = url
        current?.title = title
        updateNowPlaying()
    }

    /// Called before a file leaves the library (SPEC §9): the playing file is released first, any other
    /// file is dropped from the queue.
    func recordingWillBeRemoved(_ id: UUID) {
        if current?.id == id {
            stop()
        } else {
            queue?.remove(id: id)
        }
    }

    func dismissError() {
        errorMessage = nil
    }

    /// The current left and right peak levels, 0...1, for the waveform (mono gives the same value
    /// twice). Peaks rather than averages, so the lobes jump with each note. Nil when not playing.
    /// Deliberately not observable: the player panel polls it, so the library doesn't redraw 20 times a
    /// second.
    func meterLevels() -> (left: Double, right: Double)? {
        guard let player, isPlaying else { return nil }
        player.updateMeters()
        let left = Double(MeterMath.normalized(player.peakPower(forChannel: 0)))
        let right = player.numberOfChannels > 1 ? Double(MeterMath.normalized(player.peakPower(forChannel: 1))) : left
        return (left, right)
    }

    // MARK: - Track lifecycle

    /// Starts `item`. An unplayable item is reported and dropped from the queue, and the next one is
    /// tried; if nothing playable remains, playback stops.
    private func play(from item: PlaybackItem) {
        errorMessage = nil
        var candidate: PlaybackItem? = item
        while let next = candidate {
            do {
                try load(next)
                return
            } catch let error as AudioSessionError {
                // Not the file's fault (for example, a recording is in progress): don't skip.
                report(error, title: next.title)
                break
            } catch {
                report(error, title: next.title)
                candidate = queue?.dropCurrent()
            }
        }
        stop()
    }

    private func reload(_ item: PlaybackItem, at position: TimeInterval) {
        do {
            try load(item)
            seek(to: position)
        } catch {
            report(error, title: item.title)
        }
    }

    private func load(_ item: PlaybackItem) throws {
        releasePlayer()
        isPlaying = false
        if LibraryFiles.currentAvailability(item.url) != .local {
            // Only in iCloud: start the download and skip it for now (SPEC §5). Never blocks.
            do {
                try FileManager.default.startDownloadingUbiquitousItem(at: item.url)
            } catch {
                log.error("Download didn't start: \(error.localizedDescription, privacy: .public)")
            }
            throw PlaybackError.notDownloaded
        }
        try session.activateForPlayback()
        let newPlayer = try AVAudioPlayer(contentsOf: item.url)
        newPlayer.delegate = delegateProxy
        // For the waveform only; read on demand by `meterLevels()`.
        newPlayer.isMeteringEnabled = true
        guard newPlayer.prepareToPlay(), newPlayer.play() else {
            throw PlaybackError.couldNotStart
        }
        player = newPlayer
        current = item
        duration = newPlayer.duration
        lastKnownPosition = 0
        isPlaying = true
        updateNowPlaying()
        log.info("Playing \(item.url.lastPathComponent, privacy: .public)")
    }

    /// The single natural end-of-track path.
    private func itemDidFinish() {
        guard player != nil else { return }
        if let item = queue?.advanceAfterCompletion() {
            play(from: item)
        } else {
            endOfQueue()
        }
    }

    /// Stops at the end, keeping the track loaded at its start so it can be replayed.
    private func endOfQueue() {
        guard let player else { return }
        player.pause()
        player.currentTime = 0
        lastKnownPosition = 0
        isPlaying = false
        session.deactivatePlayback()
        updateNowPlaying()
    }

    private func releasePlayer() {
        player?.delegate = nil
        player?.stop()
        player = nil
    }

    private func modesChanged() {
        queue?.apply(modes)
        let defaults = UserDefaults.standard
        defaults.set(modes.continuous, forKey: "continuous")
        defaults.set(modes.shuffle, forKey: "shuffle")
        defaults.set(modes.repeatMode.rawValue, forKey: "repeatMode")
    }

    private static func loadModes() -> PlaybackModes {
        let defaults = UserDefaults.standard
        var modes = PlaybackModes()
        modes.setContinuous(defaults.object(forKey: "continuous") as? Bool ?? true)
        modes.setRepeat(RepeatMode(rawValue: defaults.string(forKey: "repeatMode") ?? "") ?? .off)
        modes.setShuffle(defaults.bool(forKey: "shuffle"))
        return modes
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

    // MARK: - Now Playing and remote commands (SPEC §9)

    /// Set on track change, play, pause and seek only; the system extrapolates elapsed time from the rate.
    /// No current track clears it and disables the lock-screen controls.
    private func updateNowPlaying() {
        let commands = MPRemoteCommandCenter.shared()
        let enabled = current != nil
        let all: [MPRemoteCommand] = [commands.playCommand, commands.pauseCommand, commands.togglePlayPauseCommand,
                                      commands.nextTrackCommand, commands.previousTrackCommand,
                                      commands.changePlaybackPositionCommand]
        for command in all {
            command.isEnabled = enabled
        }
        guard let current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: current.title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
    }

    /// Registered once. Handlers arrive on the main thread; each routes through the same engine methods.
    private func installRemoteCommands() {
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.addTarget { [weak self] _ in
            Self.onMain { self?.handleRemote { $0.resume(); return $0.isPlaying } ?? .commandFailed }
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            Self.onMain { self?.handleRemote { $0.pause(); return true } ?? .commandFailed }
        }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            Self.onMain { self?.handleRemote { $0.toggle(); return true } ?? .commandFailed }
        }
        commands.nextTrackCommand.addTarget { [weak self] _ in
            Self.onMain { self?.handleRemote { $0.next(); return true } ?? .commandFailed }
        }
        commands.previousTrackCommand.addTarget { [weak self] _ in
            Self.onMain { self?.handleRemote { $0.previous(); return true } ?? .commandFailed }
        }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = event.positionTime
            return Self.onMain { self?.handleRemote { $0.seek(to: time); return true } ?? .commandFailed }
        }
        updateNowPlaying()
    }

    private func handleRemote(_ action: (PlaybackEngine) -> Bool) -> MPRemoteCommandHandlerStatus {
        guard current != nil else { return .noActionableNowPlayingItem }
        return action(self) ? .success : .commandFailed
    }

    nonisolated private static func onMain(_ body: @MainActor () -> MPRemoteCommandHandlerStatus) -> MPRemoteCommandHandlerStatus {
        if Thread.isMainThread {
            return MainActor.assumeIsolated(body)
        }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(body) }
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

    /// After an interruption playback stays paused until the user resumes it. Losing the output device
    /// (headphones unplugged) pauses, so audio never jumps to the speaker.
    private func installObservers() {
        let center = NotificationCenter.default
        let avSession = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: avSession, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            MainActor.assumeIsolated { () -> Void in
                guard let self, let player = self.player, self.isPlaying else { return }
                // The system has already paused the player.
                self.lastKnownPosition = player.currentTime
                self.isPlaying = false
                self.updateNowPlaying()
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                            object: avSession, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated { () -> Void in self?.pause() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                            object: avSession, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.handleMediaServicesReset() }
        })
    }

    /// The reset invalidates the player (SPEC §7). It's dropped, never reused; the track and position
    /// are kept and `resume()` rebuilds it.
    private func handleMediaServicesReset() {
        guard player != nil else { return }
        log.error("Media services were reset")
        lastKnownPosition = position
        releasePlayer()
        isPlaying = false
        updateNowPlaying()
        errorMessage = "The audio system was reset. Press play to continue."
    }
}

enum PlaybackError: LocalizedError {
    case couldNotStart
    case notDownloaded

    var errorDescription: String? {
        switch self {
        case .couldNotStart: return "The audio player couldn't start."
        case .notDownloaded: return "It's downloading from iCloud and was skipped. Play it again once it's downloaded."
        }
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
