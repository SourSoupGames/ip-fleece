import AVFoundation
import Observation
import UIKit
import os

enum InterruptionReason: Equatable {
    /// A phone call, alarm or another app took the session.
    case system
    /// The recording input disappeared or changed (for example, a USB interface was unplugged).
    case inputChanged
}

/// SPEC §7: idle → preparing → recording ⇄ paused/interrupted → finalising → idle, with `error` as a
/// recoverable state (a new take may start from it).
enum RecorderState: Equatable {
    case idle
    case preparing
    case recording
    case paused
    case interrupted(InterruptionReason)
    case finalising
    case error(String)

    /// A recorder exists and holds audio that hasn't been finalised.
    var isTakeActive: Bool {
        switch self {
        case .recording, .paused, .interrupted: return true
        default: return false
        }
    }

    var canStart: Bool {
        switch self {
        case .idle, .error: return true
        default: return false
        }
    }
}

enum MicPermission {
    case undetermined, denied, granted
}

struct ChannelLevel: Equatable {
    var average: Float = 0
    var peak: Float = 0
    /// Peak-hold marker: jumps up with the peak and falls back slowly.
    var hold: Float = 0
}

enum MeterMath {
    static let floorDB: Float = -60
    /// Fall per meter sample (about 20 per second), so a held peak drops fully in ~2.5 s.
    static let holdDecayPerSample: Float = 0.02

    /// Maps dBFS to 0...1 with a -60 dB floor. Non-finite input reads as silence.
    static func normalized(_ decibels: Float) -> Float {
        guard decibels.isFinite else { return 0 }
        return min(max((decibels - floorDB) / -floorDB, 0), 1)
    }
}

enum RecorderError: LocalizedError {
    case prepareFailed
    case recordFailed

    var errorDescription: String? {
        switch self {
        case .prepareFailed: return "The recorder couldn't prepare the audio file."
        case .recordFailed: return "The recorder couldn't start. Another app may be using the microphone."
        }
    }
}

/// Owns capture (SPEC §2, §3, §6, §7). Created once at the app root; never in a view body.
@Observable @MainActor
final class RecorderEngine {
    private(set) var state: RecorderState = .idle
    /// From `recorder.currentTime`, which excludes paused time.
    private(set) var elapsed: TimeInterval = 0
    private(set) var levels: [ChannelLevel] = []
    /// Recent loudness for the connected waveform. Frozen while paused, cleared when a take ends.
    private(set) var waveform = LobeHistory()
    /// The route the session actually delivered for the current or last take.
    private(set) var route: RouteInfo?
    /// Channel count of the file being written (2 only when stereo was verified).
    private(set) var recorderChannelCount: Int?
    private(set) var permission: MicPermission = .undetermined
    /// The last saved file or recovery note. Errors live in `state`.
    private(set) var statusMessage: String?
    /// False until launch recovery has run, so a new take never races the recovery scan.
    private(set) var isReady = false
    /// Working files kept in `Recovery/` because they couldn't be finalised or moved (SPEC §6). Listed
    /// in the Library as "Needs recovery", share-only.
    private(set) var needsRecovery: [URL] = []
    /// The most recently saved file; the library refreshes when it changes.
    private(set) var lastSavedURL: URL?

    @ObservationIgnored private let session: AudioSessionManager
    @ObservationIgnored private let recovery: RecoveryStore
    @ObservationIgnored private let storage: StorageSettings
    @ObservationIgnored private let delegateProxy = RecorderDelegateProxy()
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var take: ActiveTake?
    @ObservationIgnored private var finishContinuation: CheckedContinuation<Bool?, Never>?
    /// Identifies the pending finish so a stale timeout from an earlier take can't resolve a later one.
    @ObservationIgnored private var finishToken = UUID()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var didRunLaunchRecovery = false
    @ObservationIgnored private let log = Logger(subsystem: "com.lukehaney.recorder", category: "recorder")

    private struct ActiveTake {
        let workingURL: URL
        let startDate: Date
        let destination: PendingRecording.Destination
    }

    /// Refuse to start below this (about 1.7 hours at 256 kbps).
    private static let minimumFreeBytes: Int64 = 200_000_000

    init(session: AudioSessionManager, recovery: RecoveryStore, storage: StorageSettings) {
        self.session = session
        self.recovery = recovery
        self.storage = storage
        delegateProxy.engine = self
        refreshPermission()
        installObservers()
    }

    // MARK: - Launch

    func runLaunchRecovery() async {
        guard !didRunLaunchRecovery else { return }
        didRunLaunchRecovery = true
        let recovery = self.recovery
        let report = await Task.detached(priority: .userInitiated) {
            recovery.recoverOnLaunch()
        }.value
        needsRecovery = report.kept.map {
            recovery.recoveryDirectory.appending(path: $0, directoryHint: .notDirectory)
        }
        if !report.recovered.isEmpty {
            let count = report.recovered.count
            statusMessage = "Recovered \(count) unfinished recording\(count == 1 ? "" : "s") into the library."
        }
        for error in report.errors {
            log.error("Launch recovery: \(error, privacy: .public)")
        }
        isReady = true
    }

    func refreshPermission() {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: permission = .granted
        case .denied: permission = .denied
        case .undetermined: permission = .undetermined
        @unknown default: permission = .undetermined
        }
    }

    // MARK: - Controls

    func startRecording() async {
        guard isReady, state.canStart, recorder == nil else { return }
        state = .preparing
        statusMessage = nil

        refreshPermission()
        if permission == .undetermined {
            _ = await AVAudioApplication.requestRecordPermission()
            refreshPermission()
        }
        guard permission == .granted else {
            state = .idle
            return
        }

        let recovery = self.recovery
        let minimumFreeBytes = Self.minimumFreeBytes
        var workingURL: URL?
        do {
            try await Task.detached(priority: .userInitiated) {
                try recovery.checkFreeSpace(minimumBytes: minimumFreeBytes)
            }.value

            let info = try session.activateForRecording(interfaceOrientation: currentInterfaceOrientation())
            route = info
            let channels = info.capturesStereo ? 2 : 1

            let startDate = Date()
            // Captured once at the start: an external preference makes this take wait to transfer, even
            // if the folder is unavailable right now.
            let destination: PendingRecording.Destination = storage.hasExternalPreference ? .external : .local
            let url = try await Task.detached(priority: .userInitiated) {
                try recovery.beginWorkingFile(startDate: startDate, destination: destination)
            }.value
            workingURL = url

            let newRecorder = try AVAudioRecorder(url: url, settings: Self.recordSettings(channels: channels))
            newRecorder.delegate = delegateProxy
            newRecorder.isMeteringEnabled = true
            guard newRecorder.prepareToRecord() else { throw RecorderError.prepareFailed }
            guard newRecorder.record() else { throw RecorderError.recordFailed }

            recorder = newRecorder
            take = ActiveTake(workingURL: url, startDate: startDate, destination: destination)
            recorderChannelCount = channels
            levels = Array(repeating: ChannelLevel(), count: channels)
            waveform.reset()
            elapsed = 0
            state = .recording
            log.info("Recording \(url.lastPathComponent, privacy: .public), \(channels) ch")
        } catch {
            // record() never succeeded, so no audio was captured: the only case where a working file
            // is removed.
            if let workingURL {
                await Task.detached(priority: .userInitiated) {
                    recovery.discardFailedStart(workingURL: workingURL)
                }.value
            }
            session.deactivate()
            log.error("Start failed: \(error.localizedDescription, privacy: .public)")
            state = .error("Couldn't start recording. \(error.localizedDescription)")
        }
    }

    func pause() {
        guard state == .recording, let recorder else { return }
        recorder.pause()
        elapsed = recorder.currentTime
        state = .paused
    }

    func resume() {
        guard let recorder else { return }
        switch state {
        case .paused, .interrupted: break
        default: return
        }
        var resumed = false
        do {
            try session.reactivate()
            resumed = recorder.record()
        } catch {
            log.error("Reactivate failed: \(error.localizedDescription, privacy: .public)")
        }
        guard resumed else {
            // Can't continue this take: keep what was captured and offer a new recording.
            beginFinalise(note: "Couldn't resume recording.")
            return
        }
        if let previous = route {
            do {
                route = try session.inspectRoute(stereoRequested: previous.stereoRequested,
                                                 orientationName: previous.inputOrientation)
            } catch {
                log.error("Route inspection after resume failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        state = .recording
    }

    func stop() {
        beginFinalise(note: nil)
    }

    /// Updates elapsed time and meters. Driven by the Record view only while it's visible; capture never
    /// depends on it.
    func sampleMeters() {
        guard let recorder, state.isTakeActive else { return }
        elapsed = recorder.currentTime
        guard state == .recording else { return }
        recorder.updateMeters()
        let count = recorderChannelCount ?? 1
        var next = levels.count == count ? levels : Array(repeating: ChannelLevel(), count: count)
        for channel in 0..<count {
            let average = MeterMath.normalized(recorder.averagePower(forChannel: channel))
            let peak = MeterMath.normalized(recorder.peakPower(forChannel: channel))
            let hold = max(peak, next[channel].hold - MeterMath.holdDecayPerSample)
            next[channel] = ChannelLevel(average: average, peak: peak, hold: hold)
        }
        levels = next
        let loudest = next.map(\.average).max() ?? 0
        waveform.add(Double(loudest), at: Date().timeIntervalSinceReferenceDate)
    }

    // MARK: - Finalising

    /// The single entry to finalising. Guards against a double stop: only an active take can finalise.
    private func beginFinalise(note: String?) {
        guard state.isTakeActive, recorder != nil else { return }
        state = .finalising
        Task { await finalise(note: note) }
    }

    private func finalise(note: String?) async {
        guard let recorder, let take else {
            state = .idle
            return
        }
        elapsed = recorder.currentTime
        // Wait for audioRecorderDidFinishRecording, but don't depend on it: after a timeout the file's
        // readability decides the outcome.
        let token = UUID()
        let finishedCleanly: Bool? = await withCheckedContinuation { continuation in
            finishContinuation = continuation
            finishToken = token
            recorder.stop()
            Task { @MainActor in
                do {
                    try await Task.sleep(for: .seconds(3))
                } catch {
                    // Not cancelled in practice; resolve anyway.
                }
                if self.finishToken == token {
                    self.resolveFinish(nil)
                }
            }
        }
        if finishedCleanly != true {
            log.error("Recorder finish reported \(String(describing: finishedCleanly), privacy: .public)")
        }
        self.recorder = nil
        await completeTake(take, note: note)
    }

    private func resolveFinish(_ value: Bool?) {
        guard let continuation = finishContinuation else { return }
        finishContinuation = nil
        continuation.resume(returning: value)
    }

    private func completeTake(_ take: ActiveTake, note: String?) async {
        let recovery = self.recovery
        let workingURL = take.workingURL
        let startDate = take.startDate
        let outcome = await Task.detached(priority: .userInitiated) {
            recovery.finishTake(workingURL: workingURL, startDate: startDate)
        }.value

        self.take = nil
        session.deactivate()
        levels = levels.map { _ in ChannelLevel() }
        // Idle must never look like recording (DESIGN §7).
        waveform.reset()

        let prefix = note.map { $0 + " " } ?? ""
        switch outcome {
        case .saved(let url):
            guard take.destination == .external else {
                statusMessage = prefix + "Saved “\(url.lastPathComponent)”."
                lastSavedURL = url
                state = .idle
                return
            }
            statusMessage = prefix + "Saved “\(url.lastPathComponent)” on this iPhone. Moving it to the folder…"
            state = .idle
            // Idle already, so a new take can start while the copy runs; its own status then wins.
            let message = await transferAfterSave(url)
            if self.take == nil {
                statusMessage = prefix + message.text
            }
            lastSavedURL = message.finalURL
        case .keptForRecovery:
            needsRecovery.append(workingURL)
            state = .error(prefix + "The recording couldn't be finalised as a playable file. Its audio data is kept in app storage and marked as needing recovery.")
        case .moveFailed(let reason):
            needsRecovery.append(workingURL)
            state = .error(prefix + "Couldn't move the recording into the library (\(reason)). It's kept in app storage and will be moved on next launch.")
        }
    }

    /// SPEC §6 step 4–5: "Saved to the folder" only once the copy there has been verified.
    private func transferAfterSave(_ localURL: URL) async -> (text: String, finalURL: URL) {
        let folderName = storage.folderName.map { "“\($0)”" } ?? "the folder"
        let localName = localURL.lastPathComponent
        guard let folder = storage.activeFolder else {
            return ("Saved “\(localName)” on this iPhone. \(folderName) isn't available, so it's waiting to transfer.", localURL)
        }
        let recovery = self.recovery
        let report = await Task.detached(priority: .userInitiated) { recovery.transferPending(to: folder) }.value
        if let moved = report.moved.first(where: { $0.localName == localName }) {
            return ("Saved “\(moved.destination.lastPathComponent)” to \(folderName).", moved.destination)
        }
        let reason = report.failures.first(where: { $0.hasPrefix(localName) }) ?? "unknown error"
        return ("Saved “\(localName)” on this iPhone. Couldn't move it to \(folderName) yet (\(reason)); it's waiting to transfer. Use Retry in the Library.", localURL)
    }

    // MARK: - Delegate callbacks

    fileprivate func recorderDidFinish(successfully flag: Bool) {
        if finishContinuation != nil {
            resolveFinish(flag)
        } else if state.isTakeActive {
            log.error("Recorder stopped without a stop request")
            beginFinalise(note: "Recording stopped unexpectedly.")
        }
    }

    fileprivate func recorderEncodeError(_ message: String) {
        log.error("Encode error: \(message, privacy: .public)")
        beginFinalise(note: "Recording stopped because of an encoder error (\(message)).")
    }

    // MARK: - Session notifications

    private func installObservers() {
        let center = NotificationCenter.default
        let avSession = AVAudioSession.sharedInstance()

        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: avSession, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            MainActor.assumeIsolated { () -> Void in self?.handleInterruption(type) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                            object: avSession, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.handleRouteChange() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                            object: avSession, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.handleMediaServicesReset() }
        })
    }

    /// Interruptions pause and keep the partial audio. Recording resumes only when the user taps resume.
    private func handleInterruption(_ type: AVAudioSession.InterruptionType) {
        switch type {
        case .began:
            guard state == .recording, let recorder else { return }
            recorder.pause()
            elapsed = recorder.currentTime
            state = .interrupted(.system)
            log.info("Interruption began")
        case .ended:
            log.info("Interruption ended; waiting for the user to resume")
        @unknown default:
            break
        }
    }

    /// If the recording input changes mid-take, pause rather than silently continue on another input.
    private func handleRouteChange() {
        guard state == .recording || state == .paused,
              let recorder, let expected = route?.inputUID else { return }
        guard session.currentInputUID != expected else { return }
        if state == .recording {
            recorder.pause()
            elapsed = recorder.currentTime
        }
        state = .interrupted(.inputChanged)
        log.info("Recording input changed; paused")
    }

    /// The reset invalidates the recorder. It's dropped, never reused, and whatever reached the file is
    /// finalised through the normal path (or kept for recovery if unreadable).
    private func handleMediaServicesReset() {
        log.error("Media services were reset")
        // A finalise already in progress resolves through its timeout.
        guard finishContinuation == nil, state.isTakeActive, let take else { return }
        recorder = nil
        state = .finalising
        Task { await completeTake(take, note: "The audio system was reset during recording.") }
    }

    // MARK: - Helpers

    private static func recordSettings(channels: Int) -> [String: Any] {
        [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 48_000.0,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: 256_000,
            AVEncoderAudioQualityKey: AVAudioQuality.max.rawValue,
        ]
    }

    private func currentInterfaceOrientation() -> UIInterfaceOrientation {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.interfaceOrientation ?? .portrait
    }
}

/// `AVAudioRecorder` needs an `NSObject` delegate; this forwards to the engine on the main actor.
private final class RecorderDelegateProxy: NSObject, AVAudioRecorderDelegate {
    weak var engine: RecorderEngine?

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let engine = self.engine
        Task { @MainActor in engine?.recorderDidFinish(successfully: flag) }
    }

    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        let message = error?.localizedDescription ?? "unknown error"
        let engine = self.engine
        Task { @MainActor in engine?.recorderEncodeError(message) }
    }
}
